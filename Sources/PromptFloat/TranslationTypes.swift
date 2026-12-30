import AppKit
import Foundation

enum TranslationEngineMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case offline
    case hybrid
    case aiOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .offline: return "Offline"
        case .hybrid: return "Hybrid"
        case .aiOnly: return "AI Only"
        }
    }

    var shortTitle: String {
        switch self {
        case .offline: return "Offline"
        case .hybrid: return "Hybrid"
        case .aiOnly: return "AI"
        }
    }

    var subtitle: String {
        switch self {
        case .offline: return "Instant on-device TinyTranslate & Apple engine"
        case .hybrid: return "Instant offline preview, then streaming AI upgrade"
        case .aiOnly: return "Direct streaming AI translation with context"
        }
    }
}

enum TranslationStylePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case natural
    case chat
    case business
    case technical
    case literal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: return "Natural"
        case .chat: return "Chat"
        case .business: return "Business"
        case .technical: return "Technical"
        case .literal: return "Literal"
        }
    }

    var promptGuidance: String {
        switch self {
        case .natural:
            return "Produce natural, idiomatic phrasing that reads as if originally written by a native speaker while preserving every detail of meaning."
        case .chat:
            return "Keep the phrasing crisp, conversational, and direct—matching workplace chat (Slack, Zalo, Telegram) without sounding stiff or verbose."
        case .business:
            return "Use polished, clear, courteous business phrasing appropriate for client messages, emails, and executive summaries."
        case .technical:
            return "Use accurate software, engineering, and domain terminology. Keep code identifiers, API names, error strings, flags, and file paths untouched."
        case .literal:
            return "Stay closely faithful to the source wording and structure; avoid paraphrasing or omitting nuance."
        }
    }
}

enum TranslationGender: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case male
    case female

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .male: return "Male"
        case .female: return "Female"
        }
    }
}

struct TranslationRegionalVariant: Identifiable, Hashable, Sendable {
    let id: UInt16
    let code: String
    let label: String

    static func variants(for language: AIResponseLanguage) -> [TranslationRegionalVariant] {
        switch language {
        case .english:
            return [
                .init(id: 0, code: "en-US", label: "US English"),
                .init(id: 1, code: "en-GB", label: "UK English"),
                .init(id: 2, code: "en-AU", label: "Australian"),
                .init(id: 3, code: "en-CA", label: "Canadian")
            ]
        case .spanish:
            return [
                .init(id: 0, code: "es-419", label: "Latin America"),
                .init(id: 1, code: "es-ES", label: "Spain"),
                .init(id: 2, code: "es-AR", label: "Argentina")
            ]
        case .chinese:
            return [
                .init(id: 0, code: "zh-Hans", label: "Simplified"),
                .init(id: 1, code: "zh-Hant", label: "Traditional (TW)"),
                .init(id: 2, code: "zh-HK", label: "Hong Kong")
            ]
        case .arabic:
            return [
                .init(id: 0, code: "ar-MSA", label: "Modern Standard"),
                .init(id: 1, code: "ar-EG", label: "Egyptian"),
                .init(id: 2, code: "ar-LEV", label: "Levantine"),
                .init(id: 3, code: "ar-GLF", label: "Gulf")
            ]
        case .portuguese:
            return [
                .init(id: 0, code: "pt-BR", label: "Brazil"),
                .init(id: 1, code: "pt-PT", label: "Portugal")
            ]
        case .french:
            return [
                .init(id: 0, code: "fr-FR", label: "France"),
                .init(id: 1, code: "fr-CA", label: "Canada")
            ]
        case .german:
            return [
                .init(id: 0, code: "de-DE", label: "Germany"),
                .init(id: 1, code: "de-AT", label: "Austria"),
                .init(id: 2, code: "de-CH", label: "Switzerland")
            ]
        default:
            return []
        }
    }
}

struct TranslationControlOptions: Equatable, Hashable, Sendable {
    var tone: TranslationTone = .auto
    var pluralYou: Bool = false
    var speakerGender: TranslationGender = .auto
    var addresseeGender: TranslationGender = .auto
    var variantID: UInt16 = 0

