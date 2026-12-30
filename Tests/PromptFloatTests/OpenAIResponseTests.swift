import AppKit
import SwiftUI
import XCTest
@testable import PromptFloat

final class ProviderClientTests: XCTestCase {
    func testExtractsTextFromMessageOutput() throws {
        let json = #"""
        {
          "output": [
            {"type":"reasoning","content":[]},
            {"type":"message","content":[
              {"type":"output_text","text":"First line"},
              {"type":"output_text","text":"Second line"}
            ]}
          ]
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder().decode(OpenAIResponse.self, from: json)
        XCTAssertEqual(response.outputText, "First line\nSecond line")
    }

    func testClientBuildsResponsesRequest() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
            XCTAssertEqual(request.timeoutInterval, 300)

            let bodyData = try requestBodyData(request)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, "gpt-5.6-terra")
            XCTAssertEqual(body["instructions"] as? String, "Polish it")

            let inputs = try XCTUnwrap(body["input"] as? [[String: Any]])
            let content = try XCTUnwrap(inputs.first?["content"] as? [[String: Any]])
            XCTAssertEqual(content.first?["type"] as? String, "input_text")
            XCTAssertEqual(content.first?["text"] as? String, "hello")
            XCTAssertEqual(content.last?["type"] as? String, "input_image")
            XCTAssertTrue((content.last?["image_url"] as? String)?.hasPrefix("data:image/png;base64,") == true)

