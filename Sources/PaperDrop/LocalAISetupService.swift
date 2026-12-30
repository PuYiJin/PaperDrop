import Foundation
import AppKit
import Combine

/// End-to-end 1-click local free AI installer for friends:
/// Detects Mac RAM & Ollama status, downloads/installs Ollama if missing,
/// downloads open-source Qwen3 GGUF from ModelScope (resumable with live progress),
/// registers it in Ollama, cleans temp files, and auto-connects PaperDrop.
@MainActor
final class LocalAISetupService: ObservableObject {
    static let shared = LocalAISetupService()

    struct ModelOption: Identifiable, Equatable {
        let id: String          // Ollama tag e.g. "qwen3:8b"
        let displayTitle: String
        let sizeHint: String
        let ggufFilename: String
        let modelScopeURL: URL
        let minRecommendedGB: Int

        static let qwen8b = ModelOption(
            id: "qwen3:8b",
            displayTitle: "Qwen3 8B",
            sizeHint: "4.8 GB · 推荐 ≥16GB",
            ggufFilename: "Qwen3-8B-Q4_K_M.gguf",
            modelScopeURL: URL(string: "https://modelscope.cn/models/Qwen/Qwen3-8B-GGUF/resolve/master/Qwen3-8B-Q4_K_M.gguf")!,
            minRecommendedGB: 16
        )

        static let qwen4b = ModelOption(
            id: "qwen3:4b",
            displayTitle: "Qwen3 4B",
            sizeHint: "2.5 GB · 轻快省内存",
            ggufFilename: "Qwen3-4B-Q4_K_M.gguf",
            modelScopeURL: URL(string: "https://modelscope.cn/models/Qwen/Qwen3-4B-GGUF/resolve/master/Qwen3-4B-Q4_K_M.gguf")!,
            minRecommendedGB: 8
        )

        static let all: [ModelOption] = [.qwen8b, .qwen4b]
    }

    enum Phase: Equatable {
        case idle
        case checking
        case downloadingOllama
        case installingOllama
        case startingOllama
        case downloadingModel
        case importingModel
        case verifying
        case completed(String)
        case failed(String)
    }

    @Published var ollamaInstalled: Bool = false
    @Published var ollamaRunning: Bool = false
    @Published var installedModels: [String] = []
    @Published var selectedOption: ModelOption
    @Published var phase: Phase = .idle
    @Published var progress: Double = 0
    @Published var detailText: String = ""

    private var activeTask: Task<Void, Never>?

    let systemMemoryGB: Int
    let isAppleSilicon: Bool

    private init() {
        let bytes = ProcessInfo.processInfo.physicalMemory
        let gb = Int((Double(bytes) / 1_073_741_824.0).rounded())
        self.systemMemoryGB = max(8, gb)
        #if arch(arm64)
        self.isAppleSilicon = true
        #else
        self.isAppleSilicon = false
        #endif
        self.selectedOption = (gb >= 16) ? .qwen8b : .qwen4b
    }

    var isBusy: Bool {
        switch phase {
        case .downloadingOllama, .installingOllama, .startingOllama, .downloadingModel, .importingModel, .verifying:
            return true
        default:
            return false
        }
    }

    var isSelectedModelInstalled: Bool {
        installedModels.contains { tag in
            tag == selectedOption.id || tag.hasPrefix("\(selectedOption.id):") || tag == "\(selectedOption.id):latest"
        }
    }

    var isAnyQwenReady: Bool {
        ollamaRunning && !installedModels.isEmpty
    }

    // MARK: - Environment Detection

    func refreshStatus() async {
        let prevBusy = isBusy
        if !prevBusy { phase = .checking }

        ollamaInstalled = (findOllamaBinary() != nil) || (findOllamaAppURL() != nil)

        let base = normalizedOllamaBaseURL()
        if let models = await fetchInstalledModels(baseURL: base) {
            ollamaRunning = true
            installedModels = models
        } else {
            ollamaRunning = false
            installedModels = []
        }

        if !prevBusy {
            phase = .idle
        }
    }