    /// Exact 10-bit `TINYTRANSLATE_CTRL_*` bitmask matching `tinytranslate.h`.
    var controlMask: UInt16 {
        var mask = tone.controlMask
        if speakerGender == .female { mask |= (1 << 0) }
        if pluralYou { mask |= (1 << 3) }
        if addresseeGender == .female { mask |= (1 << 4) }
        if speakerGender == .male { mask |= (1 << 5) }
        if addresseeGender == .male { mask |= (1 << 6) }
        if variantID > 0 { mask |= ((variantID & 7) << 7) }
        return mask
    }
}

struct GlossaryTerm: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var source: String
    var target: String
    var keepAsIs: Bool

    init(id: UUID = UUID(), source: String, target: String = "", keepAsIs: Bool = true) {
        self.id = id
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        self.target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        self.keepAsIs = keepAsIs || self.target.isEmpty
    }

    var effectiveTarget: String {
        keepAsIs || target.isEmpty ? source : target
    }
}

enum TranslationOrigin: Equatable, Sendable {
    case offline
    case offlinePivot
    case appleNative
    case ai(provider: AIProvider, model: String)

    var badgeTitle: String {
        switch self {
        case .offline: return "Offline"
        case .offlinePivot: return "Offline · Pivot"
        case .appleNative: return "Apple"
        case .ai(let provider, _): return "AI · \(provider.title)"
        }
    }

    var isAI: Bool {
        if case .ai = self { return true }
        return false
    }
}

struct TranslationAlternative: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let text: String

    init(label: String, text: String) {
        self.id = "\(label)::\(text)"
        self.label = label
        self.text = text
    }
}

struct TranslationEnrichment: Equatable, Sendable {
    let alternatives: [TranslationAlternative]
    let nuanceNote: String?
}

enum AppContextCategory: String, Sendable, Equatable {
    case chat
    case code
    case email
    case browser
    case document
    case general

    var promptLabel: String {
        switch self {
        case .chat: return "workplace chat / messaging"
        case .code: return "software development / IDE / terminal"
        case .email: return "email correspondence"
        case .browser: return "web content / product UI"
        case .document: return "document / notes"
        case .general: return "general desktop text"
        }
    }
}

struct FrontmostAppContext: Equatable, Sendable {
    let appName: String
    let bundleIdentifier: String
    let category: AppContextCategory

    @MainActor
    static func captureCurrent() -> FrontmostAppContext? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let bundleID = (app.bundleIdentifier ?? "").lowercased()
        let name = app.localizedName ?? "App"
        if bundleID == Bundle.main.bundleIdentifier?.lowercased() {
            return nil
        }
        return FrontmostAppContext(
            appName: name,
            bundleIdentifier: bundleID,
            category: classify(bundleID: bundleID, appName: name)
        )
    }

    static func classify(bundleID: String, appName: String) -> AppContextCategory {
        let key = "\(bundleID) \(appName)".lowercased()
        let chatTokens = ["zalo", "slack", "telegram", "whatsapp", "discord", "messages", "mobilesms", "ichat", "teams", "signal", "messenger", "wechat", "line", "viber", "element", "matrix"]
        if chatTokens.contains(where: { key.contains($0) }) { return .chat }

        let codeTokens = ["vscode", "cursor", "xcode", "terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "jetbrains", "intellij", "zed", "opencode", "sublime", "github"]
        if codeTokens.contains(where: { key.contains($0) }) { return .code }

        let emailTokens = ["mail", "outlook", "spark", "mimestream", "superhuman", "thunderbird", "airmail"]
        if emailTokens.contains(where: { key.contains($0) }) { return .email }

        let docTokens = ["notes", "notion", "obsidian", "pages", "word", "docs", "craft", "bear", "preview", "acrobat", "pdf", "figma", "linear"]
        if docTokens.contains(where: { key.contains($0) }) { return .document }

        let browserTokens = ["safari", "chrome", "firefox", "arc", "brave", "edge", "opera", "vivaldi", "dia", "zen"]
        if browserTokens.contains(where: { key.contains($0) }) { return .browser }

        return .general
    }
}
