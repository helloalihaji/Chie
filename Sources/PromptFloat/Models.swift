import Foundation

enum AppMode: String, Codable, Sendable, Equatable {
    case translate
    case ask
}

struct ImageAttachment: Identifiable, Equatable {
    let id: UUID
    let data: Data
    let filename: String

    init(id: UUID = UUID(), data: Data, filename: String = "Pasted image.png") {
        self.id = id
        self.data = data
        self.filename = filename
    }
}

enum ChatRole: Equatable, Sendable {
    case user
    case assistant
}

struct ChatMessage: Identifiable {
    let id: UUID
    let role: ChatRole
    let text: String
    let attachments: [ImageAttachment]
    let provider: AIProvider?

    init(
        id: UUID = UUID(),
        role: ChatRole,
        text: String,
        attachments: [ImageAttachment] = [],
        provider: AIProvider? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.attachments = attachments
        self.provider = provider
    }
}

struct ModelOption: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
}

enum AIResponseLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case english
    case persian
    case vietnamese
    case spanish
    case french
    case german
    case arabic
    case chinese
    case japanese
    case korean
    case russian
    case portuguese
    case turkish
    case italian
    case hindi
    case dutch
    case polish
    case ukrainian
    case hebrew
    case thai
    case indonesian
    case swedish
    case greek
    case czech
    case romanian

    var id: String { rawValue }

    var code: String {
        switch self {
        case .english: return "EN"
        case .persian: return "FA"
        case .vietnamese: return "VI"
        case .spanish: return "ES"
        case .french: return "FR"
        case .german: return "DE"
        case .arabic: return "AR"
        case .chinese: return "ZH"
        case .japanese: return "JA"
        case .korean: return "KO"
        case .russian: return "RU"
        case .portuguese: return "PT"
        case .turkish: return "TR"
        case .italian: return "IT"
        case .hindi: return "HI"
        case .dutch: return "NL"
        case .polish: return "PL"
        case .ukrainian: return "UK"
        case .hebrew: return "HE"
        case .thai: return "TH"
        case .indonesian: return "ID"
        case .swedish: return "SV"
        case .greek: return "EL"
        case .czech: return "CS"
        case .romanian: return "RO"
        }
    }

    var name: String {
        switch self {
        case .english: return "English"
        case .persian: return "Persian"
        case .vietnamese: return "Vietnamese"
        case .spanish: return "Spanish"
        case .french: return "French"
        case .german: return "German"
        case .arabic: return "Arabic"
        case .chinese: return "Chinese"
        case .japanese: return "Japanese"
        case .korean: return "Korean"
        case .russian: return "Russian"
        case .portuguese: return "Portuguese"
        case .turkish: return "Turkish"
        case .italian: return "Italian"
        case .hindi: return "Hindi"
        case .dutch: return "Dutch"
        case .polish: return "Polish"
        case .ukrainian: return "Ukrainian"
        case .hebrew: return "Hebrew"
        case .thai: return "Thai"
        case .indonesian: return "Indonesian"
        case .swedish: return "Swedish"
        case .greek: return "Greek"
        case .czech: return "Czech"
        case .romanian: return "Romanian"
        }
    }

    var instructionName: String {
        switch self {
        case .persian: return "Persian (Farsi)"
        case .chinese: return "Simplified Chinese"
        default: return name
        }
    }

    var outputInstruction: String {
        "Write the entire final user-facing response in \(instructionName). Preserve code, identifiers, URLs, product names, and other tokens that should not be translated."
    }

    /// ISO 639-1 code matching TinyTranslate's `.ttpack` filenames.
    var isoCode: String {
        switch self {
        case .english: return "en"
        case .persian: return "fa"
        case .vietnamese: return "vi"
        case .spanish: return "es"
        case .french: return "fr"
        case .german: return "de"
        case .arabic: return "ar"
        case .chinese: return "zh"
        case .japanese: return "ja"
        case .korean: return "ko"
        case .russian: return "ru"
        case .portuguese: return "pt"
        case .turkish: return "tr"
        case .italian: return "it"
        case .hindi: return "hi"
        case .dutch: return "nl"
        case .polish: return "pl"
        case .ukrainian: return "uk"
        case .hebrew: return "he"
        case .thai: return "th"
        case .indonesian: return "id"
        case .swedish: return "sv"
        case .greek: return "el"
        case .czech: return "cs"
        case .romanian: return "ro"
        }
    }

    var nativeName: String {
        switch self {
        case .english: return "English"
        case .persian: return "فارسی"
        case .vietnamese: return "Tiếng Việt"
        case .spanish: return "Español"
        case .french: return "Français"
        case .german: return "Deutsch"
        case .arabic: return "العربية"
        case .chinese: return "中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .russian: return "Русский"
        case .portuguese: return "Português"
        case .turkish: return "Türkçe"
        case .italian: return "Italiano"
        case .hindi: return "हिन्दी"
        case .dutch: return "Nederlands"
        case .polish: return "Polski"
        case .ukrainian: return "Українська"
        case .hebrew: return "עברית"
        case .thai: return "ไทย"
        case .indonesian: return "Bahasa Indonesia"
        case .swedish: return "Svenska"
        case .greek: return "Ελληνικά"
        case .czech: return "Čeština"
        case .romanian: return "Română"
        }
    }

    var isRTL: Bool {
        self == .persian || self == .arabic || self == .hebrew
    }

    /// Languages whose TinyTranslate packs are bundled with Hover.app.
    var isBundledOfflineTranslation: Bool {
        self == .english || self == .persian || self == .vietnamese
    }

    static func fromISOCode(_ iso: String) -> AIResponseLanguage? {
        allCases.first { $0.isoCode == iso.lowercased() }
    }
}

