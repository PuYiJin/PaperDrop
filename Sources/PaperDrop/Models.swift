import Foundation
import AppKit

/// Supported local & cloud AI providers (1-click switchable with independent saved credentials).
enum AIProvider: String, Codable, CaseIterable, Identifiable {
    case ollama
    case gemini
    case gpt
    case claude
    case doubao
    case qwen
    case muse

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ollama: return "本地 Ollama"
        case .gemini: return "Gemini"
        case .gpt:    return "GPT"
        case .claude: return "Claude"
        case .doubao: return "豆包"
        case .qwen:   return "千问"
        case .muse:   return "Muse"
        }
    }

    var sfSymbol: String {
        switch self {
        case .ollama: return "desktopcomputer"
        case .gemini: return "sparkles"
        case .gpt:    return "bolt.circle"
        case .claude: return "sun.max"
        case .doubao: return "bubble.left.and.bubble.right"
        case .qwen:   return "cloud"
        case .muse:   return "wand.and.stars"
        }
    }

    var requiresAPIKey: Bool {
        self != .ollama
    }

    var supportsMultimodalImage: Bool {
        self != .ollama
    }

    var defaultBaseURL: String {
        switch self {
        case .ollama: return "http://127.0.0.1:11434"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .gpt:    return "https://api.openai.com/v1"
        case .claude: return "https://api.anthropic.com/v1"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .qwen:   return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .muse:   return "https://api.meta.ai/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .ollama: return "qwen3:8b"
        case .gemini: return "gemini-2.5-flash"
        case .gpt:    return "gpt-4.1-mini"
        case .claude: return "claude-sonnet-4-5"
        case .doubao: return "doubao-1-5-pro-32k-250115"
        case .qwen:   return "qwen-plus"
        case .muse:   return "muse-spark"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .ollama: return ["qwen3:8b", "qwen3:4b", "qwen3:1.7b", "gemma3:4b"]
        case .gemini: return ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-3-flash-preview"]
        case .gpt:    return ["gpt-4.1-mini", "gpt-4.1", "gpt-4o-mini"]
        case .claude: return ["claude-sonnet-4-5", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"]
        case .doubao: return ["doubao-1-5-pro-32k-250115", "doubao-seed-1-6-flash"]
        case .qwen:   return ["qwen-plus", "qwen-turbo", "qwen-max", "qwen3-32b"]
        case .muse:   return ["muse-spark", "muse-wonder", "muse-ember"]
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .ollama: return "本地无需 API Key"
        case .gemini: return "AIza..."
        case .gpt:    return "sk-..."
        case .claude: return "sk-ant-..."
        case .doubao: return "火山方舟 API Key"
        case .qwen:   return "sk-... (DashScope)"
        case .muse:   return "Muse API Key"
        }
    }
}

struct ProviderConfig: Codable, Equatable {
    var apiKey: String
    var baseURL: String
    var model: String

    static func `default`(for provider: AIProvider) -> ProviderConfig {
        let envKey: String
        switch provider {
        case .gemini: envKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? ""
        case .gpt:    envKey = ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? ""
        case .claude: envKey = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] ?? ""
        case .qwen:   envKey = ProcessInfo.processInfo.environment["DASHSCOPE_API_KEY"] ?? ""
        case .doubao: envKey = ProcessInfo.processInfo.environment["ARK_API_KEY"] ?? ""
        default:      envKey = ""
        }
        return ProviderConfig(
            apiKey: envKey,
            baseURL: provider.defaultBaseURL,
            model: provider.defaultModel
        )
    }
}

/// 2nd-level Subfolder inside a formal Folder (expands outward as 2nd-level liquid-gooey droplet orbs).
struct Subfolder: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var description: String
    var colorHex: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        colorHex: String = "#1D1D1F",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.colorHex = colorHex
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#1D1D1F"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Formal Folder (Notebook) — up to 5 can be pinned to the outer ring alongside the permanent `+` orb.
struct Notebook: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var description: String
    var sfSymbol: String
    var colorHex: String
    var isPinnedToRing: Bool
    var customDirectoryPath: String?
    var subfolders: [Subfolder]
    var createdAt: Date
    var updatedAt: Date
    var overview: String

    init(
        id: UUID = UUID(),
        name: String,
        description: String = "",
        sfSymbol: String = "doc.text",
        colorHex: String = "#1D1D1F",
        isPinnedToRing: Bool = true,
        customDirectoryPath: String? = nil,
        subfolders: [Subfolder] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        overview: String = ""
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.sfSymbol = sfSymbol
        self.colorHex = colorHex
        self.isPinnedToRing = isPinnedToRing
        self.customDirectoryPath = customDirectoryPath
        self.subfolders = subfolders
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.overview = overview
    }

    // Backward-compatible decoder for existing saved notebooks
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        sfSymbol = try c.decodeIfPresent(String.self, forKey: .sfSymbol) ?? "doc.text"
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#1D1D1F"
        isPinnedToRing = try c.decodeIfPresent(Bool.self, forKey: .isPinnedToRing) ?? true
        customDirectoryPath = try c.decodeIfPresent(String.self, forKey: .customDirectoryPath)
        subfolders = try c.decodeIfPresent([Subfolder].self, forKey: .subfolders) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        overview = try c.decodeIfPresent(String.self, forKey: .overview) ?? ""
    }

    static let maxPinnedCount: Int = 5

    static let availableSymbols: [String] = [
        "doc.text", "lightbulb", "cube.transparent", "chart.bar",
        "questionmark.circle", "bookmark", "sparkles", "graduationcap",
        "waveform", "cpu", "folder", "tray.full"
    ]

    static let availableColors: [String] = [
        "#1D1D1F", // 石墨黑
        "#007AFF", // 苹果蓝
        "#5856D6", // 靛青紫
        "#34C759", // 森林绿
        "#FF9500", // 琥珀橙
        "#FF3B30", // 珊瑚红
        "#32ADE6", // 天空青
        "#AF52DE"  // 薰衣草
    ]
}

