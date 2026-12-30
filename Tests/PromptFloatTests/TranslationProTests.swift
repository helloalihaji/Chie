import AppKit
import SwiftUI
import XCTest
@testable import PromptFloat

final class TranslationProTests: XCTestCase {
    // MARK: - Text Pipeline & Entity Masking

    func testUnwrapSoftNewlinesPreservesParagraphsListsAndCodeBlocks() {
        let wrapped = """
        The shipment arrived at the sorting center
        yesterday afternoon and is ready for pickup.

        - First item
        - Second item

        ```
        lineOne
        lineTwo
        ```
        """
        let unwrapped = TranslationTextPipeline.unwrapSoftNewlines(wrapped)
        XCTAssertTrue(unwrapped.contains("The shipment arrived at the sorting center yesterday afternoon and is ready for pickup."))
        XCTAssertTrue(unwrapped.contains("- First item\n- Second item"))
        XCTAssertTrue(unwrapped.contains("lineOne\nlineTwo"))
    }

    func testVietnameseChatShorthandExpandsLowercaseButProtectsAcronymsAndURLs() {
        let input = "e ko gửi đc đh cho kh bên SPX https://example.com/ko/dc `ko`"
        let expanded = TranslationTextPipeline.expandVietnameseChatShorthand(input)
        XCTAssertTrue(expanded.contains("không gửi được đơn hàng cho khách hàng"), "Got: \(expanded)")
        XCTAssertTrue(expanded.contains("SPX"), "Uppercase acronym must stay untouched")
        XCTAssertTrue(expanded.contains("https://example.com/ko/dc"), "URL must stay untouched")
        XCTAssertTrue(expanded.contains("`ko`"), "Inline code must stay untouched")
    }

