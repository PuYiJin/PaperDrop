import Foundation

enum AIServiceError: LocalizedError {
    case missingKey(String)
    case badResponse(String)
    case invalidJSON
    case ollamaNotRunning

    var errorDescription: String? {
        switch self {
        case .missingKey(let name): return "未填写 \(name) API Key"
        case .badResponse(let msg): return msg
        case .invalidJSON: return "模型返回 JSON 解析失败"
        case .ollamaNotRunning: return "本机 Ollama 未启动（127.0.0.1:11434）"
        }
    }
}

struct SingleEntryClassification: Decodable {
    let category: String
    let keywords: [String]
}

struct PolishedNoteResult: Decodable {
    let polished: String
}

struct AutoRouteDecision: Decodable {
    let folderID: String
    let subfolderID: String?
    let category: String
    let keywords: [String]
}

struct NotebookOrganizePlan: Decodable {
    struct Assignment: Decodable {
        let id: String
        let category: String
        let orderIndex: Int
        let keywords: [String]
    }
    let overview: String
    let assignments: [Assignment]
}

enum AIService {
    /// Polish and organize a quick-capture draft cleanly without altering its core meaning or terms.
    static func polishQuickNote(
        text: String,
        provider: AIProvider,
        config: ProviderConfig
    ) async throws -> String {
        let prompt = """
        你是一个克制、精准的中文与科研笔记润色助手。请将用户下面这段随手速记进行轻量润色与条理整理：
        规则：
        1. 保留用户的全部原意、关键数据、专业术语与核心观点，绝不凭空编造信息。
        2. 修正口语赘词、断句与错别字；若包含多个要点，整理成清晰简洁的分点（用 `1. ` `2. ` 或短句）。
        3. 保持简洁自然，不要加“润色如下：”等客套前缀。

        速记草稿：
        \"\"\"
        \(text)
        \"\"\"

        严格只返回 JSON：
        {"polished": "润色整理后的文本"}
        """

        let raw = try await requestJSON(prompt: prompt, imageBase64JPEG: nil, provider: provider, config: config)
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(PolishedNoteResult.self, from: data) else {
            throw AIServiceError.invalidJSON
        }
        return parsed.polished.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Center-orb AI auto-routing: inspects ALL folders (name + description + subfolders)
    /// and selects the best matching folder/subfolder + category + keywords without ever altering original text.
    static func routeAndClassifyDrop(
        rawText: String,
        ocrText: String?,
        imageBase64JPEG: String?,
        folders: [Notebook],
        existingCategoriesByFolder: [UUID: [String]],
        provider: AIProvider,
        config: ProviderConfig
    ) async throws -> AutoRouteDecision {
        let catalog = folders.map { nb -> String in
            let cats = (existingCategoriesByFolder[nb.id] ?? []).prefix(8).joined(separator: "、")
            let subLines: String
            if nb.subfolders.isEmpty {
                subLines = "  子文件夹：无"
            } else {
                subLines = "  子文件夹：\n" + nb.subfolders.map { sub in
                    "    - subfolderID: \"\(sub.id.uuidString)\" | 名称：「\(sub.name)」 | 说明：\(sub.description.isEmpty ? "无" : sub.description)"
                }.joined(separator: "\n")
            }
            return """
            - folderID: "\(nb.id.uuidString)" | 名称：「\(nb.name)」 | 说明：\(nb.description.isEmpty ? "无" : nb.description) | 已有大类：\(cats.isEmpty ? "无" : cats)
            \(subLines)
            """
        }.joined(separator: "\n")

        var contentSection = ""
        let trimmedRaw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOCR = (ocrText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRaw.isEmpty {
            contentSection += "原始文字：\n\"\"\"\n\(trimmedRaw)\n\"\"\"\n"
        }
        if !trimmedOCR.isEmpty {
            contentSection += "图片识别文字（OCR）：\n\"\"\"\n\(trimmedOCR)\n\"\"\"\n"
        }
        if contentSection.isEmpty {
            contentSection = "（用户拖入了一张图片，请结合图片内容判断）\n"
        }

        let prompt = """
        你是一个严谨的科研与知识归档助手。用户把一段原文或图片直接拖到了悬浮笔上，请你根据下面每个文件夹及其子文件夹的名称与说明，选择最匹配的一个归属位置。

        规则：
        1. folderID 必须严格等于下面列表中的某一个 UUID。
        2. 如果该文件夹下有明显匹配的子文件夹，填入对应的 subfolderID（严格 UUID）；否则填 null。
        3. category 分配该文件夹内最贴切的 2-8 字中文「大类」（与已有大类主题一致则优先复用）。
        4. keywords 提炼 2-4 个核心中文/专业「关键词」（每个 2-8 字）。
        5. 绝不改写、删减或替代原文。

        可选文件夹列表：
        \(catalog)

        待归档内容：
        \(contentSection)

        严格只返回 JSON：
        {"folderID": "原样UUID", "subfolderID": null, "category": "大类名称", "keywords": ["关键词1", "关键词2"]}
        """

        let raw = try await requestJSONWithOptionalImage(
            prompt: prompt,
            imageBase64JPEG: imageBase64JPEG,
            provider: provider,
            config: config
        )
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(AutoRouteDecision.self, from: data) else {
            throw AIServiceError.invalidJSON
        }
        return parsed
    }

    static func classifySingleEntry(
        rawText: String,
        ocrText: String? = nil,
        imageBase64JPEG: String? = nil,
        notebook: Notebook,
        subfolder: Subfolder? = nil,
        existingCategories: [String],
        provider: AIProvider,
        config: ProviderConfig
    ) async throws -> SingleEntryClassification {
        let existingDesc = existingCategories.isEmpty
            ? "（当前还没有大类，请起一个 2-8 字精准中文大类名）"
            : existingCategories.map { "- \($0)" }.joined(separator: "\n")

        let targetDesc: String
        if let sub = subfolder {
            targetDesc = "文件夹：「\(notebook.name) / \(sub.name)」，说明：\(sub.description.isEmpty ? notebook.description : sub.description)"
        } else {
            targetDesc = "文件夹：「\(notebook.name)」，说明：\(notebook.description.isEmpty ? "无" : notebook.description)"
        }

        var contentParts: [String] = []
        let trimmedRaw = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOCR = (ocrText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRaw.isEmpty {
            contentParts.append("原始文字：\n\"\"\"\n\(trimmedRaw)\n\"\"\"")
        }
        if !trimmedOCR.isEmpty {
            contentParts.append("图片识别文字（OCR）：\n\"\"\"\n\(trimmedOCR)\n\"\"\"")
        }
        if contentParts.isEmpty {
            contentParts.append("（这是一张图片素材，请根据图片视觉内容归类并提取关键词）")
        }

        let prompt = """
        你是一个严谨的知识归类助手。\(targetDesc)。
        用户刚拖入一段原始素材。绝不要改写或总结掉原文，只做两件事：
        1. 分配最贴切的「大类」名称（与已有大类主题一致则复用；否则新建 2-8 字中文大类）。
        2. 提取 2-4 个核心「关键词」（每个 2-8 字）。

        当前已有大类：
        \(existingDesc)

        \(contentParts.joined(separator: "\n\n"))

        严格只返回 JSON：
        {"category": "大类名称", "keywords": ["关键词1", "关键词2"]}
        """

        let raw = try await requestJSONWithOptionalImage(
            prompt: prompt,
            imageBase64JPEG: imageBase64JPEG,
            provider: provider,
            config: config
        )
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(SingleEntryClassification.self, from: data) else {
            throw AIServiceError.invalidJSON
        }
        return parsed
    }

    static func organizeNotebook(
        notebook: Notebook,
        subfolder: Subfolder? = nil,
        entries: [ClipEntry],
        provider: AIProvider,
        config: ProviderConfig
    ) async throws -> NotebookOrganizePlan {
        let payloadLines = entries.map { entry -> String in
            let combined = entry.effectiveTextForAI.replacingOccurrences(of: "\n", with: " ")
            let body = combined.isEmpty ? "[图片素材]" : String(combined.prefix(500))
            return "- id: \"\(entry.id.uuidString)\"\n  原文: \"\(body)\""
        }.joined(separator: "\n")

        let title = subfolder.map { "\(notebook.name) / \($0.name)" } ?? notebook.name
        let desc = subfolder.flatMap { $0.description.isEmpty ? nil : $0.description } ?? notebook.description

        let prompt = """
        你是严谨的科研笔记架构师。请把文件夹「\(title)」（说明：\(desc.isEmpty ? "无" : desc)）里的原始摘录按语义聚类成大类，每个大类内按逻辑排好 1、2、3、4、5，并为每条提炼 2-4 个关键词。

        规则：
        - 必须覆盖输入的每一条 id，不可遗漏、合并或删除。
        - 大类控制在 2-6 个，名称简短清晰。
        - orderIndex 在每个大类内部从 1 开始连续递增（1, 2, 3...）。
        - overview 用不超过 40 字概括知识脉络。

        全部原始摘录：
        \(payloadLines)

        严格只返回 JSON：
        {
          "overview": "一句话脉络概览",
          "assignments": [
            {"id": "原样 UUID", "category": "大类名称", "orderIndex": 1, "keywords": ["关键词1", "关键词2"]}
          ]
        }
        """

        let raw = try await requestJSON(prompt: prompt, imageBase64JPEG: nil, provider: provider, config: config)
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(NotebookOrganizePlan.self, from: data) else {
            throw AIServiceError.invalidJSON
        }
        return parsed
    }

    // MARK: - Unified Multi-Provider Transport (Text + Multimodal Fallback)

    private static func requestJSONWithOptionalImage(
        prompt: String,
        imageBase64JPEG: String?,
        provider: AIProvider,
        config: ProviderConfig
    ) async throws -> String {
        let useImage = provider.supportsMultimodalImage ? imageBase64JPEG : nil
        do {
            return try await requestJSON(prompt: prompt, imageBase64JPEG: useImage, provider: provider, config: config)
        } catch {
            // If a cloud model is text-only and rejected the multimodal image payload, retry seamlessly with text/OCR only.
            if useImage != nil {
                return try await requestJSON(prompt: prompt, imageBase64JPEG: nil, provider: provider, config: config)
            }
            throw error
        }
    }

    private static func requestJSON(
        prompt: String,
        imageBase64JPEG: String?,
        provider: AIProvider,
        config: ProviderConfig
    ) async throws -> String {
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimSlash(config.baseURL.isEmpty ? provider.defaultBaseURL : config.baseURL)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? provider.defaultModel
            : config.model.trimmingCharacters(in: .whitespacesAndNewlines)

        if provider.requiresAPIKey && key.isEmpty {
            throw AIServiceError.missingKey(provider.displayName)
        }

        switch provider {
        case .ollama:
            return try await callOllama(prompt: prompt, baseURL: base, model: model)
        case .gemini:
            return try await callGemini(prompt: prompt, imageBase64JPEG: imageBase64JPEG, baseURL: base, model: model, apiKey: key)
        case .claude:
            return try await callClaude(prompt: prompt, imageBase64JPEG: imageBase64JPEG, baseURL: base, model: model, apiKey: key)
        case .gpt, .doubao, .qwen, .muse:
            return try await callOpenAICompatible(prompt: prompt, imageBase64JPEG: imageBase64JPEG, baseURL: base, model: model, apiKey: key)
        }
    }

    // 1. Local Ollama (native /api/chat with format: "json" & think: false for fast Qwen3 response)
    private static func callOllama(prompt: String, baseURL: String, model: String) async throws -> String {
        guard let url = URL(string: "\(baseURL)/api/chat") else {
            throw AIServiceError.badResponse("无效的 Ollama 地址")
        }
        let body: [String: Any] = [
            "model": model,
            "stream": false,
            "format": "json",
            "think": false,
            "options": ["temperature": 0.2],
            "messages": [
                ["role": "system", "content": "你只输出严格合法的 JSON，不输出任何多余文字。"],
                ["role": "user", "content": prompt]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AIServiceError.ollamaNotRunning
        }

        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.badResponse("Ollama 无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw AIServiceError.badResponse("Ollama HTTP \(http.statusCode): \(String(errText.prefix(120)))")
        }

        struct OllamaResp: Decodable {
            struct Msg: Decodable { let content: String? }
            let message: Msg?
        }
        guard let decoded = try? JSONDecoder().decode(OllamaResp.self, from: data),
              let content = decoded.message?.content else {
            throw AIServiceError.invalidJSON
        }
        return extractJSONObject(content)
    }

    // 2. Google Gemini REST API (supports native multimodal inlineData)
    private static func callGemini(prompt: String, imageBase64JPEG: String?, baseURL: String, model: String, apiKey: String) async throws -> String {
        guard let url = URL(string: "\(baseURL)/models/\(model):generateContent?key=\(apiKey)") else {
            throw AIServiceError.badResponse("无效的 Gemini 地址")
        }
        var parts: [[String: Any]] = [["text": prompt]]
        if let b64 = imageBase64JPEG, !b64.isEmpty {
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": b64]])
        }
        let body: [String: Any] = [
            "contents": [["parts": parts]],
            "generationConfig": [
                "temperature": 0.2,
                "responseMimeType": "application/json"
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTP(response, data: data)

        struct GeminiEnvelope: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable { let text: String? }
                    let parts: [Part]
                }
                let content: Content
            }
            let candidates: [Candidate]?
        }
        guard let env = try? JSONDecoder().decode(GeminiEnvelope.self, from: data),
              let text = env.candidates?.first?.content.parts.first?.text else {
            throw AIServiceError.invalidJSON
        }
        return extractJSONObject(text)
    }

    // 3. Anthropic Claude Messages API (supports native base64 image blocks)
    private static func callClaude(prompt: String, imageBase64JPEG: String?, baseURL: String, model: String, apiKey: String) async throws -> String {
        let endpoint = baseURL.hasSuffix("/messages") ? baseURL : "\(baseURL)/messages"
        guard let url = URL(string: endpoint) else {
            throw AIServiceError.badResponse("无效的 Claude 地址")
        }
        let userContent: Any
        if let b64 = imageBase64JPEG, !b64.isEmpty {
            userContent = [
                [
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": b64
                    ]
                ],
                [
                    "type": "text",
                    "text": prompt
                ]
            ]
        } else {
            userContent = prompt
        }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 2048,
            "temperature": 0.2,
            "system": "只输出严格合法的 JSON，不要包裹代码块或多余解释。",
            "messages": [["role": "user", "content": userContent]]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTP(response, data: data)

        struct ClaudeResp: Decodable {
            struct Block: Decodable { let text: String? }
            let content: [Block]?
        }
        guard let env = try? JSONDecoder().decode(ClaudeResp.self, from: data),
              let text = env.content?.compactMap(\.text).joined() else {
            throw AIServiceError.invalidJSON
        }
        return extractJSONObject(text)
    }

    // 4. OpenAI-Compatible API (GPT / 豆包 Ark / 千问 DashScope / Muse — supports image_url base64)
    private static func callOpenAICompatible(prompt: String, imageBase64JPEG: String?, baseURL: String, model: String, apiKey: String) async throws -> String {
        let endpoint = baseURL.hasSuffix("/chat/completions") ? baseURL : "\(baseURL)/chat/completions"
        guard let url = URL(string: endpoint) else {
            throw AIServiceError.badResponse("无效的 API 地址")
        }
        let userContent: Any
        if let b64 = imageBase64JPEG, !b64.isEmpty {
            userContent = [
                ["type": "text", "text": prompt],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
            ]
        } else {
            userContent = prompt
        }
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": "你只输出严格合法的 JSON，不输出 markdown 代码块或多余文字。"],
                ["role": "user", "content": userContent]
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTP(response, data: data)

        struct OAIResp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable { let content: String? }
                let message: Msg
            }
            let choices: [Choice]?
        }
        guard let env = try? JSONDecoder().decode(OAIResp.self, from: data),
              let text = env.choices?.first?.message.content else {
            throw AIServiceError.invalidJSON
        }
        return extractJSONObject(text)
    }

    private static func validateHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.badResponse("无网络响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw AIServiceError.badResponse("HTTP \(http.statusCode): \(String(errText.prefix(120)))")
        }
    }

    private static func trimSlash(_ s: String) -> String {
        var r = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while r.hasSuffix("/") { r.removeLast() }
        return r
    }

    private static func extractJSONObject(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let thinkStart = s.range(of: "<think>"), let thinkEnd = s.range(of: "</think>") {
            s.removeSubrange(thinkStart.lowerBound..<thinkEnd.upperBound)
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") { s = String(s[s.index(after: nl)...]) }
            if s.hasSuffix("```") { s = String(s.dropLast(3)) }
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let first = s.firstIndex(of: "{"), let last = s.lastIndex(of: "}") {
            return String(s[first...last])
        }
        return s
    }
}