struct ClipEntry: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var notebookID: UUID
    var subfolderID: UUID?
    var rawText: String
    var imageRelativePath: String? // e.g. "assets/<uuid>.png" relative to folder or subfolder directory
    var ocrText: String?
    var category: String
    var orderIndex: Int
    var keywords: [String]
    var sourceHint: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        notebookID: UUID,
        subfolderID: UUID? = nil,
        rawText: String,
        imageRelativePath: String? = nil,
        ocrText: String? = nil,
        category: String = "未归类",
        orderIndex: Int = 1,
        keywords: [String] = [],
        sourceHint: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.notebookID = notebookID
        self.subfolderID = subfolderID
        self.rawText = rawText
        self.imageRelativePath = imageRelativePath
        self.ocrText = ocrText
        self.category = category
        self.orderIndex = orderIndex
        self.keywords = keywords
        self.sourceHint = sourceHint
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        notebookID = try c.decode(UUID.self, forKey: .notebookID)
        subfolderID = try c.decodeIfPresent(UUID.self, forKey: .subfolderID)
        rawText = try c.decodeIfPresent(String.self, forKey: .rawText) ?? ""
        imageRelativePath = try c.decodeIfPresent(String.self, forKey: .imageRelativePath)
        ocrText = try c.decodeIfPresent(String.self, forKey: .ocrText)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "未归类"
        orderIndex = try c.decodeIfPresent(Int.self, forKey: .orderIndex) ?? 1
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        sourceHint = try c.decodeIfPresent(String.self, forKey: .sourceHint) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    var hasImage: Bool {
        guard let p = imageRelativePath else { return false }
        return !p.isEmpty
    }

    /// Best text representation for AI indexing/classification (NEVER overwrites `rawText`).
    var effectiveTextForAI: String {
        let raw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let ocr = (ocrText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty && !ocr.isEmpty {
            return "\(raw)\n[图片文字]\n\(ocr)"
        }
        return !raw.isEmpty ? raw : ocr
    }
}

struct CategoryGroup: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var entries: [ClipEntry]
}

struct IncomingDropPayload: Equatable {
    var text: String = ""
    var imageData: Data? = nil
    var imageExtension: String = "png"

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && imageData == nil
    }
}

struct AppSettings: Codable, Equatable {
    var activeProvider: AIProvider
    var providers: [String: ProviderConfig]
    var vaultPath: String
    var hasConfirmedRootDirectory: Bool
    var autoOrganizeOnDrop: Bool
    var orbCenterX: Double?
    var orbCenterY: Double?

    init(
        activeProvider: AIProvider,
        providers: [String: ProviderConfig],
        vaultPath: String,
        hasConfirmedRootDirectory: Bool = false,
        autoOrganizeOnDrop: Bool = true,
        orbCenterX: Double? = nil,
        orbCenterY: Double? = nil
    ) {
        self.activeProvider = activeProvider
        self.providers = providers
        self.vaultPath = vaultPath
        self.hasConfirmedRootDirectory = hasConfirmedRootDirectory
        self.autoOrganizeOnDrop = autoOrganizeOnDrop
        self.orbCenterX = orbCenterX
        self.orbCenterY = orbCenterY
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activeProvider = try c.decodeIfPresent(AIProvider.self, forKey: .activeProvider) ?? .ollama
        providers = try c.decodeIfPresent([String: ProviderConfig].self, forKey: .providers) ?? [:]
        vaultPath = try c.decodeIfPresent(String.self, forKey: .vaultPath) ?? Self.defaultVaultPath
        hasConfirmedRootDirectory = try c.decodeIfPresent(Bool.self, forKey: .hasConfirmedRootDirectory) ?? false
        autoOrganizeOnDrop = try c.decodeIfPresent(Bool.self, forKey: .autoOrganizeOnDrop) ?? true
        orbCenterX = try c.decodeIfPresent(Double.self, forKey: .orbCenterX)
        orbCenterY = try c.decodeIfPresent(Double.self, forKey: .orbCenterY)
    }

    func config(for provider: AIProvider) -> ProviderConfig {
        providers[provider.rawValue] ?? .default(for: provider)
    }

    mutating func setConfig(_ config: ProviderConfig, for provider: AIProvider) {
        providers[provider.rawValue] = config
    }

    var activeConfig: ProviderConfig {
        config(for: activeProvider)
    }

    static let defaultVaultPath: String = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return docs.appendingPathComponent("PaperDrop").path
    }()

    static let `default`: AppSettings = {
        var map: [String: ProviderConfig] = [:]
        for p in AIProvider.allCases {
            map[p.rawValue] = .default(for: p)
        }
        return AppSettings(
            activeProvider: .ollama,
            providers: map,
            vaultPath: defaultVaultPath,
            hasConfirmedRootDirectory: false,
            autoOrganizeOnDrop: true,
            orbCenterX: nil,
            orbCenterY: nil
        )
    }()
}