            let response = #"""
            {"output":[{"type":"message","content":[{"type":"output_text","text":"Hello!"}]}]}
            """#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }

        let result = try await AIClient(session: session).respond(
            provider: .openAI,
            apiKey: "test-key",
            model: "gpt-5.6-terra",
            instructions: "Polish it",
            text: "hello",
            images: [ImageAttachment(data: Data([0, 1, 2]))]
        )
        XCTAssertEqual(result, "Hello!")
    }

    func testClientBuildsAnthropicMessageWithImage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "claude-key")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")

            let body = try XCTUnwrap(
                JSONSerialization.jsonObject(with: requestBodyData(request)) as? [String: Any]
            )
            XCTAssertEqual(body["model"] as? String, "claude-sonnet-5")
            XCTAssertEqual(body["system"] as? String, "Summarize it")
            XCTAssertEqual(body["max_tokens"] as? Int, 8192)
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let content = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
            XCTAssertEqual(content.first?["type"] as? String, "image")
            let source = try XCTUnwrap(content.first?["source"] as? [String: Any])
            XCTAssertEqual(source["type"] as? String, "base64")
            XCTAssertEqual(source["media_type"] as? String, "image/png")
            XCTAssertEqual(content.last?["text"] as? String, "hello")

            let response = #"""
            {"content":[{"type":"text","text":"Claude answer"}]}
            """#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }

        let result = try await AIClient(session: session).respond(
            provider: .anthropic,
            apiKey: "claude-key",
            model: "claude-sonnet-5",
            instructions: "Summarize it",
            text: "hello",
            images: [ImageAttachment(data: Data([0, 1, 2]))]
        )
        XCTAssertEqual(result, "Claude answer")
    }

    func testClientBuildsGeminiWetekRequestWithImage() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        MockURLProtocol.handler = { request in
            XCTAssertEqual(
                request.url?.absoluteString,
                "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent"
            )
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "gemini-key")

            let body = try XCTUnwrap(
                JSONSerialization.jsonObject(with: requestBodyData(request)) as? [String: Any]
            )
            let systemInstruction = try XCTUnwrap(body["systemInstruction"] as? [String: Any])
            let systemParts = try XCTUnwrap(systemInstruction["parts"] as? [[String: Any]])
            XCTAssertEqual(systemParts.first?["text"] as? String, "Explain the image")
            let contents = try XCTUnwrap(body["contents"] as? [[String: Any]])
            XCTAssertEqual(contents.first?["role"] as? String, "user")
            let parts = try XCTUnwrap(contents.first?["parts"] as? [[String: Any]])
            XCTAssertEqual(parts.first?["text"] as? String, "hello")
            let inlineData = try XCTUnwrap(parts.last?["inlineData"] as? [String: Any])
            XCTAssertEqual(inlineData["mimeType"] as? String, "image/png")
            XCTAssertFalse((inlineData["data"] as? String)?.isEmpty ?? true)

            let response = #"""
            {"candidates":[{"content":{"parts":[
              {"text":"Private thought","thought":true},
              {"text":"Gemini answer"}
            ]}}]}
            """#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }

        let result = try await AIClient(session: session).respond(
            provider: .gemini,
            apiKey: "gemini-key",
            model: "gemini-2.5-flash",
            instructions: "Explain the image",
            text: "hello",
            images: [ImageAttachment(data: Data([0, 1, 2]))]
        )
        XCTAssertEqual(result, "Gemini answer")
    }

    func testClientSendsLongTextWithoutTruncatingIt() async throws {
        let longText = String(repeating: "Long source paragraph with all details. ", count: 5_000)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        MockURLProtocol.handler = { request in
            let body = try XCTUnwrap(
                JSONSerialization.jsonObject(with: requestBodyData(request)) as? [String: Any]
            )
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.last?["content"] as? String, longText)
            XCTAssertEqual(request.timeoutInterval, 300)

            let response = #"{"choices":[{"message":{"content":"Complete response"}}]}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }

        let result = try await AIClient(session: session).respond(
            provider: .groq,
            apiKey: "groq-key",
            model: "openai/gpt-oss-20b",
            instructions: "Respond completely",
            text: longText,
            images: []
        )

        XCTAssertEqual(result, "Complete response")
    }

    func testClientBuildsGroqVisionChatCompletion() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.groq.com/openai/v1/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer groq-key")

            let body = try XCTUnwrap(
                JSONSerialization.jsonObject(with: requestBodyData(request)) as? [String: Any]
            )
            XCTAssertEqual(body["model"] as? String, "qwen/qwen3.6-27b")
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.first?["role"] as? String, "system")
            XCTAssertEqual(messages.first?["content"] as? String, "Describe it")
            let content = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
            XCTAssertEqual(content.first?["type"] as? String, "text")
            XCTAssertEqual(content.last?["type"] as? String, "image_url")
            let imageURL = try XCTUnwrap(content.last?["image_url"] as? [String: Any])
            XCTAssertTrue((imageURL["url"] as? String)?.hasPrefix("data:image/png;base64,") == true)

            let response = #"""
            {"choices":[{"message":{"content":"<think>Internal reasoning that must not be shown.</think>\n\n**Groq answer**"}}]}
            """#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }

        let result = try await AIClient(session: session).respond(
            provider: .groq,
            apiKey: "groq-key",
            model: "qwen/qwen3.6-27b",
            instructions: "Describe it",
            text: "hello",
            images: [ImageAttachment(data: Data([0, 1, 2]))]
        )
        XCTAssertEqual(result, "**Groq answer**")
    }

    func testSanitizerRemovesReasoningAndAnswerLabels() {
        let raw = """
        <analysis>
        Private chain of thought.
        </analysis>