enum TranslationTone: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case casual
    case formal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .casual: return "Casual"
        case .formal: return "Formal"
        }
    }

    /// Matches `TINYTRANSLATE_CTRL_*` bitmask in `tinytranslate.h`.
    var controlMask: UInt16 {
        switch self {
        case .auto: return 0
        case .casual: return 1 << 1   // TINYTRANSLATE_CTRL_INFORMAL
        case .formal: return 1 << 2   // TINYTRANSLATE_CTRL_FORMAL
        }
    }
}

enum TranslationSourceSelection: Equatable, Hashable, Sendable {
    case auto
    case language(AIResponseLanguage)

    var storageValue: String {
        switch self {
        case .auto: return "auto"
        case .language(let lang): return lang.rawValue
        }
    }

    init(storageValue: String?) {
        guard let storageValue, storageValue != "auto",
              let lang = AIResponseLanguage(rawValue: storageValue) else {
            self = .auto
            return
        }
        self = .language(lang)
    }
}

struct TranslationResult: Sendable, Equatable {
    let sourceText: String
    let translatedText: String
    let sourceLanguage: AIResponseLanguage?
    let targetLanguage: AIResponseLanguage?
    let tone: TranslationTone
    let isStreaming: Bool
    let durationMs: Int?
    let missingLanguages: [AIResponseLanguage]
    let errorMessage: String?
    var origin: TranslationOrigin = .offline
    var isRefiningWithAI: Bool = false
    var enrichment: TranslationEnrichment? = nil
    var isLoadingEnrichment: Bool = false
    var backTranslation: String? = nil
    var isLoadingBackTranslation: Bool = false
    var dictionaryEntry: DictionaryEntry? = nil
    var appContext: FrontmostAppContext? = nil

    static let empty = TranslationResult(
        sourceText: "",
        translatedText: "",
        sourceLanguage: nil,
        targetLanguage: nil,
        tone: .auto,
        isStreaming: false,
        durationMs: nil,
        missingLanguages: [],
        errorMessage: nil
    )
}

