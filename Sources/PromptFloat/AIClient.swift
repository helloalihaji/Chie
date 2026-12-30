import Foundation

struct AIClient: Sendable {
    static let defaultLocalBaseURL = "http://localhost:11434/v1"

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func respond(
        provider: AIProvider,
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment],
        localBaseURL: String = AIClient.defaultLocalBaseURL
    ) async throws -> String {
        switch provider {
        case .openAI:
            return try await openAIResponse(
                apiKey: apiKey, model: model, instructions: instructions, text: text, images: images
            )
        case .anthropic:
            return try await anthropicResponse(
                apiKey: apiKey, model: model, instructions: instructions, text: text, images: images
            )
        case .groq:
            return try await groqResponse(
                apiKey: apiKey, model: model, instructions: instructions, text: text, images: images
            )
        case .gemini:
            return try await geminiResponse(
                apiKey: apiKey, model: model, instructions: instructions, text: text, images: images
            )
        case .local:
            return try await localResponse(
                baseURL: localBaseURL, apiKey: apiKey, model: model, instructions: instructions, text: text, images: images
            )
        }
    }

    func streamRespond(
        provider: AIProvider,
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment] = [],
        localBaseURL: String = AIClient.defaultLocalBaseURL,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let spec = try buildStreamingRequest(
            provider: provider,
            apiKey: apiKey,
            model: model,
            instructions: instructions,
            text: text,
            images: images,
            localBaseURL: localBaseURL
        )

        let (bytes, response) = try await session.bytes(for: spec)
        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.invalidResponse(provider: provider)
        }
        guard (200..<300).contains(http.statusCode) else {
            var errData = Data()
            for try await b in bytes { errData.append(b) }
            let apiError = try? JSONDecoder().decode(APIErrorEnvelope.self, from: errData)
            throw AIClientError.api(
                provider: provider,
                status: http.statusCode,
                message: apiError?.error.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            )
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let expectsSSE = contentType.contains("text/event-stream") || contentType.isEmpty

        var rawFallback = Data()
        var accumulated = ""
        var sawSSEEvent = false
        var lineBuffer = Data()

        func flushLine(_ data: Data) {
            guard let line = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n")) else { return }
            guard line.hasPrefix("data:") else { return }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard !payload.isEmpty, payload != "[DONE]" else { return }
            sawSSEEvent = true
            if let delta = Self.extractStreamDelta(provider: provider, jsonLine: payload), !delta.isEmpty {
                accumulated += delta
                let cleaned = AIOutputSanitizer.clean(accumulated)
                if !cleaned.isEmpty {
                    onPartial(cleaned)
                }
            }
        }

        for try await byte in bytes {
            try Task.checkCancellation()
            if !sawSSEEvent && rawFallback.count < 524_288 {
                rawFallback.append(byte)
            }
            if byte == 0x0A { // '\n'
                flushLine(lineBuffer)
                lineBuffer.removeAll(keepingCapacity: true)
            } else {
                lineBuffer.append(byte)
            }
        }
        if !lineBuffer.isEmpty {
            flushLine(lineBuffer)
        }

        if sawSSEEvent {
            let final = try finalOutput(accumulated, provider: provider)
            onPartial(final)
            return final
        }

        // Fallback if server/mock returned a non-SSE JSON payload
        if !expectsSSE || !rawFallback.isEmpty {
            let parsed = try decodeNonStreamingBody(provider: provider, data: rawFallback)
            onPartial(parsed)
            return parsed
        }
        throw AIClientError.missingOutput(provider: provider)
    }

    func discoverLocalModels(
        baseURL: String = AIClient.defaultLocalBaseURL,
        apiKey: String = ""
    ) async throws -> [String] {
        let normalized = Self.normalizedLocalBaseURL(baseURL)
        if let modelsURL = URL(string: "\(normalized)/models") {
            var req = URLRequest(url: modelsURL)
            req.timeoutInterval = 8
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let parsed = try? JSONDecoder().decode(LocalModelsListResponse.self, from: data),
               !parsed.data.isEmpty {
                return parsed.data.map(\.id)
            }
        }

        // Ollama native fallback: /api/tags
        let root = normalized.hasSuffix("/v1") ? String(normalized.dropLast(3)) : normalized
        guard let tagsURL = URL(string: "\(root)/api/tags") else {
            throw AIClientError.invalidResponse(provider: .local)
        }
        var req = URLRequest(url: tagsURL)
        req.timeoutInterval = 8
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AIClientError.invalidResponse(provider: .local)
        }
        let parsed = try JSONDecoder().decode(OllamaTagsResponse.self, from: data)
        return parsed.models.map(\.name)
    }

    static func normalizedLocalBaseURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.isEmpty ? defaultLocalBaseURL : trimmed
        return candidate.hasSuffix("/") ? String(candidate.dropLast()) : candidate
    }

    private func openAIResponse(
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment]
    ) async throws -> String {
        var content: [[String: Any]] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            content.append(["type": "input_text", "text": text])
        }
        for image in images {
            content.append([
                "type": "input_image",
                "image_url": dataURL(for: image),
                "detail": "auto"
            ])
        }

        let body: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": [["role": "user", "content": content]],
            "text": ["verbosity": "medium"]
        ]
        let data = try await perform(
            provider: .openAI,
            url: URL(string: "https://api.openai.com/v1/responses")!,
            headers: ["Authorization": "Bearer \(apiKey)"],
            body: body
        )
        let response = try JSONDecoder().decode(OpenAIResponse.self, from: data)
        return try finalOutput(response.outputText, provider: .openAI)
    }

    private func anthropicResponse(
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment]
    ) async throws -> String {
        var content: [[String: Any]] = images.map { image in
            [
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/png",
                    "data": image.data.base64EncodedString()
                ]
            ]
        }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanText.isEmpty {
            content.append(["type": "text", "text": text])
        }

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 8192,
            "system": instructions,
            "messages": [["role": "user", "content": content]]
        ]
        let data = try await perform(
            provider: .anthropic,
            url: URL(string: "https://api.anthropic.com/v1/messages")!,
            headers: [
                "x-api-key": apiKey,
                "anthropic-version": "2023-06-01"
            ],
            body: body
        )
        let response = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        return try finalOutput(response.outputText, provider: .anthropic)
    }

    private func groqResponse(
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment]
    ) async throws -> String {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let userContent: Any
        if images.isEmpty {
            userContent = text
        } else {
            var blocks: [[String: Any]] = []
            if !cleanText.isEmpty {
                blocks.append(["type": "text", "text": text])
            }
            for image in images {
                blocks.append([
                    "type": "image_url",
                    "image_url": ["url": dataURL(for: image)]
                ])
            }
            userContent = blocks
        }

        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": userContent]
            ]
        ]
        let data = try await perform(
            provider: .groq,
            url: URL(string: "https://api.groq.com/openai/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(apiKey)"],
            body: body
        )
        let response = try JSONDecoder().decode(GroqResponse.self, from: data)
        return try finalOutput(response.outputText, provider: .groq)
    }

    private func geminiResponse(
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment]
    ) async throws -> String {
        var parts: [[String: Any]] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(["text": text])
        }
        for image in images {
            parts.append([
                "inlineData": [
                    "mimeType": "image/png",
                    "data": image.data.base64EncodedString()
                ]
            ])
        }

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": instructions]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["maxOutputTokens": 8192]
        ]
        let geminiBase = (UserDefaults.standard.string(forKey: "geminiBaseURL") ?? "https://generativelanguage.googleapis.com").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let data = try await perform(
            provider: .gemini,
            url: URL(string: "\(geminiBase)/v1beta/models/\(model):generateContent")!,
            headers: ["x-goog-api-key": apiKey],
            body: body
        )
        let response = try JSONDecoder().decode(GeminiResponse.self, from: data)
        return try finalOutput(response.outputText, provider: .gemini)
    }

    private func localResponse(
        baseURL: String,
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment]
    ) async throws -> String {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let userContent: Any
        if images.isEmpty {
            userContent = text
        } else {
            var blocks: [[String: Any]] = []
            if !cleanText.isEmpty {
                blocks.append(["type": "text", "text": text])
            }
            for image in images {
                blocks.append([
                    "type": "image_url",
                    "image_url": ["url": dataURL(for: image)]
                ])
            }
            userContent = blocks
        }

        let normalized = Self.normalizedLocalBaseURL(baseURL)
        guard let url = URL(string: "\(normalized)/chat/completions") else {
            throw AIClientError.invalidResponse(provider: .local)
        }
        var headers: [String: String] = [:]
        if !apiKey.isEmpty {
            headers["Authorization"] = "Bearer \(apiKey)"
        }
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": userContent]
            ]
        ]
        let data = try await perform(provider: .local, url: url, headers: headers, body: body)
        let response = try JSONDecoder().decode(GroqResponse.self, from: data)
        return try finalOutput(response.outputText, provider: .local)
    }

    private func buildStreamingRequest(
        provider: AIProvider,
        apiKey: String,
        model: String,
        instructions: String,
        text: String,
        images: [ImageAttachment],
        localBaseURL: String
    ) throws -> URLRequest {
        let url: URL
        var headers: [String: String] = ["Content-Type": "application/json", "Accept": "text/event-stream"]
        var body: [String: Any]

        switch provider {
        case .openAI:
            var content: [[String: Any]] = []
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                content.append(["type": "input_text", "text": text])
            }
            for image in images {
                content.append(["type": "input_image", "image_url": dataURL(for: image), "detail": "auto"])
            }
            url = URL(string: "https://api.openai.com/v1/responses")!
            headers["Authorization"] = "Bearer \(apiKey)"
            body = [
                "model": model,
                "instructions": instructions,
                "input": [["role": "user", "content": content]],
                "text": ["verbosity": "medium"],
                "stream": true
            ]

        case .anthropic:
            var content: [[String: Any]] = images.map { image in
                [
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/png",
                        "data": image.data.base64EncodedString()
                    ]
                ]
            }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                content.append(["type": "text", "text": text])
            }
            url = URL(string: "https://api.anthropic.com/v1/messages")!
            headers["x-api-key"] = apiKey
            headers["anthropic-version"] = "2023-06-01"
            body = [
                "model": model,
                "max_tokens": 4096,
                "system": instructions,
                "messages": [["role": "user", "content": content]],
                "stream": true
            ]

        case .groq, .local:
            let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let userContent: Any
            if images.isEmpty {
                userContent = text
            } else {
                var blocks: [[String: Any]] = []
                if !cleanText.isEmpty { blocks.append(["type": "text", "text": text]) }
                for image in images {
                    blocks.append(["type": "image_url", "image_url": ["url": dataURL(for: image)]])
                }
                userContent = blocks
            }
            if provider == .groq {
                url = URL(string: "https://api.groq.com/openai/v1/chat/completions")!
                headers["Authorization"] = "Bearer \(apiKey)"
            } else {
                let normalized = Self.normalizedLocalBaseURL(localBaseURL)
                guard let localURL = URL(string: "\(normalized)/chat/completions") else {
                    throw AIClientError.invalidResponse(provider: .local)
                }
                url = localURL
                if !apiKey.isEmpty {
                    headers["Authorization"] = "Bearer \(apiKey)"
                }
            }
            body = [
                "model": model,
                "messages": [
                    ["role": "system", "content": instructions],
                    ["role": "user", "content": userContent]
                ],
                "stream": true
            ]

        case .gemini:
            var parts: [[String: Any]] = []
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append(["text": text])
            }
            for image in images {
                parts.append([
                    "inlineData": [
                        "mimeType": "image/png",
                        "data": image.data.base64EncodedString()
                    ]
                ])
            }
            let geminiBase = (UserDefaults.standard.string(forKey: "geminiBaseURL") ?? "https://generativelanguage.googleapis.com").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            url = URL(string: "\(geminiBase)/v1beta/models/\(model):streamGenerateContent?alt=sse")!
            headers["x-goog-api-key"] = apiKey
            body = [
                "systemInstruction": ["parts": [["text": instructions]]],
                "contents": [["role": "user", "parts": parts]],
                "generationConfig": ["maxOutputTokens": 4096]
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func decodeNonStreamingBody(provider: AIProvider, data: Data) throws -> String {
        switch provider {
        case .openAI:
            let resp = try JSONDecoder().decode(OpenAIResponse.self, from: data)
            return try finalOutput(resp.outputText, provider: .openAI)
        case .anthropic:
            let resp = try JSONDecoder().decode(AnthropicResponse.self, from: data)
            return try finalOutput(resp.outputText, provider: .anthropic)
        case .groq, .local:
            let resp = try JSONDecoder().decode(GroqResponse.self, from: data)
            return try finalOutput(resp.outputText, provider: provider)
        case .gemini:
            let resp = try JSONDecoder().decode(GeminiResponse.self, from: data)
            return try finalOutput(resp.outputText, provider: .gemini)
        }
    }

    static func extractStreamDelta(provider: AIProvider, jsonLine: String) -> String? {
        guard let data = jsonLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        switch provider {
        case .openAI:
            let type = obj["type"] as? String
            if type == "response.output_text.delta", let delta = obj["delta"] as? String {
                return delta
            }
            return nil

        case .anthropic:
            if (obj["type"] as? String) == "content_block_delta",
               let delta = obj["delta"] as? [String: Any],
               (delta["type"] as? String) == "text_delta",
               let text = delta["text"] as? String {
                return text
            }
            return nil

        case .groq, .local:
            if let choices = obj["choices"] as? [[String: Any]],
               let delta = choices.first?["delta"] as? [String: Any],
               let content = delta["content"] as? String {
                return content
            }
            return nil

        case .gemini:
            if let candidates = obj["candidates"] as? [[String: Any]],
               let content = candidates.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                let pieces = parts.compactMap { part -> String? in
                    if (part["thought"] as? Bool) == true { return nil }
                    return part["text"] as? String
                }
                return pieces.isEmpty ? nil : pieces.joined()
            }
            return nil
        }
    }

    private func perform(
        provider: AIProvider,
        url: URL,
        headers: [String: String],
        body: [String: Any]
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.invalidResponse(provider: provider)
        }
        guard (200..<300).contains(http.statusCode) else {
            let apiError = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
            throw AIClientError.api(
                provider: provider,
                status: http.statusCode,
                message: apiError?.error.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            )
        }
        return data
    }

    private func finalOutput(_ value: String?, provider: AIProvider) throws -> String {
        guard let value else { throw AIClientError.missingOutput(provider: provider) }
        let cleaned = AIOutputSanitizer.clean(value)
        guard !cleaned.isEmpty else { throw AIClientError.missingOutput(provider: provider) }
        return cleaned
    }

    private func dataURL(for image: ImageAttachment) -> String {
        "data:image/png;base64,\(image.data.base64EncodedString())"
    }
}

