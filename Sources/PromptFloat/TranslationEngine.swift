import CTinyTranslate
import Foundation
import NaturalLanguage

enum TranslationLanguageDetector {
    private static let vietnameseHintWords: Set<String> = [
        "chào", "cảm", "không", "bạn", "của", "này", "với", "được", "người",
        "hôm", "nhưng", "nhiều", "rất", "đang", "một", "trời", "việt", "tiếng",
        "làm", "gì", "sao", "quá", "tôi", "mình", "cũng", "đã", "sẽ", "về",
        "cái", "bên", "nó", "tự", "hoàn", "chị", "rồi", "để", "cho", "có"
    ]

    /// High-precision unaccented Vietnamese (`không dấu`) words that never collide with English.
    private static let unaccentedVietnameseWords: Set<String> = [
        "khong", "duoc", "cam", "nhieu", "chao", "ban", "cua", "nay", "voi",
        "nguoi", "hom", "nhung", "rat", "dang", "mot", "troi", "viet", "tieng",
        "lam", "qua", "toi", "minh", "cung", "cai", "ben", "tu", "hoan", "chi",
        "roi", "cho", "don", "hang", "khach", "gui", "giup", "em", "anh", "oi",
        "nha", "nhe", "chua", "xong", "kiem", "tra", "xu", "ly", "bao", "nhieu",
        "chuyen", "khoan", "san", "pham", "nhan", "vien", "nhu", "the", "nao",
        "trc", "ntn", "mng", "ko", "dc", "bnh", "tks"
    ]

    /// Strong two-word unaccented Vietnamese phrases that immediately disambiguate short chat messages.
    private static let unaccentedVietnameseBigrams: Set<String> = [
        "khong duoc", "cam on", "xin chao", "em gui", "anh oi", "chi oi",
        "don hang", "khach hang", "ben em", "ben anh", "giup em", "bao nhieu",
        "xu ly", "kiem tra", "chua xong", "da xong", "san pham", "nhan vien",
        "chuyen khoan", "hom nay", "ngay mai", "cam on ban", "ko duoc", "ko dc"
    ]

    private static func isUniquelyVietnameseScalar(_ v: UInt32) -> Bool {
        (0x1EA0...0x1EF9).contains(v)
            || v == 0x0102 || v == 0x0103
            || v == 0x0110 || v == 0x0111
            || v == 0x01A0 || v == 0x01A1
            || v == 0x01AF || v == 0x01B0
    }

    static func detect(
        text: String,
        installed: Set<AIResponseLanguage>,
        fallback: AIResponseLanguage = .english
    ) -> AIResponseLanguage {
        let stripped = TranslationTextPipeline.stripNonProseForDetection(text)
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
        guard !trimmed.isEmpty else { return fallback }

        // Fast, high-precision script checks (handles short phrases better than statistical NLLanguageRecognizer).
        var persianUniqueCount = 0
        var arabicScriptCount = 0
        var hebrewCount = 0
        var greekCount = 0
        var thaiCount = 0
        var ukrainianUniqueCount = 0
        var cyrillicCount = 0
        var cjkCount = 0
        var kanaCount = 0
        var hangulCount = 0
        var devanagariCount = 0
        var vietnameseMarkCount = 0
        var turkishUniqueCount = 0
        var latinCount = 0

        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v == 0x067E || v == 0x0686 || v == 0x0698 || v == 0x06AF || v == 0x06A9 || v == 0x06CC {
                persianUniqueCount += 1
                arabicScriptCount += 1
            } else if (0x0600...0x06FF).contains(v) {
                arabicScriptCount += 1
            } else if (0x0590...0x05FF).contains(v) {
                hebrewCount += 1
            } else if (0x0370...0x03FF).contains(v) {
                greekCount += 1
            } else if (0x0E00...0x0E7F).contains(v) {
                thaiCount += 1
            } else if v == 0x0404 || v == 0x0454 || v == 0x0406 || v == 0x0456 || v == 0x0407 || v == 0x0457 || v == 0x0490 || v == 0x0491 {
                ukrainianUniqueCount += 1
                cyrillicCount += 1
            } else if (0x0400...0x04FF).contains(v) {
                cyrillicCount += 1
            } else if (0x3040...0x30FF).contains(v) {
                kanaCount += 1
            } else if (0xAC00...0xD7AF).contains(v) || (0x1100...0x11FF).contains(v) {
                hangulCount += 1
            } else if (0x4E00...0x9FFF).contains(v) {
                cjkCount += 1
            } else if (0x0900...0x097F).contains(v) {
                devanagariCount += 1
            } else if Self.isUniquelyVietnameseScalar(v) {
                vietnameseMarkCount += 1
                latinCount += 1
            } else if v == 0x011E || v == 0x011F || v == 0x015E || v == 0x015F || v == 0x0130 || v == 0x0131 {
                turkishUniqueCount += 1
                latinCount += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) || (0x00C0...0x024F).contains(v) {
                latinCount += 1
            }
        }

