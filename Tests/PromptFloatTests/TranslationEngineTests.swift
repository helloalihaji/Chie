import AppKit
import SwiftUI
import XCTest
@testable import PromptFloat

final class TranslationEngineTests: XCTestCase {
    private static func containsPersian(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    func testLibraryVersionAndBundledPacks() {
        XCTAssertEqual(TranslationEngine.libraryVersion, 3)
        let store = TranslationModelStore.shared
        XCTAssertTrue(store.isCoreAvailable(), "Expected bundled core.ttpack.gz")
        XCTAssertTrue(store.isLanguageInstalled(.english), "Expected bundled English pack")
        XCTAssertTrue(store.isLanguageInstalled(.persian), "Expected bundled Persian pack")
        XCTAssertTrue(store.isLanguageInstalled(.vietnamese), "Expected bundled Vietnamese pack")
    }

    func testOfflineEnglishToPersianAndPersianToEnglishTranslation() async throws {
        let engine = TranslationEngine.shared
        final class PartialBox: @unchecked Sendable {
            private let lock = NSLock()
            var values: [String] = []
            func append(_ s: String) {
                lock.lock()
                values.append(s)
                lock.unlock()
            }
        }
        let partials = PartialBox()

        let enToFa = try await engine.translate(
            text: "Hello, how are you today?",
            source: .english,
            target: .persian,
            tone: .auto,
            beam: 4
        ) { partial in
            partials.append(partial)
        }

        XCTAssertFalse(enToFa.translated.isEmpty)
        XCTAssertTrue(Self.containsPersian(enToFa.translated), "Got: \(enToFa.translated)")
        XCTAssertFalse(partials.values.isEmpty)

        let faToEn = try await engine.translate(
            text: "امروز هوا خیلی خوب است و می‌خواهم کمی پیاده‌روی کنم.",
            source: .persian,
            target: .english,
            tone: .auto,
            beam: 4
        )
        XCTAssertTrue(
            faToEn.translated.lowercased().contains("weather") || faToEn.translated.lowercased().contains("today"),
            "Got: \(faToEn.translated)"
        )

        let formal = try await engine.translate(
            text: "Can you send me the report tomorrow?",
            source: .english,
            target: .persian,
            tone: .formal,
            beam: 4
        )
        let casual = try await engine.translate(
            text: "Can you send me the report tomorrow?",
            source: .english,
            target: .persian,
            tone: .casual,
            beam: 4
        )
        XCTAssertTrue(Self.containsPersian(formal.translated))
        XCTAssertTrue(Self.containsPersian(casual.translated))

        let viToFa = try await engine.translate(
            text: "Hôm nay thời tiết rất đẹp, cảm ơn bạn nhiều.",
            source: .vietnamese,
            target: .persian,
            tone: .auto,
            beam: 4
        )
        XCTAssertFalse(viToFa.translated.isEmpty)
        XCTAssertTrue(Self.containsPersian(viToFa.translated), "Expected Persian output for VI->FA, got: \(viToFa.translated)")
        print("VI->FA [\(viToFa.durationMs)ms]: \(viToFa.translated)")
    }

    func testQuickSelectionRoutingAndOptionHoldStateMachine() {
        let installed: Set<AIResponseLanguage> = [.english, .persian, .vietnamese]

        // Persian -> English
        let faRoute = QuickSelectionRouting.resolvePair(for: "سلام، حالت چطوره؟", installed: installed)
        XCTAssertEqual(faRoute.source, .persian)
        XCTAssertEqual(faRoute.target, .english)

        // English -> Persian (including English mentioning a Vietnamese colleague's name!)
        let enRoute = QuickSelectionRouting.resolvePair(for: "Can we ship this today?", installed: installed)
        XCTAssertEqual(enRoute.source, .english)
        XCTAssertEqual(enRoute.target, .persian)

        let enWithViName = QuickSelectionRouting.resolvePair(
            for: "@Elena (Hương Phan) issue already fixed. applied on source filter also",
            installed: installed
        )
        XCTAssertEqual(enWithViName.source, .english, "English sentence with a Vietnamese name must stay English")
        XCTAssertEqual(enWithViName.target, .persian)

        // Vietnamese -> Persian (including short Latin-1 diacritic, Zalo chat, and decomposed NFD strings)
        for sample in [
            "Xin chào",
            "Xin cha\u{0300}o",
            "Cảm ơn bạn rất nhiều",
            "Hôm nay trời đẹp quá",
            "cái này bên SPX nó tự hoàn"
        ] {
            let viRoute = QuickSelectionRouting.resolvePair(for: sample, installed: installed)
            XCTAssertEqual(viRoute.source, .vietnamese, "Expected Vietnamese for \(sample)")
            XCTAssertEqual(viRoute.target, .persian, "Expected Persian target for \(sample)")
        }

        // OptionHoldStateMachine safety against accidental shortcut triggers
        var machine = OptionHoldStateMachine()
        XCTAssertEqual(machine.handleFlagsChanged(.option), .startTimer)
        XCTAssertEqual(machine.handleFlagsChanged(.option), .none)
        // Pressing another key while holding Option cancels and suppresses until release
        XCTAssertEqual(machine.handleInterrupt(), .cancelTimer)
        XCTAssertEqual(machine.handleFlagsChanged(.option), .none)
        // Releasing Option resets suppression
        XCTAssertEqual(machine.handleFlagsChanged([]), .none)
        XCTAssertEqual(machine.handleFlagsChanged(.option), .startTimer)
        // Adding Command cancels and suppresses
        XCTAssertEqual(machine.handleFlagsChanged([.option, .command]), .cancelTimer)
        XCTAssertEqual(machine.handleFlagsChanged(.option), .none)
        // Full release re-arms
        XCTAssertEqual(machine.handleFlagsChanged([]), .none)
        XCTAssertEqual(machine.handleFlagsChanged(.option), .startTimer)

        // BiDi RTL display check for Persian sentences starting with an English brand name
        let mixedFa = "ShopeeFood همین الان خبر داد که سرویسش رو در دا نانگ باز کرده، پس SPF رو برای من دوباره باز کردی."
        XCTAssertEqual(TextFlow.dominantDirection(for: mixedFa), .rightToLeft)
        let bidi = TextFlow.bidiDisplayString(mixedFa, direction: .rightToLeft)
        XCTAssertTrue(bidi.hasPrefix("\u{200F}ShopeeFood"))
        XCTAssertEqual(TextFlow.dominantDirection(for: "Hello سلام"), .leftToRight)
    }

    @MainActor
    func testSelectionHUDMixedRTLSnapshot() {
        let hudState = SelectionHUDState()
        hudState.sourceLanguage = .vietnamese
        hudState.targetLanguage = .persian
        hudState.translatedText = "ShopeeFood همین الان خبر داد که سرویسش رو در دا نانگ باز کرده، پس SPF رو برای من دوباره باز کردی."
        let view = SelectionTranslateHUDView(state: hudState, onRequestAccessibility: {}, onClose: {})
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.frame = NSRect(x: 0, y: 0, width: 370, height: 112)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hosting.fittingSize.height, 0)

        if let outPath = ProcessInfo.processInfo.environment["HOVER_RTL_SNAPSHOT_PATH"] {
            hosting.displayIfNeeded()
            if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: outPath), options: .atomic)
                }
            }
        }
    }

    func testLanguageDetectorScripts() {
        let installed: Set<AIResponseLanguage> = [.english, .persian]
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "سلام چطوری؟", installed: installed), .persian)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "Hello world", installed: installed), .english)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "Xin chào tiếng Việt", installed: installed), .vietnamese)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "Привет мир", installed: installed), .russian)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "こんにちは世界", installed: installed), .japanese)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "안녕하세요", installed: installed), .korean)
        XCTAssertEqual(TranslationLanguageDetector.detect(text: "नमस्ते दुनिया", installed: installed), .hindi)
    }

    @MainActor
    func testAppStateDefaultsToTranslateAndSupportsAskAndCompactLayout() async throws {
        let suiteName = "TranslateModeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(
            defaults: defaults,
            apiKeyReader: { _ in "test-key" },
            apiKeyWriter: { _, _ in }
        )

        XCTAssertEqual(state.mode, .translate)
        XCTAssertTrue(state.isTranslateMode)
        XCTAssertFalse(state.canSend)

        let enPair = state.resolveTranslationPair(for: "Good morning")
        XCTAssertEqual(enPair.source, .english)
        XCTAssertEqual(enPair.target, .persian)

        let faPair = state.resolveTranslationPair(for: "صبح بخیر")
        XCTAssertEqual(faPair.source, .persian)
        XCTAssertEqual(faPair.target, .english)

        state.input = "The meeting starts at ten tomorrow morning"
        for _ in 0..<80 where state.translationResult.translatedText.isEmpty || state.translationResult.isStreaming {
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        XCTAssertTrue(Self.containsPersian(state.translationResult.translatedText))

        let compactComposer = NSHostingView(rootView: ComposerView(state: state, openSettings: {}, closePanel: {}))
        compactComposer.frame = NSRect(x: 0, y: 0, width: 440, height: 192)
        compactComposer.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(compactComposer.fittingSize.height, 0)

        state.setMode(.ask)
        XCTAssertTrue(state.isAskMode)
        XCTAssertTrue(state.canSend)

        let settingsHosting = NSHostingView(rootView: SettingsView(state: state, initialPage: .languages))
        settingsHosting.frame = NSRect(x: 0, y: 0, width: 680, height: 480)
        settingsHosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(settingsHosting.fittingSize.height, 0)
    }
}
