import Foundation
import Combine
import AppKit

@MainActor
final class VaultStore: ObservableObject {
    static let shared = VaultStore()

    @Published var notebooks: [Notebook] = []
    @Published var entries: [ClipEntry] = []
    @Published var settings: AppSettings = .default
    @Published var isAIWorking: Bool = false
    @Published var organizingNotebookID: UUID? = nil
    @Published var statusBanner: String? = nil

    private let appSupportDir: URL
    private let settingsURL: URL
    private let indexURL: URL
    private var folderWatchSources: [DispatchSourceFileSystemObject] = []
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private struct VaultSnapshot: Codable {
        var notebooks: [Notebook]
        var entries: [ClipEntry]
    }

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("PaperDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.appSupportDir = dir
        self.settingsURL = dir.appendingPathComponent("settings_v3.json")
        self.indexURL = dir.appendingPathComponent("vault_index.json")

        loadSettings()
        loadVault()
        reconcileWithDisk(notifyUser: false)
        rebuildDirectoryWatchers()
    }

    var vaultURL: URL {
        URL(fileURLWithPath: settings.vaultPath, isDirectory: true)
    }

    private var legacyDBURL: URL {
        vaultURL.appendingPathComponent(".paperdrop-notebooks.json")
    }

    var canRunActiveAI: Bool {
        let p = settings.activeProvider
        if !p.requiresAPIKey { return true }
        return !settings.activeConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Up to 5 formal folders pinned to the outer ring (the `+` create orb is always rendered alongside them).
    var pinnedNotebooks: [Notebook] {
        Array(notebooks.filter(\.isPinnedToRing).prefix(Notebook.maxPinnedCount))
    }

    var hasFreePinSlot: Bool {
        pinnedNotebooks.count < Notebook.maxPinnedCount
    }

    // MARK: - Timing A: First-Time Root Directory Confirmation (One-Time Only)

    func confirmRootDirectoryIfNeeded() {
        guard !settings.hasConfirmedRootDirectory else { return }
        ensureVaultDirectory()

        let panel = NSOpenPanel()
        panel.title = "选择本地存储位置"
        panel.prompt = "选定此目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = vaultURL

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let chosen = panel.url {
            settings.vaultPath = chosen.path
        }
        settings.hasConfirmedRootDirectory = true
        saveSettings()
    }

    // MARK: - Real 1:1 Local Directory Paths (Folder + Subfolders + assets/)

    func folderDirectoryURL(for notebook: Notebook) -> URL {
        if let custom = notebook.customDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return vaultURL.appendingPathComponent(sanitizeFilename(notebook.name), isDirectory: true)
    }

    func subfolderDirectoryURL(for subfolder: Subfolder, in notebook: Notebook) -> URL {
        folderDirectoryURL(for: notebook).appendingPathComponent(sanitizeFilename(subfolder.name), isDirectory: true)
    }

    func targetDirectoryURL(for notebook: Notebook, subfolderID: UUID?) -> URL {
        if let subID = subfolderID, let sub = notebook.subfolders.first(where: { $0.id == subID }) {
            return subfolderDirectoryURL(for: sub, in: notebook)
        }
        return folderDirectoryURL(for: notebook)
    }

    func markdownFileURL(for notebook: Notebook, subfolderID: UUID? = nil) -> URL {
        if let subID = subfolderID, let sub = notebook.subfolders.first(where: { $0.id == subID }) {
            let dir = subfolderDirectoryURL(for: sub, in: notebook)
            return dir.appendingPathComponent("\(sanitizeFilename(sub.name)).md")
        }
        let dir = folderDirectoryURL(for: notebook)
        return dir.appendingPathComponent("\(sanitizeFilename(notebook.name)).md")
    }

    func imageFileURL(for entry: ClipEntry) -> URL? {
        guard let rel = entry.imageRelativePath, !rel.isEmpty,
              let nb = notebook(for: entry.notebookID) else { return nil }
        let baseDir = targetDirectoryURL(for: nb, subfolderID: entry.subfolderID)
        return baseDir.appendingPathComponent(rel)
    }

    // MARK: - Queries

    func entries(in notebookID: UUID, subfolderID: UUID? = nil, includeAllSubfolders: Bool = false) -> [ClipEntry] {
        entries
            .filter { item in
                guard item.notebookID == notebookID else { return false }
                if includeAllSubfolders { return true }
                return item.subfolderID == subfolderID
            }
            .sorted {
                if $0.category != $1.category { return $0.category < $1.category }
                if $0.orderIndex != $1.orderIndex { return $0.orderIndex < $1.orderIndex }
                return $0.createdAt < $1.createdAt
            }
    }

    func groupedEntries(in notebookID: UUID, subfolderID: UUID? = nil) -> [CategoryGroup] {
        let list = entries.filter { $0.notebookID == notebookID && $0.subfolderID == subfolderID }
        var buckets: [String: [ClipEntry]] = [:]
        var categoryOrder: [String] = []
        for item in list.sorted(by: { $0.createdAt < $1.createdAt }) {
            let cat = item.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未归类" : item.category
            if buckets[cat] == nil {
                categoryOrder.append(cat)
                buckets[cat] = []
            }
            buckets[cat]?.append(item)
        }
        categoryOrder.sort { a, b in
            if a == "未归类" || a == "待归类" { return false }
            if b == "未归类" || b == "待归类" { return true }
            let minA = buckets[a]?.map(\.orderIndex).min() ?? 999
            let minB = buckets[b]?.map(\.orderIndex).min() ?? 999
            if minA != minB { return minA < minB }
            return a < b
        }
        return categoryOrder.map { name in
            let sorted = (buckets[name] ?? []).sorted {
                if $0.orderIndex != $1.orderIndex { return $0.orderIndex < $1.orderIndex }
                return $0.createdAt < $1.createdAt
            }
            return CategoryGroup(name: name, entries: sorted)
        }
    }

    func categories(in notebookID: UUID, subfolderID: UUID? = nil) -> [String] {
        groupedEntries(in: notebookID, subfolderID: subfolderID).map(\.name)
    }

    func entryCount(in notebookID: UUID, subfolderID: UUID? = nil, includeAllSubfolders: Bool = true) -> Int {
        entries.filter { item in
            guard item.notebookID == notebookID else { return false }
            if includeAllSubfolders && subfolderID == nil { return true }
            return item.subfolderID == subfolderID
        }.count
    }

    func notebook(for id: UUID) -> Notebook? {
        notebooks.first { $0.id == id }
    }

    func subfolder(for id: UUID?, in notebook: Notebook) -> Subfolder? {
        guard let id else { return nil }
        return notebook.subfolders.first { $0.id == id }
    }

    // MARK: - Formal Folder CRUD & Pin Management (0 to 5+ folders)

    @discardableResult
    func createNotebook(
        name: String,
        description: String,
        sfSymbol: String,
        colorHex: String = "#1D1D1F",
        customParentDirectory: URL? = nil,
        pinToRing: Bool? = nil,
        replacePinnedID: UUID? = nil,
        initialPayload: IncomingDropPayload? = nil
    ) -> Notebook {
        // Timing A: confirm default root directory once on very first save if user didn't pick a custom path
        if customParentDirectory == nil {
            confirmRootDirectoryIfNeeded()
        } else if !settings.hasConfirmedRootDirectory {
            settings.hasConfirmedRootDirectory = true
            saveSettings()
        }

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "新建文件夹" : cleanName

        let shouldPin: Bool
        if let explicitPin = pinToRing {
            shouldPin = explicitPin
        } else {
            shouldPin = hasFreePinSlot
        }

        if shouldPin && !hasFreePinSlot {
            if let swapID = replacePinnedID, let idx = notebooks.firstIndex(where: { $0.id == swapID }) {
                notebooks[idx].isPinnedToRing = false
            } else if let lastPinned = pinnedNotebooks.last,
                      let idx = notebooks.firstIndex(where: { $0.id == lastPinned.id }) {
                notebooks[idx].isPinnedToRing = false
            }
        }

        let customDirPath: String?
        if let parent = customParentDirectory {
            customDirPath = parent.appendingPathComponent(sanitizeFilename(finalName), isDirectory: true).path
        } else {
            customDirPath = nil
        }

        let nb = Notebook(
            name: finalName,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            sfSymbol: sfSymbol,
            colorHex: colorHex,
            isPinnedToRing: shouldPin,
            customDirectoryPath: customDirPath
        )
        notebooks.append(nb)

        let dir = folderDirectoryURL(for: nb)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        persistAll()
        rebuildDirectoryWatchers()
        showTransientStatus("已创建「\(nb.name)」")

        if let payload = initialPayload, !payload.isEmpty {
            addClip(payload: payload, to: nb.id, subfolderID: nil, sourceHint: "")
        }
        return nb
    }

    func updateNotebook(_ updated: Notebook) {
        guard let idx = notebooks.firstIndex(where: { $0.id == updated.id }) else { return }
        let oldNB = notebooks[idx]
        let oldDir = folderDirectoryURL(for: oldNB)
        var copy = updated
        copy.updatedAt = Date()

        // If renamed and using default vault directory (or custom dir), rename physical folder & .md cleanly
        if oldNB.name != copy.name {
            stopDirectoryWatchers()
            let newFolderName = sanitizeFilename(copy.name)
            let newDir: URL
            if let custom = oldNB.customDirectoryPath, !custom.isEmpty {
                let parent = URL(fileURLWithPath: custom).deletingLastPathComponent()
                newDir = parent.appendingPathComponent(newFolderName, isDirectory: true)
                copy.customDirectoryPath = newDir.path
            } else {
                newDir = vaultURL.appendingPathComponent(newFolderName, isDirectory: true)
            }
            if oldDir.path != newDir.path, FileManager.default.fileExists(atPath: oldDir.path) {
                try? FileManager.default.moveItem(at: oldDir, to: newDir)
                let oldMD = newDir.appendingPathComponent("\(sanitizeFilename(oldNB.name)).md")
                let newMD = newDir.appendingPathComponent("\(newFolderName).md")
                if FileManager.default.fileExists(atPath: oldMD.path) {
                    try? FileManager.default.moveItem(at: oldMD, to: newMD)
                }
            }
        }

        notebooks[idx] = copy
        persistAll()
        rebuildDirectoryWatchers()
    }

    func deleteNotebook(id: UUID) {
        guard let idx = notebooks.firstIndex(where: { $0.id == id }) else { return }
        stopDirectoryWatchers()
        let removed = notebooks.remove(at: idx)
        entries.removeAll { $0.notebookID == id }

        let dir = folderDirectoryURL(for: removed)
        if FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        }

        persistIndexOnly()
        rebuildDirectoryWatchers()
        showTransientStatus("已删除「\(removed.name)」")
    }