        if kanaCount > 0 { return .japanese }
        if hangulCount > 0 { return .korean }
        if devanagariCount > 0 { return .hindi }
        if thaiCount > 0 { return .thai }
        if hebrewCount > latinCount && hebrewCount > 0 { return .hebrew }
        if greekCount > latinCount && greekCount > 0 { return .greek }
        if cjkCount > latinCount && cjkCount > 0 { return .chinese }
        if cyrillicCount > latinCount && cyrillicCount > 0 {
            return ukrainianUniqueCount > 0 ? .ukrainian : .russian
        }

        if arabicScriptCount > 0 && (arabicScriptCount >= latinCount || (persianUniqueCount > 0 && arabicScriptCount * 2 >= latinCount)) {
            if persianUniqueCount > 0 {
                return .persian
            }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(trimmed)
            if recognizer.dominantLanguage == .arabic && installed.contains(.arabic) {
                return .arabic
            }
            if recognizer.dominantLanguage == .persian {
                return .persian
            }
            if installed.contains(.persian) && !installed.contains(.arabic) {
                return .persian
            }
            return recognizer.dominantLanguage == .arabic ? .arabic : .persian
        }

        // Word-ratio check for Vietnamese (both accented and unaccented Zalo chat)
        let words = trimmed.lowercased().split { !$0.isLetter }.map(String.init)
        if !words.isEmpty {
            let viUniqueWordCount = words.filter { word in
                word.unicodeScalars.contains { Self.isUniquelyVietnameseScalar($0.value) }
            }.count
            let viHintWordCount = words.filter { word in
                word.unicodeScalars.contains { Self.isUniquelyVietnameseScalar($0.value) }
                    || Self.vietnameseHintWords.contains(word)
            }.count

            let viRatio = Double(viHintWordCount) / Double(words.count)
            if (words.count <= 2 && viUniqueWordCount >= 1) || (viHintWordCount >= 1 && viRatio >= 0.30) {
                return .vietnamese
            }

            // Unaccented Vietnamese (`không dấu`) check via strong bigrams or high word ratio
            if words.count >= 2 {
                var hasStrongBigram = false
                for idx in 0..<(words.count - 1) {
                    if Self.unaccentedVietnameseBigrams.contains("\(words[idx]) \(words[idx + 1])") {
                        hasStrongBigram = true
                        break
                    }
                }
                let unaccentedCount = words.filter { Self.unaccentedVietnameseWords.contains($0) }.count
                let unaccentedRatio = Double(unaccentedCount) / Double(words.count)
                if hasStrongBigram && unaccentedRatio >= 0.45 {
                    return .vietnamese
                }
                if words.count >= 3 && unaccentedCount >= 3 && unaccentedRatio >= 0.60 {
                    return .vietnamese
                }
            }
        }

        if turkishUniqueCount > 0 && Double(turkishUniqueCount) / Double(max(1, words.count)) >= 0.25 {
            return .turkish
        }

        // Statistical detection for Latin-script languages when text has enough signal.
        if trimmed.count >= 5 {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(trimmed)
            if let dominant = recognizer.dominantLanguage,
               let mapped = mapNLLanguage(dominant) {
                let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
                let confidence = hypotheses[dominant] ?? 0
                if confidence >= 0.60 || (confidence >= 0.42 && installed.contains(mapped)) {
                    return mapped
                }
            }
        }

        if vietnameseMarkCount > 0 { return .vietnamese }
        if turkishUniqueCount > 0 { return .turkish }

