import Foundation
#if canImport(Translation)
import Translation
#endif

/// Optional native on-device translator powered by Apple's `Translation` framework on macOS 26+.
/// Automatically skips unsupported pairs (e.g. Persian) and falls back cleanly to TinyTranslate.
enum AppleNativeTranslator {
    static var isSupportedOnCurrentOS: Bool {
        #if canImport(Translation)
        if #available(macOS 26.0, *) {
            return true
        }
        #endif
        return false
    }

    static func translateIfInstalled(
        text: String,
        source: AIResponseLanguage,
        target: AIResponseLanguage
    ) async -> String? {
        #if canImport(Translation)
        guard source != target else { return text }
        // Apple Translation does not support Persian; short-circuit immediately without framework calls.
        guard source != .persian, target != .persian else { return nil }

        if #available(macOS 26.4, *) {
            let srcLang = Locale.Language(identifier: source.isoCode)
            let tgtLang = Locale.Language(identifier: target.isoCode)
            let availability = LanguageAvailability(preferredStrategy: .highFidelity)
            let status = await availability.status(from: srcLang, to: tgtLang)
            guard status == .installed else { return nil }
            let session = TranslationSession(
                installedSource: srcLang,
                target: tgtLang,
                preferredStrategy: .highFidelity
            )
            if let response = try? await session.translate(text) {
                let out = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                return out.isEmpty ? nil : out
            }
            return nil
        } else if #available(macOS 26.0, *) {
            let srcLang = Locale.Language(identifier: source.isoCode)
            let tgtLang = Locale.Language(identifier: target.isoCode)
            let availability = LanguageAvailability()
            let status = await availability.status(from: srcLang, to: tgtLang)
            guard status == .installed else { return nil }
            let session = TranslationSession(installedSource: srcLang, target: tgtLang)
            if let response = try? await session.translate(text) {
                let out = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                return out.isEmpty ? nil : out
            }
            return nil
        }
        #endif
        return nil
    }
}