    /// Pin or unpin a folder on the outer ring (strictly capped at 5 pinned folders).
    func setPinned(_ pinned: Bool, for notebookID: UUID, replacing replaceID: UUID? = nil) {
        guard let idx = notebooks.firstIndex(where: { $0.id == notebookID }) else { return }
        if pinned {
            if !notebooks[idx].isPinnedToRing && !hasFreePinSlot {
                if let swapID = replaceID, let swapIdx = notebooks.firstIndex(where: { $0.id == swapID }) {
                    notebooks[swapIdx].isPinnedToRing = false
                } else if let last = pinnedNotebooks.last,
                          let swapIdx = notebooks.firstIndex(where: { $0.id == last.id }) {
                    notebooks[swapIdx].isPinnedToRing = false
                }
            }
            notebooks[idx].isPinnedToRing = true
            showTransientStatus("「\(notebooks[idx].name)」已常驻外圈")
        } else {
            notebooks[idx].isPinnedToRing = false
            showTransientStatus("「\(notebooks[idx].name)」已取消外圈常驻")
        }
        notebooks[idx].updatedAt = Date()
        persistAll()
    }

    /// Timing C: Relocate an existing folder's physical directory (`.md` + `assets/` + subfolders) to a new parent folder.
    func relocateNotebook(id: UUID, toParent parentURL: URL) {
        guard let idx = notebooks.firstIndex(where: { $0.id == id }) else { return }
        let nb = notebooks[idx]
        let oldDir = folderDirectoryURL(for: nb)
        let folderName = sanitizeFilename(nb.name)
        var targetDir = parentURL.appendingPathComponent(folderName, isDirectory: true)

        guard oldDir.standardizedFileURL != targetDir.standardizedFileURL else { return }

        if FileManager.default.fileExists(atPath: targetDir.path) {
            targetDir = parentURL.appendingPathComponent("\(folderName)_\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        }

        do {
            stopDirectoryWatchers()
            try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: oldDir.path) {
                try FileManager.default.moveItem(at: oldDir, to: targetDir)
            } else {
                try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
            }
            notebooks[idx].customDirectoryPath = targetDir.path
            notebooks[idx].updatedAt = Date()
            persistAll()
            rebuildDirectoryWatchers()
            showTransientStatus("已移至 \(parentURL.lastPathComponent)")
        } catch {
            rebuildDirectoryWatchers()
            showTransientStatus("移动失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Subfolder CRUD (2nd-Level Outer Orbs)

    @discardableResult
    func addSubfolder(to notebookID: UUID, name: String, description: String = "", colorHex: String? = nil) -> Subfolder? {
        guard let idx = notebooks.firstIndex(where: { $0.id == notebookID }) else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let sub = Subfolder(
            name: clean,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            colorHex: colorHex ?? notebooks[idx].colorHex
        )
        notebooks[idx].subfolders.append(sub)
        notebooks[idx].updatedAt = Date()

        let subDir = subfolderDirectoryURL(for: sub, in: notebooks[idx])
        try? FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        persistAll()
        rebuildDirectoryWatchers()
        showTransientStatus("已新建子文件夹「\(sub.name)」")
        return sub
    }

    func updateSubfolder(_ updated: Subfolder, in notebookID: UUID) {
        guard let nbIdx = notebooks.firstIndex(where: { $0.id == notebookID }),
              let subIdx = notebooks[nbIdx].subfolders.firstIndex(where: { $0.id == updated.id }) else { return }
        let oldSub = notebooks[nbIdx].subfolders[subIdx]
        if oldSub.name != updated.name {
            stopDirectoryWatchers()
            let oldDir = subfolderDirectoryURL(for: oldSub, in: notebooks[nbIdx])
            let newDir = subfolderDirectoryURL(for: updated, in: notebooks[nbIdx])
            if oldDir.path != newDir.path, FileManager.default.fileExists(atPath: oldDir.path) {
                try? FileManager.default.moveItem(at: oldDir, to: newDir)
                let oldMD = newDir.appendingPathComponent("\(sanitizeFilename(oldSub.name)).md")
                let newMD = newDir.appendingPathComponent("\(sanitizeFilename(updated.name)).md")
                if FileManager.default.fileExists(atPath: oldMD.path) {
                    try? FileManager.default.moveItem(at: oldMD, to: newMD)
                }
            }
        }
        notebooks[nbIdx].subfolders[subIdx] = updated
        notebooks[nbIdx].updatedAt = Date()
        persistAll()
        rebuildDirectoryWatchers()
    }

    func deleteSubfolder(id subfolderID: UUID, in notebookID: UUID) {
        guard let nbIdx = notebooks.firstIndex(where: { $0.id == notebookID }),
              let subIdx = notebooks[nbIdx].subfolders.firstIndex(where: { $0.id == subfolderID }) else { return }
        stopDirectoryWatchers()
        let removed = notebooks[nbIdx].subfolders.remove(at: subIdx)
        // Move entries in deleted subfolder up to parent folder root (never silently destroy user's notes)
        let parentDir = folderDirectoryURL(for: notebooks[nbIdx])
        let oldSubDir = subfolderDirectoryURL(for: removed, in: notebooks[nbIdx])
        for i in entries.indices where entries[i].notebookID == notebookID && entries[i].subfolderID == subfolderID {
            if let rel = entries[i].imageRelativePath {
                moveImageAsset(relativePath: rel, fromDir: oldSubDir, toDir: parentDir)
            }
            entries[i].subfolderID = nil
        }
        if FileManager.default.fileExists(atPath: oldSubDir.path) {
            try? FileManager.default.trashItem(at: oldSubDir, resultingItemURL: nil)
        }
        notebooks[nbIdx].updatedAt = Date()
        persistAll()
        rebuildDirectoryWatchers()
        showTransientStatus("已删除子文件夹「\(removed.name)」")
    }

    // MARK: - Two-Way Disk Reconciliation (Finder Delete/Rename -> Immediate Orb & Subfolder Sync)

    func reconcileWithDisk(notifyUser: Bool = true) {
        let fm = FileManager.default
        var removedFolderNames: [String] = []
        var removedSubNames: [String] = []
        var changed = false

        var survivingNotebooks: [Notebook] = []
        var removedNotebookIDs: Set<UUID> = []
        var removedSubfolderIDs: Set<UUID> = []

        for var nb in notebooks {
            let nbDir = folderDirectoryURL(for: nb)
            var isDir: ObjCBool = false
            if !fm.fileExists(atPath: nbDir.path, isDirectory: &isDir) || !isDir.boolValue {
                removedNotebookIDs.insert(nb.id)
                removedFolderNames.append(nb.name)
                changed = true
                continue
            }

            if !nb.subfolders.isEmpty {
                var survivingSubs: [Subfolder] = []
                for sub in nb.subfolders {
                    let subDir = subfolderDirectoryURL(for: sub, in: nb)
                    var subIsDir: ObjCBool = false
                    if !fm.fileExists(atPath: subDir.path, isDirectory: &subIsDir) || !subIsDir.boolValue {
                        removedSubfolderIDs.insert(sub.id)
                        removedSubNames.append(sub.name)
                        changed = true
                    } else {
                        survivingSubs.append(sub)
                    }
                }
                nb.subfolders = survivingSubs
            }
            survivingNotebooks.append(nb)
        }

        guard changed else { return }

        notebooks = survivingNotebooks
        if !removedNotebookIDs.isEmpty {
            entries.removeAll { removedNotebookIDs.contains($0.notebookID) }
        }
        if !removedSubfolderIDs.isEmpty {
            entries.removeAll { entry in
                guard let subID = entry.subfolderID else { return false }
                return removedSubfolderIDs.contains(subID)
            }
        }

        persistIndexOnly()
        rebuildDirectoryWatchers()

        if notifyUser {
            if let first = removedFolderNames.first {
                showTransientStatus("已同步移除「\(first)」")
            } else if let firstSub = removedSubNames.first {
                showTransientStatus("已同步移除子文件夹「\(firstSub)」")
            }
        }
    }

    private func stopDirectoryWatchers() {
        for src in folderWatchSources {
            src.cancel()
        }
        folderWatchSources.removeAll()
    }

    private func rebuildDirectoryWatchers() {
        stopDirectoryWatchers()
        var paths: [String] = []
        for nb in notebooks {
            paths.append(folderDirectoryURL(for: nb).path)
            for sub in nb.subfolders {
                paths.append(subfolderDirectoryURL(for: sub, in: nb).path)
            }
        }

        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.delete, .rename, .revoke],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                Task { @MainActor in
                    self?.reconcileWithDisk(notifyUser: true)
                }
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            folderWatchSources.append(source)
        }
    }

    // MARK: - Dual-Track Clip Ingestion (Text + Images + Vision OCR + Center-Orb AI Auto-Route)

    /// Track 2: User dragged directly onto a specific Folder orb or Subfolder orb (strictly respects user's choice).
    @discardableResult
    func addClip(
        payload: IncomingDropPayload,
        to notebookID: UUID,
        subfolderID: UUID? = nil,
        sourceHint: String = ""
    ) -> ClipEntry? {
        guard !payload.isEmpty, let nb = notebook(for: notebookID) else { return nil }
        confirmRootDirectoryIfNeeded()

        let preservedText = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetDir = targetDirectoryURL(for: nb, subfolderID: subfolderID)
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var savedRelPath: String? = nil
        if let imgData = payload.imageData {
            if let saved = try? ImageOCRService.saveOriginalImage(data: imgData, ext: payload.imageExtension, into: targetDir) {
                savedRelPath = saved.relativePath
            }
        }

        let nextIndex = entries.filter { $0.notebookID == notebookID && $0.subfolderID == subfolderID }.count + 1
        let entry = ClipEntry(
            notebookID: notebookID,
            subfolderID: subfolderID,
            rawText: preservedText,
            imageRelativePath: savedRelPath,
            ocrText: nil,
            category: "待归类",
            orderIndex: nextIndex,
            keywords: extractLocalKeywords(from: preservedText),
            sourceHint: sourceHint
        )
        entries.append(entry)
        persistAll()

        let subName = subfolder(for: subfolderID, in: nb)?.name
        let destLabel = subName != nil ? "\(nb.name) · \(subName!)" : nb.name
        showTransientStatus("已收入「\(destLabel)」")

        let imgDataCopy = payload.imageData
        Task {
            await processEntryOCRAndClassify(entryID: entry.id, imageData: imgDataCopy)
        }
        return entry
    }

    /// Convenience wrapper for text-only callers.
    @discardableResult
    func addClip(rawText: String, to notebookID: UUID, subfolderID: UUID? = nil, sourceHint: String = "") -> ClipEntry? {
        addClip(payload: IncomingDropPayload(text: rawText), to: notebookID, subfolderID: subfolderID, sourceHint: sourceHint)
    }

    /// Track 1: User dropped text or image directly onto the Center Pen orb -> AI auto-routes into best folder/subfolder!
    func addClipWithAIAutoRoute(payload: IncomingDropPayload, sourceHint: String = "") {
        guard !payload.isEmpty, let fallbackNB = notebooks.first else { return }
        confirmRootDirectoryIfNeeded()

        let preservedText = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackDir = folderDirectoryURL(for: fallbackNB)
        try? FileManager.default.createDirectory(at: fallbackDir, withIntermediateDirectories: true)

        var savedRelPath: String? = nil
        if let imgData = payload.imageData {
            if let saved = try? ImageOCRService.saveOriginalImage(data: imgData, ext: payload.imageExtension, into: fallbackDir) {
                savedRelPath = saved.relativePath
            }
        }

        let entry = ClipEntry(
            notebookID: fallbackNB.id,
            subfolderID: nil,
            rawText: preservedText,
            imageRelativePath: savedRelPath,
            ocrText: nil,
            category: "待归类",
            orderIndex: entries.filter { $0.notebookID == fallbackNB.id }.count + 1,
            keywords: extractLocalKeywords(from: preservedText),
            sourceHint: sourceHint
        )
        entries.append(entry)
        persistAll()

        let imgDataCopy = payload.imageData
        Task {
            await autoRouteAndClassifyEntry(entryID: entry.id, imageData: imgDataCopy)
        }
    }

    private func processEntryOCRAndClassify(entryID: UUID, imageData: Data?) async {
        // Step 1: Run offline macOS Vision OCR if an image was attached
        var ocrText: String? = nil
        var b64JPEG: String? = nil
        if let imgData = imageData {
            let recognized = await ImageOCRService.recognizeText(from: imgData)
            if !recognized.isEmpty {
                ocrText = recognized
                if let idx = entries.firstIndex(where: { $0.id == entryID }) {
                    entries[idx].ocrText = recognized
                    if entries[idx].keywords.isEmpty {
                        entries[idx].keywords = extractLocalKeywords(from: recognized)
                    }
                    persistAll()
                }
            }
            if settings.activeProvider.supportsMultimodalImage {
                b64JPEG = ImageOCRService.makeMultimodalBase64JPEG(from: imgData)
            }
        }

        // Step 2: Classify inside the user-selected folder/subfolder
        guard settings.autoOrganizeOnDrop && canRunActiveAI else { return }
        await organizeSingleEntryWithAI(entryID: entryID, imageBase64JPEG: b64JPEG, precomputedOCR: ocrText)
    }

    private func autoRouteAndClassifyEntry(entryID: UUID, imageData: Data?) async {
        let provider = settings.activeProvider
        let config = settings.activeConfig

        isAIWorking = true
        statusBanner = "\(provider.displayName) 智能分发中…"
        defer {
            isAIWorking = false
            organizingNotebookID = nil
        }

        // Step 1: OCR & optional multimodal JPEG
        var ocrText: String? = nil
        var b64JPEG: String? = nil
        if let imgData = imageData {
            let recognized = await ImageOCRService.recognizeText(from: imgData)
            if !recognized.isEmpty {
                ocrText = recognized
                if let idx = entries.firstIndex(where: { $0.id == entryID }) {
                    entries[idx].ocrText = recognized
                    persistAll()
                }
            }
            if provider.supportsMultimodalImage {
                b64JPEG = ImageOCRService.makeMultimodalBase64JPEG(from: imgData)
            }
        }

        guard let currentIdx = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let entry = entries[currentIdx]

        guard canRunActiveAI else {
            let fallbackName = notebook(for: entry.notebookID)?.name ?? "文件夹"
            showTransientStatus("已暂存「\(fallbackName)」")
            return
        }

        var catMap: [UUID: [String]] = [:]
        for nb in notebooks {
            catMap[nb.id] = categories(in: nb.id).filter { $0 != "待归类" && $0 != "未归类" }
        }

        do {
            let decision = try await AIService.routeAndClassifyDrop(
                rawText: entry.rawText,
                ocrText: ocrText ?? entry.ocrText,
                imageBase64JPEG: b64JPEG,
                folders: notebooks,
                existingCategoriesByFolder: catMap,
                provider: provider,
                config: config
            )

            guard let idx = entries.firstIndex(where: { $0.id == entryID }) else { return }
            let targetNB = UUID(uuidString: decision.folderID).flatMap { notebook(for: $0) }
                ?? notebook(for: entries[idx].notebookID)
                ?? notebooks.first
            guard let finalNB = targetNB else { return }

            let finalSub: Subfolder?
            if let subStr = decision.subfolderID, let subUUID = UUID(uuidString: subStr) {
                finalSub = finalNB.subfolders.first(where: { $0.id == subUUID })
            } else {
                finalSub = nil
            }

            // Physically move image asset if folder/subfolder changed
            let oldNB = notebook(for: entries[idx].notebookID)
            let oldDir = oldNB.map { targetDirectoryURL(for: $0, subfolderID: entries[idx].subfolderID) }
            let newDir = targetDirectoryURL(for: finalNB, subfolderID: finalSub?.id)
            if let rel = entries[idx].imageRelativePath, let oldDir, oldDir.standardizedFileURL != newDir.standardizedFileURL {
                moveImageAsset(relativePath: rel, fromDir: oldDir, toDir: newDir)
            }

            var updated = entries[idx]
            updated.notebookID = finalNB.id
            updated.subfolderID = finalSub?.id
            updated.category = decision.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "核心摘录" : decision.category
            if !decision.keywords.isEmpty {
                updated.keywords = decision.keywords
            }
            let sameCatCount = entries.filter {
                $0.notebookID == finalNB.id && $0.subfolderID == finalSub?.id && $0.category == updated.category && $0.id != entryID
            }.count
            updated.orderIndex = sameCatCount + 1
            updated.updatedAt = Date()
            entries[idx] = updated
            persistAll()

            let pathLabel = finalSub != nil ? "\(finalNB.name) · \(finalSub!.name) · \(updated.category)" : "\(finalNB.name) · \(updated.category)"
            showTransientStatus("已智能归入「\(pathLabel)」")
        } catch {
            let fallbackName = notebook(for: entry.notebookID)?.name ?? "文件夹"
            showTransientStatus("已存「\(fallbackName)」（\(error.localizedDescription)）")
        }
    }

    func updateEntry(_ updated: ClipEntry) {
        guard let idx = entries.firstIndex(where: { $0.id == updated.id }) else { return }
        let old = entries[idx]
        if old.notebookID != updated.notebookID || old.subfolderID != updated.subfolderID,
           let rel = old.imageRelativePath,
           let oldNB = notebook(for: old.notebookID),
           let newNB = notebook(for: updated.notebookID) {
            let oldDir = targetDirectoryURL(for: oldNB, subfolderID: old.subfolderID)
            let newDir = targetDirectoryURL(for: newNB, subfolderID: updated.subfolderID)
            if oldDir.standardizedFileURL != newDir.standardizedFileURL {
                moveImageAsset(relativePath: rel, fromDir: oldDir, toDir: newDir)
            }
        }
        var copy = updated
        copy.updatedAt = Date()
        entries[idx] = copy
        persistAll()
    }

    func deleteEntry(id: UUID) {
        if let entry = entries.first(where: { $0.id == id }),
           let imgURL = imageFileURL(for: entry) {
            try? FileManager.default.removeItem(at: imgURL)
        }
        entries.removeAll { $0.id == id }
        persistAll()
    }

    // MARK: - Multi-Provider AI Classification & Full-Folder Organization

    func organizeSingleEntryWithAI(
        entryID: UUID,
        imageBase64JPEG: String? = nil,
        precomputedOCR: String? = nil
    ) async {
        guard let entry = entries.first(where: { $0.id == entryID }),
              let nb = notebook(for: entry.notebookID) else { return }
        let sub = subfolder(for: entry.subfolderID, in: nb)
        let provider = settings.activeProvider
        let config = settings.activeConfig
        guard !provider.requiresAPIKey || !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        isAIWorking = true
        organizingNotebookID = nb.id
        statusBanner = "\(provider.displayName) 归类中…"
        defer {
            isAIWorking = false
            organizingNotebookID = nil
        }

        let existingCats = categories(in: nb.id, subfolderID: entry.subfolderID).filter { $0 != "待归类" && $0 != "未归类" }
        do {
            let res = try await AIService.classifySingleEntry(
                rawText: entry.rawText,
                ocrText: precomputedOCR ?? entry.ocrText,
                imageBase64JPEG: imageBase64JPEG,
                notebook: nb,
                subfolder: sub,
                existingCategories: existingCats,
                provider: provider,
                config: config
            )
            if let idx = entries.firstIndex(where: { $0.id == entryID }) {
                var updated = entries[idx]
                // Verbatim rawText & original image are NEVER modified!
                updated.category = res.category.isEmpty ? "核心摘录" : res.category
                if !res.keywords.isEmpty {
                    updated.keywords = res.keywords
                }
                let sameCatCount = entries.filter {
                    $0.notebookID == nb.id && $0.subfolderID == updated.subfolderID && $0.category == updated.category && $0.id != entryID
                }.count
                updated.orderIndex = sameCatCount + 1
                updated.updatedAt = Date()
                entries[idx] = updated
                persistAll()
                let label = sub != nil ? "\(nb.name) · \(sub!.name) · \(updated.category)" : "\(nb.name) · \(updated.category)"
                showTransientStatus("已归入「\(label)」")
            }
        } catch {
            showTransientStatus("原文已存（\(error.localizedDescription)）")
        }
    }

    func organizeNotebookWithAI(notebookID: UUID, subfolderID: UUID? = nil) async {
        guard let nb = notebook(for: notebookID) else { return }
        let sub = subfolder(for: subfolderID, in: nb)
        let nbEntries = entries.filter { $0.notebookID == notebookID && $0.subfolderID == subfolderID }
        guard !nbEntries.isEmpty else { return }

        let provider = settings.activeProvider
        let config = settings.activeConfig
        if provider.requiresAPIKey && config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showTransientStatus("请先填写 \(provider.displayName) API Key")
            return
        }

        isAIWorking = true
        organizingNotebookID = notebookID
        let targetName = sub?.name ?? nb.name
        statusBanner = "\(provider.displayName) 正在整理「\(targetName)」…"
        defer {
            isAIWorking = false
            organizingNotebookID = nil
        }

        do {
            let plan = try await AIService.organizeNotebook(
                notebook: nb,
                subfolder: sub,
                entries: nbEntries,
                provider: provider,
                config: config
            )
            for assignment in plan.assignments {
                guard let uuid = UUID(uuidString: assignment.id),
                      let idx = entries.firstIndex(where: { $0.id == uuid && $0.notebookID == notebookID && $0.subfolderID == subfolderID }) else { continue }
                var updated = entries[idx]
                updated.category = assignment.category
                updated.orderIndex = assignment.orderIndex
                if !assignment.keywords.isEmpty {
                    updated.keywords = assignment.keywords
                }
                updated.updatedAt = Date()
                entries[idx] = updated
            }
            if subfolderID == nil, let nbIdx = notebooks.firstIndex(where: { $0.id == notebookID }) {
                notebooks[nbIdx].overview = plan.overview
                notebooks[nbIdx].updatedAt = Date()
            }
            persistAll()
            showTransientStatus("「\(targetName)」整理完成")
        } catch {
            showTransientStatus("整理失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Persistence & Real Local Folder Markdown Mirror

    func saveSettings() {
        ensureVaultDirectory()
        if let data = try? encoder.encode(settings) {
            try? data.write(to: settingsURL, options: .atomic)
        }
    }

    private func loadSettings() {
        guard let data = try? Data(contentsOf: settingsURL),
              var loaded = try? decoder.decode(AppSettings.self, from: data) else { return }
        for p in AIProvider.allCases where loaded.providers[p.rawValue] == nil {
            loaded.providers[p.rawValue] = .default(for: p)
        }
        self.settings = loaded
    }

    func ensureVaultDirectory() {
        try? FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
    }

    private func loadVault() {
        if let data = try? Data(contentsOf: indexURL),
           let snapshot = try? decoder.decode(VaultSnapshot.self, from: data) {
            self.notebooks = snapshot.notebooks
            self.entries = snapshot.entries
            normalizePinnedCap()
            return
        }
        // Seamless one-time migration from legacy DB if it contains user data
        if let data = try? Data(contentsOf: legacyDBURL),
           let snapshot = try? decoder.decode(VaultSnapshot.self, from: data) {
            if !snapshot.entries.isEmpty {
                self.notebooks = snapshot.notebooks
                self.entries = snapshot.entries
                normalizePinnedCap()
                persistAll()
            } else {
                // Legacy auto-seeded empty placeholders -> start clean at 0 folders as agreed!
                self.notebooks = []
                self.entries = []
                persistIndexOnly()
            }
        }
    }

    private func normalizePinnedCap() {
        var pinnedCount = 0
        for i in notebooks.indices {
            if notebooks[i].isPinnedToRing {
                pinnedCount += 1
                if pinnedCount > Notebook.maxPinnedCount {
                    notebooks[i].isPinnedToRing = false
                }
            }
        }
    }

    private func persistIndexOnly() {
        let snapshot = VaultSnapshot(notebooks: notebooks, entries: entries)
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func persistAll() {
        persistIndexOnly()
        for nb in notebooks {
            writeMarkdownTree(for: nb)
        }
    }

    private func writeMarkdownTree(for notebook: Notebook) {
        let rootDir = folderDirectoryURL(for: notebook)
        try? FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        writeMarkdownFile(
            title: notebook.name,
            description: notebook.description,
            overview: notebook.overview,
            groups: groupedEntries(in: notebook.id, subfolderID: nil),
            to: markdownFileURL(for: notebook, subfolderID: nil)
        )

        for sub in notebook.subfolders {
            let subDir = subfolderDirectoryURL(for: sub, in: notebook)
            try? FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
            writeMarkdownFile(
                title: "\(notebook.name) / \(sub.name)",
                description: sub.description,
                overview: "",
                groups: groupedEntries(in: notebook.id, subfolderID: sub.id),
                to: markdownFileURL(for: notebook, subfolderID: sub.id)
            )
        }
    }

    private func writeMarkdownFile(title: String, description: String, overview: String, groups: [CategoryGroup], to url: URL) {
        var lines: [String] = ["# \(title)"]
        if !description.isEmpty {
            lines.append("")
            lines.append("> \(description)")
        }
        if !overview.isEmpty {
            lines.append("> \(overview)")
        }
        lines.append("")

        for group in groups {
            lines.append("## \(group.name)")
            lines.append("")
            for (i, entry) in group.entries.enumerated() {
                let kw = entry.keywords.map { "`\($0)`" }.joined(separator: " ")
                lines.append("### \(i + 1). \(kw.isEmpty ? "摘录" : kw)")
                lines.append("")
                if let imgRel = entry.imageRelativePath, !imgRel.isEmpty {
                    lines.append("![image](\(imgRel))")
                    lines.append("")
                }
                if !entry.rawText.isEmpty {
                    lines.append(entry.rawText)
                    lines.append("")
                }
            }
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func moveImageAsset(relativePath: String, fromDir: URL, toDir: URL) {
        let src = fromDir.appendingPathComponent(relativePath)
        let dst = toDir.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: src.path) else { return }
        try? FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: src, to: dst)
    }

    func openVaultInFinder() {
        ensureVaultDirectory()
        NSWorkspace.shared.open(vaultURL)
    }

    func openFolderInFinder(for notebook: Notebook, subfolderID: UUID? = nil) {
        let dir = targetDirectoryURL(for: notebook, subfolderID: subfolderID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func openMarkdownInDefaultApp(for notebook: Notebook, subfolderID: UUID? = nil) {
        writeMarkdownTree(for: notebook)
        NSWorkspace.shared.open(markdownFileURL(for: notebook, subfolderID: subfolderID))
    }

    func abbreviatedPath(_ fullPath: String) -> String {
        let home = NSHomeDirectory()
        if fullPath.hasPrefix(home) {
            return "~" + fullPath.dropFirst(home.count)
        }
        return fullPath
    }

    private func showTransientStatus(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if statusBanner == text { statusBanner = nil }
        }
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let s = raw.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Folder" : String(s.prefix(48))
    }

    private func extractLocalKeywords(from text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        let first = String(trimmed.prefix(10))
        return [first.count < trimmed.count ? "\(first)…" : first]
    }
}