        return fallback
    }

    private static func mapNLLanguage(_ nl: NLLanguage) -> AIResponseLanguage? {
        switch nl {
        case .english: return .english
        case .persian: return .persian
        case .vietnamese: return .vietnamese
        case .spanish: return .spanish
        case .french: return .french
        case .german: return .german
        case .arabic: return .arabic
        case .simplifiedChinese, .traditionalChinese: return .chinese
        case .japanese: return .japanese
        case .korean: return .korean
        case .russian: return .russian
        case .portuguese: return .portuguese
        case .turkish: return .turkish
        case .italian: return .italian
        case .hindi: return .hindi
        case .dutch: return .dutch
        case .polish: return .polish
        case .ukrainian: return .ukrainian
        case .hebrew: return .hebrew
        case .thai: return .thai
        case .indonesian: return .indonesian
        case .swedish: return .swedish
        case .greek: return .greek
        case .czech: return .czech
        case .romanian: return .romanian
        default: return nil
        }
    }
}

enum QuickSelectionRouting {
    /// System-wide selection routing rule:
    /// - Persian -> English
    /// - English -> Persian
    /// - Vietnamese -> Persian
    /// - Any other detected language -> Persian
    static func resolvePair(
        for text: String,
        installed: Set<AIResponseLanguage>
    ) -> (source: AIResponseLanguage, target: AIResponseLanguage) {
        let detected = TranslationLanguageDetector.detect(
            text: text,
            installed: installed,
            fallback: .english
        )
        switch detected {
        case .persian:
            return (.persian, .english)
        case .english:
            return (.english, .persian)
        case .vietnamese:
            return (.vietnamese, .persian)
        default:
            return (detected, .persian)
        }
    }
}

enum TranslationEngineError: LocalizedError, Sendable {
    case coreLoadFailed(String)
    case translatorLoadFailed(String)
    case streamCreationFailed

    var errorDescription: String? {
        switch self {
        case .coreLoadFailed(let msg): return "Could not load translation core: \(msg)"
        case .translatorLoadFailed(let msg): return "Could not load language pair: \(msg)"
        case .streamCreationFailed: return "Could not start offline translation stream."
        }
    }
}

struct OfflineTranslationConfig: Hashable, Sendable {
    var controls: TranslationControlOptions = TranslationControlOptions()
    var beam: UInt32 = 4
    var glossary: [GlossaryTerm] = []
    var protectEntities: Bool = true
    var expandVietnameseShorthand: Bool = true
    var polishPersianTypography: Bool = true
    var pivotNonEnglishThroughEnglish: Bool = false
    var preferAppleNative: Bool = true
}

struct OfflineTranslationOutput: Sendable, Equatable {
    let translated: String
    let durationMs: Int
    let origin: TranslationOrigin
}