        Translation: Hello everyone
        """
        XCTAssertEqual(AIOutputSanitizer.clean(raw), "Hello everyone")
        XCTAssertEqual(AIOutputSanitizer.clean("<think>unfinished private text"), "")
        XCTAssertEqual(AIOutputSanitizer.clean("A normal answer: keep this"), "A normal answer: keep this")
    }

    func testTextDirectionUsesFirstStrongScript() {
        XCTAssertEqual(TextFlow.direction(for: "Hello سلام"), .leftToRight)
        XCTAssertEqual(TextFlow.direction(for: "سلام Hello"), .rightToLeft)
        XCTAssertEqual(TextFlow.direction(for: "**سلام دنیا**"), .rightToLeft)
        XCTAssertEqual(TextFlow.direction(for: "123 — Hello"), .leftToRight)
    }

    func testVeryLongResponsesUseOneEfficientRenderingBlock() {
        let longResponse = String(repeating: "A complete line of response text.\n\n", count: 4_000)
        XCTAssertGreaterThan(longResponse.utf8.count, 100_000)
        XCTAssertEqual(RichTextView.renderedBlockCount(for: longResponse), 1)
    }

    func testLargeImagesAreDownsampledBeforeTheyEnterConversationState() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 3_000,
            pixelsHigh: 100,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let sourceData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))

        let attachmentData = await MainActor.run {
            let suiteName = "PromptFloatTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            state.setMode(.ask)
            state.addImage(data: sourceData, filename: "large.png")
            return state.attachments.first?.data
        }

        let resizedData = try XCTUnwrap(attachmentData)
        let resized = try XCTUnwrap(NSBitmapImageRep(data: resizedData))
        XCTAssertLessThanOrEqual(max(resized.pixelsWide, resized.pixelsHigh), 2_048)
    }

    func testClearConversationRemovesTheEntireActiveConversation() async {
        let cleared = await MainActor.run {
            let suiteName = "PromptFloatTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            state.input = "Unsent draft"
            state.attachments = [ImageAttachment(data: Data([1, 2, 3]))]
            state.messages = [ChatMessage(role: .user, text: "Old message")]
            state.output = "Old answer"
            state.errorMessage = "Old error"
            state.isSending = true

            state.clearConversation()
            return state.input.isEmpty
                && state.attachments.isEmpty
                && state.messages.isEmpty
                && state.output.isEmpty
                && state.errorMessage == nil
                && !state.isSending
        }

        XCTAssertTrue(cleared)
    }

    func testResponseLanguagesPersistAndControlRequestInstructions() async {
        let result = await MainActor.run {
            let suiteName = "PromptFloatTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            state.saveResponseLanguages([.english, .persian, .vietnamese])
            state.selectResponseLanguage(.persian)
            let instructions = state.finalAnswerInstructions(responseLanguage: state.activeResponseLanguage)

            let reloaded = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            return (
                reloaded.responseLanguages.map(\.code),
                reloaded.activeResponseLanguage?.code,
                instructions
            )
        }

        XCTAssertEqual(result.0, ["EN", "FA", "VI"])
        XCTAssertEqual(result.1, "FA")
        XCTAssertTrue(result.2.contains("Persian (Farsi)"))
        XCTAssertTrue(result.2.contains("overrides the language detected"))
    }

    func testProviderMetadataIsInternallyConsistent() {
        XCTAssertEqual(Set(AIProvider.allCases.map(\.endpointHost)).count, AIProvider.allCases.count)
        for provider in AIProvider.allCases {
            XCTAssertTrue(provider.models.contains(where: { $0.id == provider.defaultModel }))
            XCTAssertFalse(provider.keyPlaceholder.isEmpty)
        }
        XCTAssertTrue(AIProvider.groq.supportsImages(model: "qwen/qwen3.6-27b"))
        XCTAssertFalse(AIProvider.groq.supportsImages(model: "openai/gpt-oss-20b"))
        XCTAssertFalse(AIProvider.groq.models.contains(where: { $0.id == "llama-3.3-70b-versatile" }))
        XCTAssertTrue(AIProvider.openAI.supportsImages(model: AIProvider.openAI.defaultModel))
        XCTAssertTrue(AIProvider.gemini.supportsImages(model: AIProvider.gemini.defaultModel))
        XCTAssertEqual(AIProvider.gemini.endpointHost, "generativelanguage.googleapis.com")
        XCTAssertEqual(Set(AIResponseLanguage.allCases.map(\.code)).count, AIResponseLanguage.allCases.count)
    }

    func testProviderModelAndLanguageSelectionValidationAndPersistence() async {
        let result = await MainActor.run {
            let suiteName = "PromptFloatTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let noKey: (AIProvider) -> String = { _ in "" }
            let state = AppState(defaults: defaults, apiKeyReader: noKey)

            state.setProvider(.groq)
            state.setModel("not-a-real-model")
            let rejectedInvalidModel = state.model == AIProvider.groq.defaultModel
            state.setModel("openai/gpt-oss-20b")
            state.saveResponseLanguages([.vietnamese, .english])
            state.selectResponseLanguage(.vietnamese)
            state.selectResponseLanguage(.arabic)

            let reloaded = AppState(defaults: defaults, apiKeyReader: noKey)
            return (
                rejectedInvalidModel,
                reloaded.provider,
                reloaded.model,
                reloaded.responseLanguages.map(\.code),
                reloaded.activeResponseLanguage?.code
            )
        }

        XCTAssertTrue(result.0)
        XCTAssertEqual(result.1, .groq)
        XCTAssertEqual(result.2, "openai/gpt-oss-20b")
        XCTAssertEqual(result.3, ["EN", "VI"])
        XCTAssertEqual(result.4, "VI")
    }

    func testAPIKeyInputIsTrimmedAndConfigurationStateUpdates() async throws {
        let result = try await MainActor.run {
            let suiteName = "PromptFloatTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            var stored: [AIProvider: String] = [:]
            let state = AppState(
                defaults: defaults,
                apiKeyReader: { stored[$0] ?? "" },
                apiKeyWriter: { stored[$1] = $0 }
            )

            try state.saveAPIKey("  test-key\n", for: .anthropic)
            let saved = (stored[.anthropic], state.configuredProviders.contains(.anthropic))
            try state.saveAPIKey("   ", for: .anthropic)
            return (saved.0, saved.1, stored[.anthropic], state.configuredProviders.contains(.anthropic))
        }

        XCTAssertEqual(result.0, "test-key")
        XCTAssertTrue(result.1)
        XCTAssertEqual(result.2, "")
        XCTAssertFalse(result.3)
    }

    func testSendMovesDraftIntoHistoryAndAppendsProviderResponse() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        MockURLProtocol.handler = { request in
            let response = #"{"output":[{"type":"message","content":[{"type":"output_text","text":"Mock answer"}]}]}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }

        let state = await MainActor.run {
            let defaults = UserDefaults(suiteName: "PromptFloatTests.\(UUID().uuidString)")!
            let state = AppState(
                defaults: defaults,
                client: AIClient(session: session),
                apiKeyReader: { _ in "test-key" }
            )
            state.setMode(.ask)
            state.input = "Hello"
            return state
        }

        await state.send()
        let result = await MainActor.run {
            (state.input, state.attachments, state.messages, state.output, state.errorMessage, state.isSending)
        }
        XCTAssertEqual(result.0, "")
        XCTAssertTrue(result.1.isEmpty)
        XCTAssertEqual(result.2.count, 2)
        XCTAssertEqual(result.2[0].role, .user)
        XCTAssertEqual(result.2[0].text, "Hello")
        XCTAssertEqual(result.2[1].role, .assistant)
        XCTAssertEqual(result.2[1].text, "Mock answer")
        XCTAssertEqual(result.3, "Mock answer")
        XCTAssertNil(result.4)
        XCTAssertFalse(result.5)
    }

    func testMissingKeyAndUnsupportedImageErrorsRemainRecoverable() async {
        let states = await MainActor.run {
            let defaults = UserDefaults(suiteName: "PromptFloatTests.\(UUID().uuidString)")!
            let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            state.setMode(.ask)
            state.input = "Keep this message"
            let keyedState = AppState(defaults: defaults, apiKeyReader: { _ in "key" })
            keyedState.setMode(.ask)
            keyedState.setProvider(.groq)
            keyedState.setModel("openai/gpt-oss-20b")
            keyedState.input = "Describe"
            keyedState.attachments = [ImageAttachment(data: Data([1, 2, 3]))]
            return (state, keyedState)
        }
        await states.0.send()
        await states.1.send()
        let result = await MainActor.run {
            (states.0.errorMessage, states.1.errorMessage, states.0.messages.count)
        }

        XCTAssertTrue(result.0?.contains("API key") == true)
        XCTAssertTrue(result.1?.contains("does not accept images") == true)
        XCTAssertEqual(result.2, 1)
    }

    func testClearingConversationCancelsAnActiveNetworkRequest() async throws {
        DelayedURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DelayedURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let state = await MainActor.run {
            let defaults = UserDefaults(suiteName: "PromptFloatTests.\(UUID().uuidString)")!
            let state = AppState(
                defaults: defaults,
                client: AIClient(session: session),
                apiKeyReader: { _ in "key" }
            )
            state.setMode(.ask)
            state.input = "Cancel this"
            return state
        }
        let sendTask = Task { await state.send() }

        for _ in 0..<100 where !DelayedURLProtocol.didStart {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        await MainActor.run { state.clearConversation() }
        await sendTask.value

        XCTAssertTrue(DelayedURLProtocol.didStart)
        XCTAssertTrue(DelayedURLProtocol.didStop)
        let cleared = await MainActor.run {
            state.messages.isEmpty && !state.isSending && state.errorMessage == nil
        }
        XCTAssertTrue(cleared)
    }

    func testClientSurfacesProviderErrorsAndMissingOutput() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        MockURLProtocol.handler = { request in
            let response = #"{"error":{"message":"Rate limited"}}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!, response)
        }
        do {
            _ = try await AIClient(session: session).respond(
                provider: .groq,
                apiKey: "key",
                model: AIProvider.groq.defaultModel,
                instructions: "Answer",
                text: "Hello",
                images: []
            )
            XCTFail("Expected provider error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Rate limited"))
            XCTAssertTrue(error.localizedDescription.contains("429"))
        }

        MockURLProtocol.handler = { request in
            let response = #"{"choices":[{"message":{"content":"   "}}]}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }
        do {
            _ = try await AIClient(session: session).respond(
                provider: .groq,
                apiKey: "key",
                model: AIProvider.groq.defaultModel,
                instructions: "Answer",
                text: "Hello",
                images: []
            )
            XCTFail("Expected missing output error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("returned no text"))
        }
    }

    func testClipboardImageUsesOriginalEncodedDataAndInvalidImagesAreRejected() async {
        let rawPNG = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let extracted = encodedImageData { type in type == .png ? rawPNG : nil }
        XCTAssertEqual(extracted, rawPNG)
        XCTAssertNil(encodedImageData { _ in Data() })

        let rejected = await MainActor.run {
            let defaults = UserDefaults(suiteName: "PromptFloatTests.\(UUID().uuidString)")!
            let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            state.setMode(.ask)
            state.addImage(data: Data([1, 2, 3]))
            return (state.attachments.isEmpty, state.errorMessage)
        }
        XCTAssertTrue(rejected.0)
        XCTAssertTrue(rejected.1?.contains("not a supported image") == true)
    }

    func testComposerAndSettingsRenderAtSupportedWindowSizes() async {
        let result = await MainActor.run {
            let defaults = UserDefaults(suiteName: "PromptFloatTests.\(UUID().uuidString)")!
            let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
            state.setMode(.ask)
            state.messages = [
                ChatMessage(role: .user, text: "English message"),
                ChatMessage(role: .assistant, text: "## پاسخ\n\n- مورد اول\n- مورد دوم", provider: .openAI)
            ]

            let composer = NSHostingView(rootView: ComposerView(state: state, openSettings: {}, closePanel: {}))
            composer.appearance = NSAppearance(named: .darkAqua)
            composer.frame = NSRect(x: 0, y: 0, width: 440, height: 192)
            composer.layoutSubtreeIfNeeded()
            let minimumSizeRendered = composer.fittingSize.width > 0 && composer.fittingSize.height > 0
            composer.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
            composer.layoutSubtreeIfNeeded()

            let settings = NSHostingView(rootView: SettingsView(state: state, initialPage: .languages))
            settings.appearance = NSAppearance(named: .darkAqua)
            settings.frame = NSRect(x: 0, y: 0, width: 680, height: 480)
            settings.layoutSubtreeIfNeeded()
            let aiSettings = NSHostingView(rootView: SettingsView(state: state, initialPage: .general))
            aiSettings.appearance = NSAppearance(named: .darkAqua)
            aiSettings.frame = NSRect(x: 0, y: 0, width: 680, height: 480)
            aiSettings.layoutSubtreeIfNeeded()

            return (
                minimumSizeRendered,
                settings.fittingSize.width > 0,
                settings.fittingSize.height > 0,
                aiSettings.fittingSize.width > 0
            )
        }

        XCTAssertTrue(result.0)
        XCTAssertTrue(result.1)
        XCTAssertTrue(result.2)
        XCTAssertTrue(result.3)
    }

    func testResizeZonesDetectEdgesAndCornersAndRespectMinSize() {
        let bounds = NSRect(x: 0, y: 0, width: 680, height: 480)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 4, y: 4), in: bounds), .bottomLeft)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 676, y: 4), in: bounds), .bottomRight)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 4, y: 476), in: bounds), .topLeft)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 676, y: 476), in: bounds), .topRight)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 340, y: 477), in: bounds), .top)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 340, y: 2), in: bounds), .bottom)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 2, y: 240), in: bounds), .left)
        XCTAssertEqual(ResizeZone.detect(at: NSPoint(x: 678, y: 240), in: bounds), .right)
        // Center and header close button area must not trigger resize
        XCTAssertNil(ResizeZone.detect(at: NSPoint(x: 340, y: 240), in: bounds))
        XCTAssertNil(ResizeZone.detect(at: NSPoint(x: 653, y: 461), in: bounds))

        let initial = NSRect(x: 100, y: 100, width: 680, height: 480)
        let minSize = NSSize(width: 460, height: 320)
        let shrunkBottomRight = ResizeZone.bottomRight.resizedFrame(
            from: initial,
            deltaX: -500,
            deltaY: 500,
            minSize: minSize,
            visibleFrame: NSRect(x: 0, y: 0, width: 1440, height: 900)
        )
        XCTAssertEqual(shrunkBottomRight.width, 460)
        XCTAssertEqual(shrunkBottomRight.height, 320)
        XCTAssertEqual(shrunkBottomRight.maxY, initial.maxY)
    }

    @MainActor
    func testComposerTextInputGrowsLineByLine() {
        let textView = ComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 20))
        textView.font = .systemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true

        let h0 = textView.calculatedHeight()
        textView.string = "Line 1"
        let h1 = textView.calculatedHeight()
        textView.string = "Line 1\nLine 2"
        let h2 = textView.calculatedHeight()
        textView.string = "Line 1\nLine 2\nLine 3"
        let h3 = textView.calculatedHeight()

        XCTAssertEqual(h0, 20)
        XCTAssertEqual(h1, 20)
        XCTAssertGreaterThan(h2, h1)
        XCTAssertGreaterThan(h3, h2)
        XCTAssertEqual(h2 - h1, h3 - h2, accuracy: 2)
    }

    @MainActor
    func testBottomControlsReceiveClicksInsideFloatingPanel() {
        let suiteName = "PromptFloatTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let state = AppState(
            defaults: defaults,
            apiKeyReader: { _ in "sk-test" },
            apiKeyWriter: { _, _ in }
        )
        state.setMode(.ask)
        state.saveResponseLanguages([.english, .persian, .vietnamese])
        state.input = "Test message"

        var didOpenSettings = false
        let panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 192),
            styleMask: [.titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = false
        let hostingView = NSHostingView(
            rootView: ComposerView(
                state: state,
                openSettings: { didOpenSettings = true },
                closePanel: {}
            )
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 440, height: 192)
        panel.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()

        func collectClickViews(in view: NSView) -> [TabClickNSView] {
            var found: [TabClickNSView] = []
            if let clickView = view as? TabClickNSView {
                found.append(clickView)
            }
            for subview in view.subviews {
                found.append(contentsOf: collectClickViews(in: subview))
            }
            return found
        }

        let clickViews = collectClickViews(in: hostingView)
        var bottomButtons: [(view: TabClickNSView, frame: NSRect)] = []
        for view in clickViews {
            let rect = view.convert(view.bounds, to: nil)
            if rect.midY < 45 && rect.width > 0 {
                bottomButtons.append((view: view, frame: rect))
            }
        }
        bottomButtons.sort { $0.frame.minX < $1.frame.minX }

        // Translate back pill + 3 language buttons (EN, PR, VI) + Settings + + + Send = 7
        XCTAssertGreaterThanOrEqual(bottomButtons.count, 7)

        // Click PR (index 2: Translate=0, EN=1, PR=2) via hitTest
        let prFrame = bottomButtons[2].frame
        let prWindowPoint = NSPoint(x: prFrame.midX, y: prFrame.midY)
        XCTAssertNil(ResizeZone.detect(at: prWindowPoint, in: NSRect(origin: .zero, size: panel.frame.size)))
        let hitView = hostingView.hitTest(prWindowPoint)
        XCTAssertTrue(hitView is TabClickNSView)
        (hitView as? TabClickNSView)?.mouseDown(with: NSEvent())
        XCTAssertEqual(state.activeResponseLanguage?.name, "Persian")

        // Click Settings (index 4: Translate=0, EN=1, PR=2, VI=3, Settings=4)
        let settingsFrame = bottomButtons[4].frame
        let settingsWindowPoint = NSPoint(x: settingsFrame.midX, y: settingsFrame.midY)
        let settingsHit = hostingView.hitTest(settingsWindowPoint)
        XCTAssertTrue(settingsHit is TabClickNSView)
        (settingsHit as? TabClickNSView)?.mouseDown(with: NSEvent())
        XCTAssertTrue(didOpenSettings)

        var didResetFromEdgeDoubleClick = false
        panel.onEdgeDoubleClick = { didResetFromEdgeDoubleClick = true }
        if let edgeDoubleClickEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 2, y: 100),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 2,
            pressure: 1.0
        ) {
            panel.sendEvent(edgeDoubleClickEvent)
        }
        XCTAssertTrue(didResetFromEdgeDoubleClick)
    }

    @MainActor
    func testStepResponseLanguageAdvancesAndClampsCleanly() {
        let suiteName = "PromptFloatTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(defaults: defaults, apiKeyReader: { _ in "" })
        state.saveResponseLanguages([.english, .persian, .vietnamese])
        XCTAssertEqual(state.activeResponseLanguage, .english)

        // Cannot step before start
        XCTAssertFalse(state.stepResponseLanguage(by: -1))
        XCTAssertEqual(state.activeResponseLanguage, .english)

        XCTAssertTrue(state.stepResponseLanguage(by: 1))
        XCTAssertEqual(state.activeResponseLanguage, .persian)

        XCTAssertTrue(state.stepResponseLanguage(by: 1))
        XCTAssertEqual(state.activeResponseLanguage, .vietnamese)

        // Cannot step past end
        XCTAssertFalse(state.stepResponseLanguage(by: 1))
        XCTAssertEqual(state.activeResponseLanguage, .vietnamese)

        XCTAssertTrue(state.stepResponseLanguage(by: -1))
        XCTAssertEqual(state.activeResponseLanguage, .persian)
    }

    func testWheelStepAccumulatorThresholdsAndCooldown() {
        var wheel = WheelStepAccumulator(thresholdPrecise: 16, thresholdDiscrete: 0.65, cooldown: 0.10)

        // Sub-threshold precise scroll accumulates without stepping
        XCTAssertEqual(wheel.consume(deltaY: -9, isPrecise: true, timestamp: 1.00), 0)
        // Crossing threshold steps forward (+1)
        XCTAssertEqual(wheel.consume(deltaY: -9, isPrecise: true, timestamp: 1.02), 1)
        // Cooldown suppresses rapid follow-up within 100ms
        XCTAssertEqual(wheel.consume(deltaY: -25, isPrecise: true, timestamp: 1.06), 0)
        // After cooldown, upward scroll (positive deltaY) steps backward (-1)
        XCTAssertEqual(wheel.consume(deltaY: 20, isPrecise: true, timestamp: 1.15), -1)
        // Phase ended resets accumulator cleanly
        XCTAssertEqual(wheel.consume(deltaY: -12, isPrecise: true, isEnded: true, timestamp: 1.20), 0)
        XCTAssertEqual(wheel.accumulated, 0)
    }

    @MainActor
    func testHapticsEngineRecordsSelectionLightAndMediumEvents() async throws {
        HapticsEngine.shared.resetRecordedEvents()
        HapticsEngine.mediumTap()
        // Immediate duplicate tap within 35ms cooldown is suppressed
        HapticsEngine.lightTap()
        XCTAssertEqual(HapticsEngine.shared.recordedEvents, [.medium])

        try await Task.sleep(nanoseconds: 45_000_000)
        HapticsEngine.selection()
        HapticsEngine.lightTap()
        XCTAssertEqual(HapticsEngine.shared.recordedEvents, [.medium, .selection, .light])
    }

    @MainActor
    func testCenterLockedWheelPickerAndChoreographedControlsRender() {
        let picker = CenterLockedWheelPicker(
            header: "OpenAI Models",
            options: [
                WheelPickerOption(id: "a", title: "GPT-5.4", subtitle: "Flagship", badge: "Vision"),
                WheelPickerOption(id: "b", title: "GPT-5.4 mini", subtitle: "Fast", badge: "Vision"),
                WheelPickerOption(id: "c", title: "GPT-5.4 nano", subtitle: "Compact")
            ],
            initialID: "b",
            origin: .topTrailing
        ) { _ in }

        let hosting = NSHostingView(rootView: picker)
        hosting.frame = NSRect(x: 0, y: 0, width: 265, height: 180)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hosting.fittingSize.width, 200)
        XCTAssertGreaterThan(hosting.fittingSize.height, 100)
    }
}

@MainActor
private func writeUISnapshot(_ view: NSView, named name: String) {
    guard let directory = ProcessInfo.processInfo.environment["PROMPTFLOAT_UI_SNAPSHOT_DIR"] else { return }
    let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
    try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    view.displayIfNeeded()
    guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: representation)
    guard let data = representation.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: directoryURL.appendingPathComponent("\(name).png"), options: .atomic)
}

private func requestBodyData(_ request: URLRequest) throws -> Data {
    if let body = request.httpBody { return body }
    let stream = try XCTUnwrap(request.httpBodyStream)
    stream.open()
    defer { stream.close() }

    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count == 0 { break }
        if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
        result.append(buffer, count: count)
    }
    return result
}

private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            XCTFail("Mock URL handler was not set")
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class DelayedURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var started = false
    private static var stopped = false

    static var didStart: Bool {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    static var didStop: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    static func reset() {
        lock.lock()
        started = false
        stopped = false
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.started = true
        Self.lock.unlock()
    }

    override func stopLoading() {
        Self.lock.lock()
        Self.stopped = true
        Self.lock.unlock()
    }
}