enum AIOutputSanitizer {
    static func clean(_ raw: String) -> String {
        var result = raw
        for tag in ["think", "analysis", "reasoning"] {
            result = replace(pattern: "(?is)<\\s*\(tag)\\s*>.*?<\\s*/\\s*\(tag)\\s*>", in: result)
            result = replace(pattern: "(?is)<\\s*\(tag)\\s*>.*$", in: result)
        }
        result = replace(
            pattern: "(?i)^\\s*(?:final answer|answer|translation)\\s*:\\s*",
            in: result
        )
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(pattern: String, in value: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return expression.stringByReplacingMatches(in: value, range: range, withTemplate: "")
    }
}

struct OpenAIResponse: Decodable {
    struct OutputItem: Decodable {
        struct ContentItem: Decodable {
            let type: String?
            let text: String?
        }
        let type: String?
        let content: [ContentItem]?
    }
    let output: [OutputItem]?

    var outputText: String? {
        guard let output else { return nil }
        var pieces: [String] = []
        for item in output where item.type == nil || item.type == "message" {
            for content in item.content ?? [] where content.type == nil || content.type == "output_text" {
                if let text = content.text { pieces.append(text) }
            }
        }
        return pieces.joined(separator: "\n")
    }
}

struct AnthropicResponse: Decodable {
    struct ContentItem: Decodable {
        let type: String?
        let text: String?
    }
    let content: [ContentItem]
    var outputText: String? {
        content.filter { $0.type == nil || $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
    }
}

struct GroqResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
    }
    let choices: [Choice]
    var outputText: String? { choices.first?.message.content }
}

struct GeminiResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
                let thought: Bool?
            }
            let parts: [Part]
        }
        let content: Content?
    }
    let candidates: [Candidate]?

    var outputText: String? {
        candidates?.first?.content?.parts
            .filter { $0.thought != true }
            .compactMap(\.text)
            .joined(separator: "\n")
    }
}

private struct APIErrorEnvelope: Decodable {
    struct Body: Decodable { let message: String }
    let error: Body
}

private struct LocalModelsListResponse: Decodable {
    struct Item: Decodable { let id: String }
    let data: [Item]
}

private struct OllamaTagsResponse: Decodable {
    struct Item: Decodable { let name: String }
    let models: [Item]
}

enum AIClientError: LocalizedError {
    case invalidResponse(provider: AIProvider)
    case missingOutput(provider: AIProvider)
    case api(provider: AIProvider, status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse(let provider):
            return "\(provider.title) returned an invalid response."
        case .missingOutput(let provider):
            return "\(provider.title) returned no text."
        case .api(let provider, let status, let message):
            return "\(provider.title) error \(status): \(message)"
        }
    }
}