actor TranslationEngine {
    static let shared = TranslationEngine()

    private struct PairKey: Hashable {
        let source: AIResponseLanguage
        let target: AIResponseLanguage
    }

    private struct CacheKey: Hashable {
        let text: String
        let source: AIResponseLanguage
        let target: AIResponseLanguage
        let controlMask: UInt16
        let beam: UInt32
        let glossarySignature: String
        let protectEntities: Bool
        let expandVietnameseShorthand: Bool
        let polishPersianTypography: Bool
        let pivotNonEnglishThroughEnglish: Bool
        let preferAppleNative: Bool
    }

    private let store: TranslationModelStore
    private let maxCachedTranslators = 4
    private let maxCachedResults = 64
    private var coreHandle: OpaquePointer?
    private var translatorCache: [(key: PairKey, handle: OpaquePointer)] = []
    private var resultCache: [(key: CacheKey, translated: String, origin: TranslationOrigin)] = []

    init(store: TranslationModelStore = .shared) {
        self.store = store
    }

    deinit {
        for entry in translatorCache {
            tinytranslate_free(entry.handle)
        }
        if let coreHandle {
            tinytranslate_core_free(coreHandle)
        }
    }

    static var libraryVersion: UInt32 {
        tinytranslate_version()
    }

    func clearResultCache() {
        resultCache.removeAll()
    }

    func evictLanguage(_ language: AIResponseLanguage) {
        var remaining: [(key: PairKey, handle: OpaquePointer)] = []
        for entry in translatorCache {
            if entry.key.source == language || entry.key.target == language {
                tinytranslate_free(entry.handle)
            } else {
                remaining.append(entry)
            }
        }
        translatorCache = remaining
        resultCache.removeAll { $0.key.source == language || $0.key.target == language }
    }

    /// Backward-compatible convenience overload.
    func translate(
        text: String,
        source: AIResponseLanguage,
        target: AIResponseLanguage,
        tone: TranslationTone = .auto,
        beam: UInt32 = 4,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> (translated: String, durationMs: Int) {
        var cfg = OfflineTranslationConfig()
        cfg.controls.tone = tone
        cfg.beam = beam
        let out = try await translate(text: text, source: source, target: target, config: cfg, onPartial: onPartial)
        return (out.translated, out.durationMs)
    }

    func translate(
        text: String,
        source: AIResponseLanguage,
        target: AIResponseLanguage,
        config: OfflineTranslationConfig,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> OfflineTranslationOutput {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return OfflineTranslationOutput(translated: "", durationMs: 0, origin: .offline)
        }
        if source == target {
            return OfflineTranslationOutput(translated: trimmed, durationMs: 0, origin: .offline)
        }

        let glossarySig = config.glossary
            .map { "\($0.source)=\($0.effectiveTarget)" }
            .joined(separator: "\u{1F}")
        let cacheKey = CacheKey(
            text: trimmed,
            source: source,
            target: target,
            controlMask: config.controls.controlMask,
            beam: min(8, max(1, config.beam)),
            glossarySignature: glossarySig,
            protectEntities: config.protectEntities,
            expandVietnameseShorthand: config.expandVietnameseShorthand,
            polishPersianTypography: config.polishPersianTypography,
            pivotNonEnglishThroughEnglish: config.pivotNonEnglishThroughEnglish,
            preferAppleNative: config.preferAppleNative
        )
        if let idx = resultCache.firstIndex(where: { $0.key == cacheKey }) {
            let hit = resultCache.remove(at: idx)
            resultCache.append(hit)
            onPartial?(hit.translated)
            return OfflineTranslationOutput(translated: hit.translated, durationMs: 1, origin: hit.origin)
        }

        try Task.checkCancellation()
        let start = CFAbsoluteTimeGetCurrent()

        let normalized = TranslationTextPipeline.normalizeInput(
            trimmed,
            source: source,
            expandVietnameseShorthand: config.expandVietnameseShorthand
        )
        let masked: MaskedTranslationInput = config.protectEntities
            ? TranslationTextPipeline.maskEntities(normalized, glossary: config.glossary)
            : MaskedTranslationInput(text: normalized, linkMap: [:], emojiMap: [:])

        let clampedBeam = min(8, max(1, config.beam))

        func finalizeOutput(_ raw: String) -> String {
            var out = masked.unmask(raw)
            if target == .persian && config.polishPersianTypography {
                out = TranslationTextPipeline.polishPersianTypography(out)
            }
            return out
        }

        // 1. Optional Apple Native Translation (macOS 26+ high-fidelity for installed pairs like EN<->VI).
        // Skip Apple Native when custom tone/gender/glossary masking requires TinyTranslate's HTML/control slots.
        if config.preferAppleNative,
           config.controls.controlMask == 0,
           !masked.usesHTML,
           let appleResult = await AppleNativeTranslator.translateIfInstalled(
               text: normalized,
               source: source,
               target: target
           ) {
            try Task.checkCancellation()
            let finalText = finalizeOutput(appleResult)
            let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
            storeCache(key: cacheKey, translated: finalText, origin: .appleNative)
            onPartial?(finalText)
            return OfflineTranslationOutput(translated: finalText, durationMs: elapsedMs, origin: .appleNative)
        }

        // 2. Optional English pivot for non-English pairs (e.g. VI -> EN -> FA)
        let canPivot = config.pivotNonEnglishThroughEnglish
            && source != .english
            && target != .english
            && store.isLanguageInstalled(.english)

        let rawTranslated: String
        let origin: TranslationOrigin
        if canPivot {
            // Hop 1: source -> English (neutral control mask, preserves HTML masks)
            let midEnglish = try runTinyTranslate(
                input: masked.text,
                isHTML: masked.usesHTML,
                source: source,
                target: .english,
                beam: clampedBeam,
                controlMask: 0,
                onPartial: nil
            )
            try Task.checkCancellation()
            // Hop 2: English -> target (with user's full control mask + live streaming!)
            rawTranslated = try runTinyTranslate(
                input: midEnglish,
                isHTML: masked.usesHTML,
                source: .english,
                target: target,
                beam: clampedBeam,
                controlMask: config.controls.controlMask
            ) { partial in
                onPartial?(masked.unmask(partial))
            }
            origin = .offlinePivot
        } else {
            rawTranslated = try runTinyTranslate(
                input: masked.text,
                isHTML: masked.usesHTML,
                source: source,
                target: target,
                beam: clampedBeam,
                controlMask: config.controls.controlMask
            ) { partial in
                onPartial?(masked.unmask(partial))
            }
            origin = .offline
        }

        try Task.checkCancellation()
        let finalText = finalizeOutput(rawTranslated)
        let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
        storeCache(key: cacheKey, translated: finalText, origin: origin)
        onPartial?(finalText)
        return OfflineTranslationOutput(translated: finalText, durationMs: elapsedMs, origin: origin)
    }

    private func runTinyTranslate(
        input: String,
        isHTML: Bool,
        source: AIResponseLanguage,
        target: AIResponseLanguage,
        beam: UInt32,
        controlMask: UInt16,
        onPartial: (@Sendable (String) -> Void)?
    ) throws -> String {
        let translator = try loadTranslator(source: source, target: target)
        try Task.checkCancellation()

        let utf8 = Array(input.utf8)
        let htmlFlag: Int32 = isHTML ? 1 : 0
        let stream: OpaquePointer? = utf8.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return nil }
            return base.withMemoryRebound(to: CChar.self, capacity: buf.count) { cptr in
                tinytranslate_stream_new(translator, cptr, buf.count, htmlFlag, beam, controlMask)
            }
        }
        guard let stream else {
            throw TranslationEngineError.streamCreationFailed
        }
        defer { tinytranslate_stream_free(stream) }

        var latest = ""
        var stepCount = 0
        while let nextPtr = tinytranslate_stream_next(stream) {
            if Task.isCancelled {
                throw CancellationError()
            }
            let current = String(cString: nextPtr)
            if current != latest {
                latest = current
                stepCount += 1
                if stepCount == 1 || stepCount % 2 == 0 {
                    onPartial?(current)
                }
            }
        }
        return latest
    }

    private func storeCache(key: CacheKey, translated: String, origin: TranslationOrigin) {
        if resultCache.count >= maxCachedResults {
            resultCache.removeFirst()
        }
        resultCache.append((key: key, translated: translated, origin: origin))
    }

    private func loadTranslator(
        source: AIResponseLanguage,
        target: AIResponseLanguage
    ) throws -> OpaquePointer {
        let key = PairKey(source: source, target: target)
        if let idx = translatorCache.firstIndex(where: { $0.key == key }) {
            let entry = translatorCache.remove(at: idx)
            translatorCache.append(entry)
            return entry.handle
        }

        let paths = try store.preparePackPaths(source: source, target: target)
        let core = try ensureCore(at: paths.core)

        var errBuf = [CChar](repeating: 0, count: 512)
        let handle = tinytranslate_load_file(
            core,
            paths.sourceLang.path,
            paths.sourceIn.path,
            paths.targetLang.path,
            paths.targetOut.path,
            &errBuf,
            errBuf.count
        )
        guard let handle else {
            let msg = String(cString: errBuf)
            throw TranslationEngineError.translatorLoadFailed(msg.isEmpty ? "Unknown loader error" : msg)
        }

        let threads = UInt32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
        tinytranslate_set_threads(handle, threads)

        if translatorCache.count >= maxCachedTranslators {
            let oldest = translatorCache.removeFirst()
            tinytranslate_free(oldest.handle)
        }
        translatorCache.append((key: key, handle: handle))
        return handle
    }

    private func ensureCore(at url: URL) throws -> OpaquePointer {
        if let coreHandle { return coreHandle }
        var errBuf = [CChar](repeating: 0, count: 512)
        guard let handle = tinytranslate_core_load_file(url.path, &errBuf, errBuf.count) else {
            let msg = String(cString: errBuf)
            throw TranslationEngineError.coreLoadFailed(msg.isEmpty ? "Unknown core error" : msg)
        }
        coreHandle = handle
        return handle
    }
}