    func startOllamaOnly() {
        guard !isBusy else { return }
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            self.phase = .startingOllama
            self.detailText = "正在启动本机 Ollama…"
            self.progress = 0.2
            do {
                try await self.ensureOllamaRunning()
                await self.refreshStatus()
                self.phase = .completed("Ollama 已启动")
                self.detailText = ""
            } catch {
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancelInstall() {
        activeTask?.cancel()
        activeTask = nil
        phase = .idle
        progress = 0
        detailText = "已取消（下次可断点续传）"
    }

    // MARK: - 1-Click Full Setup Pipeline

    func startOneClickSetup(option: ModelOption) {
        guard !isBusy else { return }
        selectedOption = option
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runSetupPipeline(option: option)
        }
    }

    private func runSetupPipeline(option: ModelOption) async {
        let cacheDir = cacheDirectoryURL()
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        do {
            // 1. Install Ollama if missing
            if findOllamaBinary() == nil && findOllamaAppURL() == nil {
                phase = .downloadingOllama
                progress = 0
                detailText = "正在下载 Ollama 引擎…"
                let zipURL = cacheDir.appendingPathComponent("Ollama-darwin.zip")
                try await downloadFileResumable(
                    urls: [
                        URL(string: "https://ollama.com/download/Ollama-darwin.zip")!,
                        URL(string: "https://github.com/ollama/ollama/releases/latest/download/Ollama-darwin.zip")!
                    ],
                    to: zipURL,
                    stageLabel: "下载 Ollama"
                )
                try Task.checkCancellation()

                phase = .installingOllama
                progress = 0.92
                detailText = "正在安装 Ollama.app…"
                try await installOllamaFromZip(zipURL: zipURL)
                try? FileManager.default.removeItem(at: zipURL)
                ollamaInstalled = true
            }

            try Task.checkCancellation()

            // 2. Ensure Ollama daemon is running
            phase = .startingOllama
            progress = 0.1
            detailText = "正在启动本地推理引擎…"
            try await ensureOllamaRunning()

            let base = normalizedOllamaBaseURL()
            let currentModels = await fetchInstalledModels(baseURL: base) ?? []
            installedModels = currentModels

            let alreadyHas = currentModels.contains { tag in
                tag == option.id || tag == "\(option.id):latest"
            }

            // 3. Download & import free open-source Qwen3 GGUF from ModelScope
            if !alreadyHas {
                phase = .downloadingModel
                progress = 0
                detailText = "连接 ModelScope 镜像源…"
                let ggufURL = cacheDir.appendingPathComponent(option.ggufFilename)
                try await downloadFileResumable(
                    urls: [option.modelScopeURL],
                    to: ggufURL,
                    stageLabel: "下载 \(option.displayTitle)"
                )
                try Task.checkCancellation()

                phase = .importingModel
                progress = 0.95
                detailText = "正在导入 \(option.id) 到 Ollama…"
                try await importGGUFIntoOllama(ggufURL: ggufURL, modelTag: option.id, cacheDir: cacheDir)
                // Clean temporary GGUF copy to free disk space immediately
                try? FileManager.default.removeItem(at: ggufURL)
            }

            try Task.checkCancellation()

            // 4. Configure PaperDrop & run quick live self-test
            phase = .verifying
            progress = 0.98
            detailText = "正在自检模型连通性…"

            let store = VaultStore.shared
            var cfg = store.settings.config(for: .ollama)
            cfg.baseURL = AIProvider.ollama.defaultBaseURL
            cfg.model = option.id
            store.settings.setConfig(cfg, for: .ollama)
            store.settings.activeProvider = .ollama
            store.saveSettings()

            let sampleNB = store.notebooks.first ?? Notebook(name: "论文精读")
            _ = try await AIService.classifySingleEntry(
                rawText: "感知时序锚点对齐提升多轨拟音一致性。",
                notebook: sampleNB,
                existingCategories: [],
                provider: .ollama,
                config: cfg
            )

            await refreshStatus()
            progress = 1.0
            phase = .completed("已就绪 · \(option.id)")
            detailText = ""
        } catch is CancellationError {
            phase = .idle
            progress = 0
            detailText = "已取消（下次可断点续传）"
        } catch {
            phase = .failed(error.localizedDescription)
            detailText = ""
        }
    }

    // MARK: - Resumable Streaming Downloader (Supports HTTP Range + Live MB/s Progress)

    private func downloadFileResumable(urls: [URL], to destinationURL: URL, stageLabel: String) async throws {
        var lastError: Error = NSError(domain: "LocalAISetup", code: -1, userInfo: [NSLocalizedDescriptionKey: "下载失败"])

        for url in urls {
            do {
                try await streamSingleURL(url, to: destinationURL, stageLabel: stageLabel)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func streamSingleURL(_ url: URL, to destinationURL: URL, stageLabel: String) async throws {
        let fm = FileManager.default
        var existingBytes: Int64 = 0
        if fm.fileExists(atPath: destinationURL.path),
           let attrs = try? fm.attributesOfItem(atPath: destinationURL.path),
           let size = attrs[.size] as? Int64, size > 0 {
            existingBytes = size
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        if existingBytes > 0 {
            request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
        }

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "LocalAISetup", code: -2, userInfo: [NSLocalizedDescriptionKey: "网络无响应"])
        }

        // Handle 416 (already fully downloaded!)
        if http.statusCode == 416 && existingBytes > 0 {
            progress = 1.0
            return
        }

        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "LocalAISetup", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(http.statusCode)）"])
        }

        let resuming = (http.statusCode == 206 && existingBytes > 0)
        if !resuming {
            existingBytes = 0
            fm.createFile(atPath: destinationURL.path, contents: nil)
        }

        let expectedRemaining = http.expectedContentLength
        let totalExpected: Int64 = expectedRemaining > 0 ? (existingBytes + expectedRemaining) : -1

        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }
        if resuming {
            try handle.seekToEnd()
        }

        var downloaded: Int64 = existingBytes
        var buffer = Data()
        buffer.reserveCapacity(262_144) // 256 KB write chunks
        var lastTick = Date()
        var bytesSinceTick: Int64 = 0

        for try await byte in asyncBytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 262_144 {
                try handle.write(contentsOf: buffer)
                downloaded += Int64(buffer.count)
                bytesSinceTick += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)

                let now = Date()
                let dt = now.timeIntervalSince(lastTick)
                if dt >= 0.25 {
                    let mbps = (Double(bytesSinceTick) / 1_048_576.0) / max(dt, 0.05)
                    updateDownloadProgress(downloaded: downloaded, total: totalExpected, speedMBs: mbps, stageLabel: stageLabel)
                    lastTick = now
                    bytesSinceTick = 0
                }
            }
        }

        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            downloaded += Int64(buffer.count)
        }
        updateDownloadProgress(downloaded: downloaded, total: totalExpected, speedMBs: 0, stageLabel: stageLabel)
    }

    private func updateDownloadProgress(downloaded: Int64, total: Int64, speedMBs: Double, stageLabel: String) {
        let dlText = formatBytes(downloaded)
        if total > 0 {
            let p = min(0.99, max(0.0, Double(downloaded) / Double(total)))
            progress = p
            let totText = formatBytes(total)
            if speedMBs > 0.05 {
                detailText = "\(stageLabel)  \(dlText) / \(totText)  ·  \(String(format: "%.1f MB/s", speedMBs))"
            } else {
                detailText = "\(stageLabel)  \(dlText) / \(totText)"
            }
        } else {
            detailText = "\(stageLabel)  已下载 \(dlText)"
        }
    }

    // MARK: - Ollama Install / Launch / Import Helpers

    private func installOllamaFromZip(zipURL: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tmpExtract = zipURL.deletingLastPathComponent().appendingPathComponent("ollama-extract", isDirectory: true)
            try? fm.removeItem(at: tmpExtract)
            try fm.createDirectory(at: tmpExtract, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmpExtract) }

            let status = try Self.runProcess("/usr/bin/ditto", ["-xk", zipURL.path, tmpExtract.path])
            guard status.code == 0 else {
                throw NSError(domain: "LocalAISetup", code: Int(status.code), userInfo: [NSLocalizedDescriptionKey: "解压 Ollama 失败"])
            }

            let extractedApp = tmpExtract.appendingPathComponent("Ollama.app")
            guard fm.fileExists(atPath: extractedApp.path) else {
                throw NSError(domain: "LocalAISetup", code: -3, userInfo: [NSLocalizedDescriptionKey: "安装包内未找到 Ollama.app"])
            }

            // Try /Applications first; fall back to ~/Applications if non-admin user
            let systemApps = URL(fileURLWithPath: "/Applications/Ollama.app")
            let userAppsDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications", isDirectory: true)
            let userApps = userAppsDir.appendingPathComponent("Ollama.app")

            let target: URL
            if fm.isWritableFile(atPath: "/Applications") {
                try? fm.removeItem(at: systemApps)
                try fm.moveItem(at: extractedApp, to: systemApps)
                target = systemApps
            } else {
                try fm.createDirectory(at: userAppsDir, withIntermediateDirectories: true)
                try? fm.removeItem(at: userApps)
                try fm.moveItem(at: extractedApp, to: userApps)
                target = userApps
            }

            _ = try? Self.runProcess("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
        }.value
    }

    private func ensureOllamaRunning() async throws {
        let base = normalizedOllamaBaseURL()
        if await fetchInstalledModels(baseURL: base) != nil {
            ollamaRunning = true
            return
        }

        if let appURL = findOllamaAppURL() {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = false
            cfg.hides = true
            _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: cfg)
        } else if let bin = findOllamaBinary() {
            // Start `ollama serve` detached if CLI-only installation
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["serve"]
            try? p.run()
        } else {
            throw NSError(domain: "LocalAISetup", code: -4, userInfo: [NSLocalizedDescriptionKey: "未找到已安装的 Ollama"])
        }

        // Poll until 127.0.0.1:11434 responds (up to 20s)
        for _ in 0..<40 {
            try Task.checkCancellation()
            if await fetchInstalledModels(baseURL: base) != nil {
                ollamaRunning = true
                return
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw NSError(domain: "LocalAISetup", code: -5, userInfo: [NSLocalizedDescriptionKey: "Ollama 启动超时，请手动打开一次 Ollama 后重试"])
    }

    private func importGGUFIntoOllama(ggufURL: URL, modelTag: String, cacheDir: URL) async throws {
        guard let bin = findOllamaBinary() else {
            throw NSError(domain: "LocalAISetup", code: -6, userInfo: [NSLocalizedDescriptionKey: "未找到 ollama 命令行工具"])
        }

        let modelfileURL = cacheDir.appendingPathComponent("PaperDrop.Modelfile")
        let modelfileContent = """
        FROM \(ggufURL.path)
        PARAMETER temperature 0.2
        PARAMETER top_p 0.8
        PARAMETER num_ctx 8192
        TEMPLATE \"\"\"{{- if .System }}<|im_start|>system
        {{ .System }}<|im_end|>
        {{ end }}{{- range .Messages }}<|im_start|>{{ .Role }}
        {{ .Content }}<|im_end|>
        {{ end }}<|im_start|>assistant
        <think>

        </think>

        \"\"\"
        PARAMETER stop <|im_end|>
        PARAMETER stop <|endoftext|>
        """
        try modelfileContent.write(to: modelfileURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: modelfileURL) }

        try await Task.detached(priority: .userInitiated) {
            let res = try Self.runProcess(bin, ["create", modelTag, "-f", modelfileURL.path])
            guard res.code == 0 else {
                let msg = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
                throw NSError(domain: "LocalAISetup", code: Int(res.code), userInfo: [NSLocalizedDescriptionKey: "导入模型失败：\(String(msg.prefix(100)))"])
            }
        }.value
    }

    // MARK: - Utilities

    private func normalizedOllamaBaseURL() -> String {
        var base = VaultStore.shared.settings.config(for: .ollama).baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = AIProvider.ollama.defaultBaseURL }
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }

    private func fetchInstalledModels(baseURL: String) async -> [String]? {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }
        struct TagsResp: Decodable {
            struct ModelItem: Decodable { let name: String }
            let models: [ModelItem]?
        }
        guard let parsed = try? JSONDecoder().decode(TagsResp.self, from: data) else { return [] }
        return (parsed.models ?? []).map(\.name)
    }

    private func findOllamaAppURL() -> URL? {
        let candidates = [
            URL(fileURLWithPath: "/Applications/Ollama.app"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/Ollama.app")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func findOllamaBinary() -> String? {
        let candidates = [
            "/Applications/Ollama.app/Contents/Resources/ollama",
            "\(NSHomeDirectory())/Applications/Ollama.app/Contents/Resources/ollama",
            "/usr/local/bin/ollama",
            "/opt/homebrew/bin/ollama"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func cacheDirectoryURL() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return caches.appendingPathComponent("PaperDrop", isDirectory: true)
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }

    private nonisolated static func runProcess(_ executable: String, _ args: [String]) throws -> (code: Int32, output: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return (proc.terminationStatus, text)
    }
}