enum AIProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case openAI
    case anthropic
    case groq
    case gemini
    case local

    var id: String { rawValue }

    var requiresAPIKey: Bool {
        self != .local
    }

    var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Claude"
        case .groq: return "Groq"
        case .gemini: return "Gemini"
        case .local: return "Local"
        }
    }

    var companyName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .groq: return "Groq"
        case .gemini: return "Gemini (Wetek)"
        case .local: return "Ollama / LM Studio"
        }
    }

    var symbol: String {
        switch self {
        case .openAI: return "circle.hexagongrid"
        case .anthropic: return "brain.head.profile"
        case .groq: return "bolt.fill"
        case .gemini: return "diamond.fill"
        case .local: return "desktopcomputer"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .openAI: return "sk-…"
        case .anthropic: return "sk-ant-…"
        case .groq: return "gsk_…"
        case .gemini: return "gp_…"
        case .local: return "Optional (local server)"
        }
    }

    var endpointHost: String {
        switch self {
        case .openAI: return "api.openai.com"
        case .anthropic: return "api.anthropic.com"
        case .groq: return "api.groq.com"
        case .gemini:
            if let custom = UserDefaults.standard.string(forKey: "geminiBaseURL"), let host = URL(string: custom)?.host {
                return host
            }
            return "generativelanguage.googleapis.com"
        case .local: return "localhost:11434"
        }
    }

    var models: [ModelOption] {
        switch self {
        case .openAI:
            return [
                ModelOption(id: "gpt-5.6-sol", title: "GPT-5.6 Sol", detail: "Highest capability"),
                ModelOption(id: "gpt-5.6-terra", title: "GPT-5.6 Terra", detail: "Balanced speed and quality"),
                ModelOption(id: "gpt-5.6-luna", title: "GPT-5.6 Luna", detail: "Fast and efficient")
            ]
        case .anthropic:
            return [
                ModelOption(id: "claude-sonnet-5", title: "Claude Sonnet 5", detail: "Balanced speed and intelligence"),
                ModelOption(id: "claude-opus-5", title: "Claude Opus 5", detail: "Complex, quality-first work"),
                ModelOption(id: "claude-haiku-4-5", title: "Claude Haiku 4.5", detail: "Fastest Claude model")
            ]
        case .groq:
            return [
                ModelOption(id: "qwen/qwen3.6-27b", title: "Qwen 3.6 27B", detail: "Fast text and image understanding"),
                ModelOption(id: "openai/gpt-oss-120b", title: "GPT-OSS 120B", detail: "Strong text reasoning"),
                ModelOption(id: "openai/gpt-oss-20b", title: "GPT-OSS 20B", detail: "Fast, efficient text generation")
            ]
        case .gemini:
            return [
                ModelOption(id: "gemini-2.5-flash", title: "Gemini 2.5 Flash", detail: "Fast multimodal responses through Wetek"),
                ModelOption(id: "gemini-2.5-pro", title: "Gemini 2.5 Pro", detail: "Deep reasoning and complex tasks"),
                ModelOption(id: "gemini-3-flash-preview", title: "Gemini 3 Flash", detail: "Next-generation fast multimodal responses"),
                ModelOption(id: "gemini-3.1-pro-preview", title: "Gemini 3.1 Pro", detail: "Highest capability Gemini reasoning model")
            ]
        case .local:
            return [
                ModelOption(id: "hy-mt3:1.8b", title: "Hy-MT3 1.8B", detail: "Fast dedicated local translation model"),
                ModelOption(id: "hy-mt3:7b", title: "Hy-MT3 7B", detail: "Pro local translation quality (Apple Silicon)"),
                ModelOption(id: "translategemma:4b", title: "TranslateGemma 4B", detail: "Strong multilingual local translation"),
                ModelOption(id: "qwen3.5:4b", title: "Qwen 3.5 4B", detail: "Strong Persian & Vietnamese local model"),
                ModelOption(id: "gemma4:e4b", title: "Gemma 4 E4B", detail: "Balanced local multimodal model")
            ]
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-5.6-terra"
        case .anthropic: return "claude-sonnet-5"
        case .groq: return "qwen/qwen3.6-27b"
        case .gemini: return "gemini-2.5-flash"
        case .local: return "hy-mt3:1.8b"
        }
    }

    func supportsImages(model: String) -> Bool {
        switch self {
        case .openAI, .anthropic, .gemini:
            return true
        case .groq:
            return model == "qwen/qwen3.6-27b"
        case .local:
            return model.lowercased().contains("gemma4") || model.lowercased().contains("vl") || model.lowercased().contains("vision")
        }
    }
}
