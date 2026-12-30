import AppKit
import Foundation
import ImageIO
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    enum DefaultsKey {
        static let mode = "appMode"
        static let translateSource = "translateSource"
        static let translateTarget = "translateTarget"
        static let translateAlternateTarget = "translateAlternateTarget"
        static let translateTone = "translateTone"
        static let translationEngineMode = "translationEngineMode"
        static let translationStylePreset = "translationStylePreset"
        static let translationBeamQuality = "translationBeamQuality"
        static let translationPluralYou = "translationPluralYou"
        static let translationSpeakerGender = "translationSpeakerGender"
        static let translationAddresseeGender = "translationAddresseeGender"
        static let translationRegionalVariants = "translationRegionalVariants"
        static let translationGlossary = "translationGlossary"
        static let translationProtectEntities = "translationProtectEntities"
        static let translationExpandVietnameseShorthand = "translationExpandVietnameseShorthand"
        static let translationPolishPersianTypography = "translationPolishPersianTypography"
        static let translationPivotNonEnglish = "translationPivotNonEnglish"
        static let translationUseAppleNative = "translationUseAppleNative"
        static let translationShowDictionary = "translationShowDictionary"
        static let translationAIProvider = "translationAIProvider"
        static let translationAIModel = "translationAIModel"
        static let localServerURL = "localServerURL"
        static let localCustomModel = "localCustomModel"
        static let optionHoldTranslateEnabled = "optionHoldTranslateEnabled"
        static let optionHoldTone = "optionHoldTone"
        static let model = "selectedModel"
        static let provider = "selectedProvider"
        static let responseLanguages = "responseLanguages"
        static let activeResponseLanguage = "activeResponseLanguage"
    }

    static let askSystemPrompt = "Answer the user's request clearly and directly. Preserve important nuance and state uncertainty when needed."

    @Published var mode: AppMode
    @Published var optionHoldTranslateEnabled: Bool
    @Published var optionHoldTone: TranslationTone
    @Published var translateSource: TranslationSourceSelection
    @Published var translateTarget: AIResponseLanguage
    @Published var translateTone: TranslationTone
    @Published var translationEngineMode: TranslationEngineMode
    @Published var translationStylePreset: TranslationStylePreset
    @Published var translationBeamQuality: UInt32
    @Published var translationPluralYou: Bool
    @Published var translationSpeakerGender: TranslationGender
    @Published var translationAddresseeGender: TranslationGender
    @Published var translationRegionalVariants: [String: UInt16]
    @Published var translationGlossary: [GlossaryTerm]
    @Published var translationProtectEntities: Bool
    @Published var translationExpandVietnameseShorthand: Bool
    @Published var translationPolishPersianTypography: Bool
    @Published var translationPivotNonEnglish: Bool
    @Published var translationUseAppleNative: Bool
    @Published var translationShowDictionary: Bool
    @Published var translationAIProvider: AIProvider?
    @Published var translationAIModel: String?
    @Published var localServerURL: String
    @Published var localCustomModel: String
    @Published var discoveredLocalModels: [String] = []
    @Published var isDiscoveringLocalModels = false
    @Published var localDiscoveryError: String?
    @Published var translationImageAttachment: ImageAttachment?
    @Published var translationResult: TranslationResult = .empty
    @Published var installedTranslationLanguages: Set<AIResponseLanguage>
    @Published var downloadingTranslationLanguages: [AIResponseLanguage: Double] = [:]
    @Published var translationDownloadErrors: [AIResponseLanguage: String] = [:]

    @Published var provider: AIProvider
    @Published var model: String
    @Published var input = "" {
        didSet {
            if mode == .translate {
                scheduleTranslation(for: input, immediate: false)
            }
        }
    }
    @Published var attachments: [ImageAttachment] = []
    @Published var messages: [ChatMessage] = []
    @Published var output = ""
    @Published var isSending = false
    @Published var errorMessage: String?
    @Published private(set) var configuredProviders: Set<AIProvider>
    @Published private(set) var responseLanguages: [AIResponseLanguage]
    @Published private(set) var activeResponseLanguageID: String?

    let defaults: UserDefaults
    let client: AIClient
    let aiTranslationService: AITranslationService
    let translationEngine: TranslationEngine
    let translationModelStore: TranslationModelStore
    let dictionaryEngine: DictionaryEngine
    private let apiKeyReader: (AIProvider) -> String
    private let apiKeyWriter: (String, AIProvider) throws -> Void

    private var conversationID = UUID()
    private var activeRequestID: UUID?
    private var activeResponseTask: Task<String, Error>?
    var translationTask: Task<Void, Never>?
    var enrichmentTask: Task<Void, Never>?
    var backTranslationTask: Task<Void, Never>?
    var translationDownloadTasks: [AIResponseLanguage: Task<Void, Never>] = [:]
    var translateAlternateTarget: AIResponseLanguage

    init(
        defaults: UserDefaults = .standard,
        client: AIClient = AIClient(),
        translationEngine: TranslationEngine = .shared,
        translationModelStore: TranslationModelStore = .shared,
        dictionaryEngine: DictionaryEngine = .shared,
        apiKeyReader: @escaping (AIProvider) -> String = { KeychainStore.readAPIKey(for: $0) },
        apiKeyWriter: @escaping (String, AIProvider) throws -> Void = { try KeychainStore.saveAPIKey($0, for: $1) }
    ) {
        self.defaults = defaults
        self.client = client
        self.aiTranslationService = AITranslationService(client: client)
        self.translationEngine = translationEngine
        self.translationModelStore = translationModelStore
        self.dictionaryEngine = dictionaryEngine
        self.apiKeyReader = apiKeyReader
        self.apiKeyWriter = apiKeyWriter

        mode = defaults.string(forKey: DefaultsKey.mode).flatMap(AppMode.init(rawValue:)) ?? .translate
        optionHoldTranslateEnabled = defaults.object(forKey: DefaultsKey.optionHoldTranslateEnabled) as? Bool ?? true
        optionHoldTone = defaults.string(forKey: DefaultsKey.optionHoldTone).flatMap(TranslationTone.init(rawValue:)) ?? .casual

        translateSource = TranslationSourceSelection(storageValue: defaults.string(forKey: DefaultsKey.translateSource))
        let savedTarget = defaults.string(forKey: DefaultsKey.translateTarget).flatMap(AIResponseLanguage.init(rawValue:)) ?? .persian
        translateTarget = savedTarget
        let savedAlt = defaults.string(forKey: DefaultsKey.translateAlternateTarget).flatMap(AIResponseLanguage.init(rawValue:))
        translateAlternateTarget = (savedAlt != nil && savedAlt != savedTarget)
            ? savedAlt!
            : (savedTarget == .english ? .persian : .english)
        translateTone = defaults.string(forKey: DefaultsKey.translateTone).flatMap(TranslationTone.init(rawValue:)) ?? .auto

        translationEngineMode = defaults.string(forKey: DefaultsKey.translationEngineMode)
            .flatMap(TranslationEngineMode.init(rawValue:)) ?? .offline
        translationStylePreset = defaults.string(forKey: DefaultsKey.translationStylePreset)
            .flatMap(TranslationStylePreset.init(rawValue:)) ?? .natural
        let savedBeam = defaults.integer(forKey: DefaultsKey.translationBeamQuality)
        translationBeamQuality = [4, 6, 8].contains(savedBeam) ? UInt32(savedBeam) : 6
        translationPluralYou = defaults.object(forKey: DefaultsKey.translationPluralYou) as? Bool ?? false
        translationSpeakerGender = defaults.string(forKey: DefaultsKey.translationSpeakerGender)
            .flatMap(TranslationGender.init(rawValue:)) ?? .auto
        translationAddresseeGender = defaults.string(forKey: DefaultsKey.translationAddresseeGender)
            .flatMap(TranslationGender.init(rawValue:)) ?? .auto
        if let rawVariants = defaults.dictionary(forKey: DefaultsKey.translationRegionalVariants) as? [String: Int] {
            translationRegionalVariants = rawVariants.mapValues { UInt16(max(0, min(7, $0))) }
        } else {
            translationRegionalVariants = [:]
        }
        if let glossaryData = defaults.data(forKey: DefaultsKey.translationGlossary),
           let decoded = try? JSONDecoder().decode([GlossaryTerm].self, from: glossaryData) {
            translationGlossary = decoded
        } else {
            translationGlossary = []
        }
        translationProtectEntities = defaults.object(forKey: DefaultsKey.translationProtectEntities) as? Bool ?? true
        translationExpandVietnameseShorthand = defaults.object(forKey: DefaultsKey.translationExpandVietnameseShorthand) as? Bool ?? true
        translationPolishPersianTypography = defaults.object(forKey: DefaultsKey.translationPolishPersianTypography) as? Bool ?? true
        translationPivotNonEnglish = defaults.object(forKey: DefaultsKey.translationPivotNonEnglish) as? Bool ?? false
        translationUseAppleNative = defaults.object(forKey: DefaultsKey.translationUseAppleNative) as? Bool ?? true
        translationShowDictionary = defaults.object(forKey: DefaultsKey.translationShowDictionary) as? Bool ?? true
        translationAIProvider = defaults.string(forKey: DefaultsKey.translationAIProvider)
            .flatMap(AIProvider.init(rawValue:))
        translationAIModel = defaults.string(forKey: DefaultsKey.translationAIModel)
        localServerURL = defaults.string(forKey: DefaultsKey.localServerURL) ?? AIClient.defaultLocalBaseURL
        localCustomModel = defaults.string(forKey: DefaultsKey.localCustomModel) ?? ""

        installedTranslationLanguages = translationModelStore.installedLanguages()

        let loadedProvider = defaults.string(forKey: DefaultsKey.provider).flatMap(AIProvider.init(rawValue:)) ?? .openAI
        provider = loadedProvider
        let providerModel = defaults.string(forKey: Self.modelKey(for: loadedProvider))
            ?? (loadedProvider == .openAI ? defaults.string(forKey: DefaultsKey.model) : nil)
        if loadedProvider == .local, let providerModel, !providerModel.isEmpty {
            model = providerModel
        } else {
            model = loadedProvider.models.contains(where: { $0.id == providerModel })
                ? providerModel!
                : loadedProvider.defaultModel
        }

        let savedLanguageIDs = Set(defaults.stringArray(forKey: DefaultsKey.responseLanguages) ?? [])
        let loadedResponseLanguages = AIResponseLanguage.allCases.filter { savedLanguageIDs.contains($0.rawValue) }
        responseLanguages = loadedResponseLanguages
        let savedActiveLanguageID = defaults.string(forKey: DefaultsKey.activeResponseLanguage)
        activeResponseLanguageID = loadedResponseLanguages.contains(where: { $0.id == savedActiveLanguageID })
            ? savedActiveLanguageID
            : loadedResponseLanguages.first?.id

        configuredProviders = Set(
            AIProvider.allCases.filter { !$0.requiresAPIKey || !apiKeyReader($0).isEmpty }
        )
    }

    var isTranslateMode: Bool { mode == .translate }
    var isAskMode: Bool { mode == .ask }

    var canSend: Bool {
        mode == .ask && !isSending && (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
    }

    var hasAPIKey: Bool {
        !provider.requiresAPIKey || configuredProviders.contains(provider)
    }

    var activeResponseLanguage: AIResponseLanguage? {
        guard let activeResponseLanguageID else { return nil }
        return responseLanguages.first { $0.id == activeResponseLanguageID }
    }

    func setMode(_ newMode: AppMode) {
        guard mode != newMode else { return }
        mode = newMode
        defaults.set(newMode.rawValue, forKey: DefaultsKey.mode)
        if newMode == .translate && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleTranslation(for: input, immediate: true)
        }
    }

    func setOptionHoldTranslateEnabled(_ enabled: Bool) {
        optionHoldTranslateEnabled = enabled
        defaults.set(enabled, forKey: DefaultsKey.optionHoldTranslateEnabled)
    }

    func setOptionHoldTone(_ tone: TranslationTone) {
        optionHoldTone = tone
        defaults.set(tone.rawValue, forKey: DefaultsKey.optionHoldTone)
    }

    func setModel(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if provider == .local {
            model = trimmed
            defaults.set(trimmed, forKey: Self.modelKey(for: provider))
            return
        }
        guard provider.models.contains(where: { $0.id == trimmed }) else { return }
        model = trimmed
        defaults.set(trimmed, forKey: Self.modelKey(for: provider))
    }

    func setProvider(_ value: AIProvider) {
        provider = value
        defaults.set(value.rawValue, forKey: DefaultsKey.provider)
        let savedModel = defaults.string(forKey: Self.modelKey(for: value))
        if value == .local {
            let candidate = (savedModel?.isEmpty == false ? savedModel! : (localCustomModel.isEmpty ? value.defaultModel : localCustomModel))
            model = candidate
        } else {
            model = value.models.contains(where: { $0.id == savedModel }) ? savedModel! : value.defaultModel
        }
    }

    func saveResponseLanguages(_ selected: Set<AIResponseLanguage>) {
        let ordered = AIResponseLanguage.allCases.filter { selected.contains($0) }
        responseLanguages = ordered
        defaults.set(ordered.map(\.rawValue), forKey: DefaultsKey.responseLanguages)

        if let active = activeResponseLanguageID,
           ordered.contains(where: { $0.id == active }) {
            return
        }

        activeResponseLanguageID = ordered.first?.id
        if let activeResponseLanguageID {
            defaults.set(activeResponseLanguageID, forKey: DefaultsKey.activeResponseLanguage)
        } else {
            defaults.removeObject(forKey: DefaultsKey.activeResponseLanguage)
        }
    }

    func selectResponseLanguage(_ language: AIResponseLanguage) {
        guard responseLanguages.contains(language) else { return }
        activeResponseLanguageID = language.id
        defaults.set(language.id, forKey: DefaultsKey.activeResponseLanguage)
    }

    @discardableResult
    func stepResponseLanguage(by delta: Int) -> Bool {
        guard responseLanguages.count > 1, delta != 0 else { return false }
        let currentIndex = responseLanguages.firstIndex(where: { $0.id == activeResponseLanguageID }) ?? 0
        let nextIndex = max(0, min(responseLanguages.count - 1, currentIndex + delta))
        guard nextIndex != currentIndex else { return false }
        selectResponseLanguage(responseLanguages[nextIndex])
        return true
    }

    func saveAPIKey(_ value: String, for provider: AIProvider) throws {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        try apiKeyWriter(cleaned, provider)
        if !provider.requiresAPIKey || !cleaned.isEmpty {
            configuredProviders.insert(provider)
        } else {
            configuredProviders.remove(provider)
        }
    }

    func currentAPIKey(for provider: AIProvider? = nil) -> String {
        apiKeyReader(provider ?? self.provider)
    }

    func addImage(data: Data, filename: String = "Pasted image.png") {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2_048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else {
            if mode == .translate {
                translationResult = TranslationResult(
                    sourceText: input,
                    translatedText: "",
                    sourceLanguage: nil,
                    targetLanguage: translateTarget,
                    tone: translateTone,
                    isStreaming: false,
                    durationMs: nil,
                    missingLanguages: [],
                    errorMessage: "That clipboard item is not a supported image."
                )
            } else {
                errorMessage = "That clipboard item is not a supported image."
            }
            return
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            errorMessage = "That clipboard item could not be prepared."
            return
        }
        let attachment = ImageAttachment(data: png, filename: filename)
        if mode == .translate {
            translationImageAttachment = attachment
            translateAttachedImage()
        } else {
            attachments.append(attachment)
        }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func clearTranslationImage() {
        translationImageAttachment = nil
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            translationResult = .empty
        } else {
            scheduleTranslation(for: input, immediate: true)
        }
    }

    func clearConversation() {
        activeResponseTask?.cancel()
        activeResponseTask = nil
        translationTask?.cancel()
        translationTask = nil
        enrichmentTask?.cancel()
        enrichmentTask = nil
        backTranslationTask?.cancel()
        backTranslationTask = nil
        conversationID = UUID()
        activeRequestID = nil
        isSending = false
        input = ""
        translationImageAttachment = nil
        translationResult = .empty
        attachments = []
        messages = []
        output = ""
        errorMessage = nil
    }

    func send() async {
        guard canSend else { return }
        let sentText = input
        let sentImages = attachments
        let sentProvider = provider
        let sentModel = model
        let sentLocalURL = localServerURL
        let sentInstructions = finalAnswerInstructions(responseLanguage: activeResponseLanguage)
        let sentConversationID = conversationID

        messages.append(ChatMessage(role: .user, text: sentText, attachments: sentImages))
        input = ""
        attachments = []
        output = ""
        errorMessage = nil

        let key = currentAPIKey(for: sentProvider)
        if sentProvider.requiresAPIKey && key.isEmpty {
            errorMessage = "Add your \(sentProvider.companyName) API key in Settings before sending."
            return
        }
        guard sentImages.isEmpty || sentProvider.supportsImages(model: sentModel) else {
            errorMessage = "\(sentModel) does not accept images on \(sentProvider.title). Choose a vision model or remove the attachment."
            return
        }

        let requestID = UUID()
        activeRequestID = requestID
        isSending = true
        defer {
            if activeRequestID == requestID {
                activeRequestID = nil
                activeResponseTask = nil
                isSending = false
            }
        }

        do {
            let responseTask = Task {
                try await client.respond(
                    provider: sentProvider,
                    apiKey: key,
                    model: sentModel,
                    instructions: sentInstructions,
                    text: sentText,
                    images: sentImages,
                    localBaseURL: sentLocalURL
                )
            }
            activeResponseTask = responseTask
            let result = try await responseTask.value
            guard sentConversationID == conversationID else { return }
            output = result
            messages.append(ChatMessage(role: .assistant, text: result, provider: sentProvider))
        } catch {
            guard sentConversationID == conversationID else { return }
            errorMessage = error.localizedDescription
        }
    }

    func finalAnswerInstructions(responseLanguage: AIResponseLanguage?) -> String {
        var instructions = """
        \(Self.askSystemPrompt)

        Output contract:
        - Return only the final user-facing result.
        - Never reveal or narrate analysis, reasoning, scratch work, hidden thinking, or a thinking process.
        - Never emit <think>, <analysis>, or similar internal tags.
        - You may use Markdown when formatting materially improves the final result.
        """
        if let responseLanguage {
            instructions += """


            Response language requirement:
            - \(responseLanguage.outputInstruction)
            - This language selection overrides the language detected from the user's input.
            """
        }
        return instructions
    }

    private static func modelKey(for provider: AIProvider) -> String {
        "\(DefaultsKey.model).\(provider.rawValue)"
    }
}