    func testEntityAndGlossaryMaskingRoundTripsAndHandlesPartialStreamingTags() {
        let glossary = [
            GlossaryTerm(source: "Allingo", target: "", keepAsIs: true),
            GlossaryTerm(source: "COD", target: "پرداخت در محل", keepAsIs: false)
        ]
        let input = "Check @Elena's Allingo order #AG-9821 for COD at https://api.allingo.vn/v2/orders using `POST /ship`."
        let masked = TranslationTextPipeline.maskEntities(input, glossary: glossary)

        XCTAssertTrue(masked.usesHTML)
        XCTAssertTrue(masked.text.contains(#"<a href="u0" />"#))
        XCTAssertFalse(masked.text.contains("https://api.allingo.vn"))
        XCTAssertFalse(masked.text.contains("Allingo"))
        XCTAssertFalse(masked.text.contains("`POST /ship`"))

        let restored = masked.unmask(masked.text)
        XCTAssertTrue(restored.contains("https://api.allingo.vn/v2/orders"))
        XCTAssertTrue(restored.contains("@Elena"))
        XCTAssertTrue(restored.contains("#AG-9821"))
        XCTAssertTrue(restored.contains("Allingo"))
        XCTAssertTrue(restored.contains("پرداخت در محل"))
        XCTAssertTrue(restored.contains("`POST /ship`"))

        // Partial incomplete tag at the end during streaming must be cleanly hidden
        let partial = "سفارش <emoji doc-id=\"m0\""
        XCTAssertEqual(masked.unmask(partial), "سفارش ")
    }

    func testPersianTypographyPolisherFixesZWNJAndPunctuationWithoutCorruptingURLs() {
        let messy = "من مي خواهم سفارش ها را سريع تر بررسي كنم ? لطفا https://api.allingo.vn/test?a=1 را ببينيد ."
        let polished = TranslationTextPipeline.polishPersianTypography(messy)
        XCTAssertTrue(polished.contains("می\u{200C}خواهم"), "Got: \(polished)")
        XCTAssertTrue(polished.contains("سفارش\u{200C}ها"), "Got: \(polished)")
        XCTAssertTrue(polished.contains("سریع\u{200C}تر"), "Got: \(polished)")
        XCTAssertTrue(polished.contains("بررسی کنم؟"), "Got: \(polished)")
        XCTAssertTrue(polished.contains("https://api.allingo.vn/test?a=1"), "URL must not be altered: \(polished)")
        XCTAssertTrue(polished.hasSuffix("ببینید."), "Space before period should be removed: \(polished)")
    }

    // MARK: - Enhanced Language Detection

    func testLanguageDetectorIgnoresLongEnglishURLsAndDetectsUnaccentedVietnamese() {
        let installed: Set<AIResponseLanguage> = [.english, .persian, .vietnamese]

        let faWithLongURL = "سلام لطفا https://dashboard.allingo.vn/very/long/english/shipment/tracking/url/1234567890 رو چک کن"
        XCTAssertEqual(
            TranslationLanguageDetector.detect(text: faWithLongURL, installed: installed),
            .persian,
            "Persian sentence with a long English URL must still detect as Persian"
        )

        let unaccentedVi1 = "cam on ban nhieu nha"
        XCTAssertEqual(
            TranslationLanguageDetector.detect(text: unaccentedVi1, installed: installed),
            .vietnamese
        )

        let unaccentedVi2 = "em gui anh don hang nay khong duoc roi"
        XCTAssertEqual(
            TranslationLanguageDetector.detect(text: unaccentedVi2, installed: installed),
            .vietnamese
        )

        // Ordinary English must never false-positive as unaccented Vietnamese
        XCTAssertEqual(
            TranslationLanguageDetector.detect(text: "Please check the shipment order today", installed: installed),
            .english
        )

        // New script detectors
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "שלום עולם", installed: installed), .hebrew)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "สวัสดีชาวโลก", installed: installed), .thai)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "Привіт світе", installed: installed), .ukrainian)
    }

    // MARK: - Live Offline TinyTranslate with HTML Masking, High Beam, Controls & Pivot

    func testOfflineTranslationPreservesURLsMentionsGlossaryAndSupportsPivotAndCache() async throws {
        let engine = TranslationEngine.shared
        await engine.clearResultCache()

        var cfg = OfflineTranslationConfig()
        cfg.controls = TranslationControlOptions(tone: .formal, pluralYou: true, variantID: 0)
        cfg.beam = 6
        cfg.glossary = [GlossaryTerm(source: "Allingo", target: "", keepAsIs: true)]
        cfg.protectEntities = true
        cfg.polishPersianTypography = true

        let src = "Please check Allingo order #AG-4201 with @Elena at https://allingo.vn/orders today."
        let out = try await engine.translate(text: src, source: .english, target: .persian, config: cfg)
        XCTAssertTrue(out.translated.contains("https://allingo.vn/orders"), "URL lost in: \(out.translated)")
        XCTAssertTrue(out.translated.contains("Allingo"), "Glossary term lost in: \(out.translated)")
        XCTAssertTrue(out.translated.contains("#AG-4201"), "Order ID lost in: \(out.translated)")
        XCTAssertTrue(out.translated.contains("@Elena"), "Mention lost in: \(out.translated)")
        XCTAssertEqual(out.origin, .offline)

        // Second identical call should hit the in-memory LRU cache instantly (<= 1ms)
        let cached = try await engine.translate(text: src, source: .english, target: .persian, config: cfg)
        XCTAssertEqual(cached.translated, out.translated)
        XCTAssertEqual(cached.durationMs, 1)

        // English pivot for VI -> EN -> FA
        var pivotCfg = OfflineTranslationConfig()
        pivotCfg.pivotNonEnglishThroughEnglish = true
        pivotCfg.expandVietnameseShorthand = true
        pivotCfg.polishPersianTypography = true
        let pivotOut = try await engine.translate(
            text: "e ko gửi đc đh hôm nay, cảm ơn bạn nhiều",
            source: .vietnamese,
            target: .persian,
            config: pivotCfg
        )
        XCTAssertEqual(pivotOut.origin, .offlinePivot)
        XCTAssertFalse(pivotOut.translated.isEmpty)
        XCTAssertTrue(pivotOut.translated.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) })
    }

    func testControlOptionsBitmaskMatchesTinyTranslateHeader() {
        let opts = TranslationControlOptions(
            tone: .formal,
            pluralYou: true,
            speakerGender: .male,
            addresseeGender: .female,
            variantID: 2
        )
        let expected: UInt16 = (1 << 2) | (1 << 3) | (1 << 5) | (1 << 4) | (2 << 7)
        XCTAssertEqual(opts.controlMask, expected)
    }

    // MARK: - Offline Dictionary Enrichment

    func testDictionaryEngineEnrichesSingleEnglishAndPersianWords() async {
        XCTAssertTrue(DictionaryEngine.shouldEnrichTranslation(text: "resilient", source: .english, target: .persian))
        XCTAssertFalse(DictionaryEngine.shouldEnrichTranslation(text: "This is a full sentence to translate.", source: .english, target: .persian))
        XCTAssertFalse(DictionaryEngine.shouldEnrichTranslation(text: "Xin chào", source: .vietnamese, target: .persian))

        let enLookup = await DictionaryEngine.shared.lookup("resilient")
        XCTAssertNotNil(enLookup.primary)
        XCTAssertEqual(enLookup.primary?.word.lowercased(), "resilient")
        XCTAssertFalse(enLookup.primary?.meanings.isEmpty ?? true)

        let faLookup = await DictionaryEngine.shared.lookup("کتاب")
        XCTAssertNotNil(faLookup.primary)
        XCTAssertFalse(faLookup.primary?.meanings.isEmpty ?? true)
    }

    // MARK: - AI Streaming, Local Server Discovery & Enrichment Parsing

    func testAIClientStreamsSSEAndDiscoversLocalModels() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProMockURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        // 1. OpenAI-compatible Local streaming (Ollama / LM Studio)
        ProMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "http://localhost:11434/v1/chat/completions")
            let sse = """
            data: {"choices":[{"delta":{"content":"سلام "}}]}

            data: {"choices":[{"delta":{"content":"دنیا"}}]}

            data: [DONE]

            """.data(using: .utf8)!
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (resp, sse)
        }

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var items: [String] = []
            func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
        }
        let partials = Collector()
        let streamed = try await AIClient(session: session).streamRespond(
            provider: .local,
            apiKey: "",
            model: "hy-mt3:1.8b",
            instructions: "Translate to Persian",
            text: "Hello world"
        ) { partial in
            partials.add(partial)
        }
        XCTAssertEqual(streamed, "سلام دنیا")
        XCTAssertGreaterThanOrEqual(partials.items.count, 2)

        // 2. Discover local models via /v1/models
        ProMockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "http://localhost:1234/v1/models")
            let json = #"{"data":[{"id":"hy-mt3:1.8b"},{"id":"translategemma:4b"}]}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, json)
        }
        let discovered = try await AIClient(session: session).discoverLocalModels(baseURL: "http://localhost:1234/v1")
        XCTAssertEqual(discovered, ["hy-mt3:1.8b", "translategemma:4b"])

        // 3. Stream delta parser sanity across all cloud formats
        XCTAssertEqual(
            AIClient.extractStreamDelta(provider: .openAI, jsonLine: #"{"type":"response.output_text.delta","delta":"Hi"}"#),
            "Hi"
        )
        XCTAssertEqual(
            AIClient.extractStreamDelta(provider: .anthropic, jsonLine: #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"There"}}"#),
            "There"
        )
        XCTAssertEqual(
            AIClient.extractStreamDelta(provider: .gemini, jsonLine: #"{"candidates":[{"content":{"parts":[{"text":"hidden","thought":true},{"text":"Visible"}]}}]}"#),
            "Visible"
        )
    }

    func testAITranslationPromptIncludesAppContextGlossaryAndParsesAlternatives() {
        let ctx = FrontmostAppContext(appName: "Zalo", bundleIdentifier: "com.vng.zalo", category: .chat)
        XCTAssertEqual(FrontmostAppContext.classify(bundleID: "com.vng.zalo", appName: "Zalo"), .chat)
        XCTAssertEqual(FrontmostAppContext.classify(bundleID: "com.microsoft.VSCode", appName: "Code"), .code)
        XCTAssertEqual(FrontmostAppContext.classify(bundleID: "com.apple.mail", appName: "Mail"), .email)

        let req = AITranslationRequest(
            text: "cái này bên SPX ko giao đc",
            source: .vietnamese,
            target: .persian,
            controls: TranslationControlOptions(tone: .casual, pluralYou: true),
            style: .chat,
            glossary: [
                GlossaryTerm(source: "SPX", keepAsIs: true),
                GlossaryTerm(source: "Allingo", target: "آلینگو", keepAsIs: false)
            ],
            appContext: ctx
        )
        let prompt = AITranslationService.buildTranslationInstructions(for: req)
        XCTAssertTrue(prompt.contains("Zalo"))
        XCTAssertTrue(prompt.contains("Keep \"SPX\" untouched"))
        XCTAssertTrue(prompt.contains("Translate \"Allingo\" specifically as \"آلینگو\""))
        XCTAssertTrue(prompt.contains("ZWNJ"))

        let json = """
        ```json
        {
          "alternatives": [
            {"label": "Natural", "text": "این بسته رو SPX نمي تونه تحویل بده"},
            {"label": "Formal", "text": "امکان تحویل این سفارش توسط SPX وجود ندارد"}
          ],
          "nuance": "«ko» و «đc» در چت ویتنامی مخفف không و được هستند."
        }
        ```
        """
        let parsed = AITranslationService.parseEnrichment(raw: json, target: .persian)
        XCTAssertEqual(parsed.alternatives.count, 2)
        XCTAssertTrue(parsed.alternatives[0].text.contains("نمی\u{200C}تونه"))
        XCTAssertNotNil(parsed.nuanceNote)
    }

    @MainActor
    func testAppStateProSettingsGlossaryPersistenceAndHybridRefineFlow() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProMockURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        ProMockURLProtocol.handler = { request in
            let sse = """
            data: {"choices":[{"delta":{"content":"سفارش Allingo امروز ارسال شد."}}]}

            data: [DONE]

            """.data(using: .utf8)!
            return (
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!,
                sse
            )
        }

        let suiteName = "TranslationProTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(
            defaults: defaults,
            client: AIClient(session: session),
            apiKeyReader: { _ in "" },
            apiKeyWriter: { _, _ in }
        )

        state.setTranslationEngineMode(.hybrid)
        state.setTranslationStylePreset(.chat)
        state.setTranslationBeamQuality(8)
        state.setTranslationPluralYou(true)
        state.setTranslationAIProvider(.local)
        state.setLocalServerURL("http://localhost:11434/v1")
        state.addGlossaryTerm(source: "Allingo", target: "", keepAsIs: true)

        // Verify persistence across reload
        let reloaded = AppState(defaults: defaults, client: AIClient(session: session), apiKeyReader: { _ in "" })
        XCTAssertEqual(reloaded.translationEngineMode, .hybrid)
        XCTAssertEqual(reloaded.translationStylePreset, .chat)
        XCTAssertEqual(reloaded.translationBeamQuality, 8)
        XCTAssertTrue(reloaded.translationPluralYou)
        XCTAssertEqual(reloaded.translationAIProvider, .local)
        XCTAssertEqual(reloaded.translationGlossary.first?.source, "Allingo")

        // Verify Hybrid translation upgrades from offline to AI seamlessly
        reloaded.input = "Allingo order shipped today."
        reloaded.translateNow()
        for _ in 0..<80 {
            if reloaded.translationResult.origin.isAI && !reloaded.translationResult.isRefiningWithAI {
                break
            }
            try await Task.sleep(nanoseconds: 35_000_000)
        }
        XCTAssertTrue(reloaded.translationResult.origin.isAI, "Expected hybrid AI upgrade, got origin: \(reloaded.translationResult.origin)")
        XCTAssertEqual(reloaded.translationResult.translatedText, "سفارش Allingo امروز ارسال شد.")
    }

    @MainActor
    func testProTranslateComposerHUDAndSettingsRenderCleanly() async {
        let suiteName = "TranslationProUIRender.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(defaults: defaults, apiKeyReader: { $0 == .anthropic ? "sk-ant-test" : "" })
        state.setProvider(.anthropic)
        state.setTranslationEngineMode(.hybrid)
        state.addGlossaryTerm(source: "Allingo", target: "", keepAsIs: true)
        state.addGlossaryTerm(source: "COD", target: "پرداخت در محل", keepAsIs: false)
        let dictEntry = await DictionaryEngine.shared.lookup("resilient").primary
        state.translationResult = TranslationResult(
            sourceText: "resilient",
            translatedText: "انعطاف‌پذیر، تاب‌آور",
            sourceLanguage: .english,
            targetLanguage: .persian,
            tone: .auto,
            isStreaming: false,
            durationMs: 22,
            missingLanguages: [],
            errorMessage: nil,
            origin: .offline,
            enrichment: TranslationEnrichment(
                alternatives: [
                    TranslationAlternative(label: "Natural", text: "تاب‌آور و مقاوم"),
                    TranslationAlternative(label: "Formal", text: "دارای انعطاف‌پذیری بالا")
                ],
                nuanceNote: "به‌معنای توانایی برگشت سریع پس از فشار یا مشکل است."
            ),
            backTranslation: "Flexible, resilient",
            dictionaryEntry: dictEntry
        )

        let composerCompact = NSHostingView(rootView: ComposerView(state: state, openSettings: {}, closePanel: {}))
        composerCompact.appearance = NSAppearance(named: .darkAqua)
        composerCompact.frame = NSRect(x: 0, y: 0, width: 440, height: 192)
        composerCompact.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(composerCompact.fittingSize.width, 0)

        let composerExpanded = NSHostingView(rootView: ComposerView(state: state, openSettings: {}, closePanel: {}))
        composerExpanded.appearance = NSAppearance(named: .darkAqua)
        composerExpanded.frame = NSRect(x: 0, y: 0, width: 460, height: 340)
        composerExpanded.layoutSubtreeIfNeeded()

        let hudState = SelectionHUDState()
        hudState.sourceText = "resilient"
        hudState.sourceLanguage = .english
        hudState.targetLanguage = .persian
        hudState.tone = .casual
        hudState.origin = .offline
        hudState.canRefineWithAI = true
        hudState.translatedText = "انعطاف‌پذیر، مقاوم"
        hudState.dictionaryEntry = dictEntry
        let hudView = NSHostingView(rootView: SelectionTranslateHUDView(state: hudState, onRequestAccessibility: {}, onClose: {}))
        hudView.appearance = NSAppearance(named: .darkAqua)
        hudView.frame = NSRect(x: 0, y: 0, width: 340, height: 132)
        hudView.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hudView.fittingSize.height, 0)

        let settingsTranslate = NSHostingView(rootView: SettingsView(state: state, initialPage: .languages))
        settingsTranslate.appearance = NSAppearance(named: .darkAqua)
        settingsTranslate.frame = NSRect(x: 0, y: 0, width: 680, height: 480)
        settingsTranslate.layoutSubtreeIfNeeded()

        let settingsAI = NSHostingView(rootView: SettingsView(state: state, initialPage: .general))
        settingsAI.appearance = NSAppearance(named: .darkAqua)
        settingsAI.frame = NSRect(x: 0, y: 0, width: 680, height: 480)
        settingsAI.layoutSubtreeIfNeeded()

        if let outDir = ProcessInfo.processInfo.environment["HOVER_PRO_SNAPSHOT_DIR"] {
            let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            for (name, view) in [
                ("composer-compact", composerCompact as NSView),
                ("composer-pro", composerExpanded as NSView),
                ("hud-pro", hudView as NSView),
                ("settings-translate", settingsTranslate as NSView),
                ("settings-ai", settingsAI as NSView)
            ] {
                view.displayIfNeeded()
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: dirURL.appendingPathComponent("\(name).png"), options: .atomic)
                    }
                }
            }
        }
    }
}

private final class ProMockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            XCTFail("ProMockURLProtocol handler not set")
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
