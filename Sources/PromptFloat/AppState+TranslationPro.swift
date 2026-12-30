import Foundation

extension AppState {
    // MARK: - Effective AI Selection for Translation

    var effectiveTranslationAIProvider: AIProvider {
        translationAIProvider ?? provider
    }

    var effectiveTranslationAIModel: String {
        let p = effectiveTranslationAIProvider
        if p == .local {
            if let explicit = translationAIModel?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit
            }
            if !localCustomModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return localCustomModel.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return p == provider ? model : p.defaultModel
        }
        if let explicit = translationAIModel, p.models.contains(where: { $0.id == explicit }) {
            return explicit
        }
        if p == provider {
            return model
        }
        return p.defaultModel
    }

    var canUseAIForTranslation: Bool {
        let p = effectiveTranslationAIProvider
        return !p.requiresAPIKey || configuredProviders.contains(p)
    }

    func resolveTranslationAICredentials() -> (provider: AIProvider, apiKey: String, model: String, localBaseURL: String)? {
        let p = effectiveTranslationAIProvider
        let key = currentAPIKey(for: p)
        if p.requiresAPIKey && key.isEmpty {
            return nil
        }
        return (p, key, effectiveTranslationAIModel, localServerURL)
    }

    func currentControlOptions(
        for target: AIResponseLanguage,
        toneOverride: TranslationTone? = nil
    ) -> TranslationControlOptions {
        TranslationControlOptions(
            tone: toneOverride ?? translateTone,
            pluralYou: translationPluralYou,
            speakerGender: translationSpeakerGender,
            addresseeGender: translationAddresseeGender,
            variantID: translationRegionalVariants[target.rawValue] ?? 0
        )
    }

    func currentOfflineConfig(
        for target: AIResponseLanguage,
        toneOverride: TranslationTone? = nil,
        liveTyping: Bool = false
    ) -> OfflineTranslationConfig {
        OfflineTranslationConfig(
            controls: currentControlOptions(for: target, toneOverride: toneOverride),
            beam: liveTyping ? min(4, translationBeamQuality) : translationBeamQuality,
            glossary: translationGlossary,
            protectEntities: translationProtectEntities,
            expandVietnameseShorthand: translationExpandVietnameseShorthand,
            polishPersianTypography: translationPolishPersianTypography,
            pivotNonEnglishThroughEnglish: translationPivotNonEnglish,
            preferAppleNative: translationUseAppleNative
        )
    }

    // MARK: - Persisted Pro Settings Setters

    func setTranslationEngineMode(_ mode: TranslationEngineMode) {
        guard translationEngineMode != mode else { return }
        translationEngineMode = mode
        defaults.set(mode.rawValue, forKey: DefaultsKey.translationEngineMode)
        if self.mode == .translate && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleTranslation(for: input, immediate: true)
        }
    }

    func setTranslationStylePreset(_ style: TranslationStylePreset) {
        guard translationStylePreset != style else { return }
        translationStylePreset = style
        defaults.set(style.rawValue, forKey: DefaultsKey.translationStylePreset)
        if mode == .translate && translationEngineMode != .offline && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleTranslation(for: input, immediate: true)
        }
    }

    func setTranslationBeamQuality(_ beam: UInt32) {
        let clamped: UInt32 = [4, 6, 8].contains(beam) ? beam : 6
        guard translationBeamQuality != clamped else { return }
        translationBeamQuality = clamped
        defaults.set(Int(clamped), forKey: DefaultsKey.translationBeamQuality)
        retranslateIfNeeded()
    }

    func setTranslationPluralYou(_ enabled: Bool) {
        guard translationPluralYou != enabled else { return }
        translationPluralYou = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationPluralYou)
        retranslateIfNeeded()
    }

    func setTranslationSpeakerGender(_ gender: TranslationGender) {
        guard translationSpeakerGender != gender else { return }
        translationSpeakerGender = gender
        defaults.set(gender.rawValue, forKey: DefaultsKey.translationSpeakerGender)
        retranslateIfNeeded()
    }

    func setTranslationAddresseeGender(_ gender: TranslationGender) {
        guard translationAddresseeGender != gender else { return }
        translationAddresseeGender = gender
        defaults.set(gender.rawValue, forKey: DefaultsKey.translationAddresseeGender)
        retranslateIfNeeded()
    }

    func setRegionalVariant(_ variantID: UInt16, for language: AIResponseLanguage) {
        translationRegionalVariants[language.rawValue] = variantID
        let stored = translationRegionalVariants.mapValues { Int($0) }
        defaults.set(stored, forKey: DefaultsKey.translationRegionalVariants)
        retranslateIfNeeded()
    }

    func setTranslationProtectEntities(_ enabled: Bool) {
        translationProtectEntities = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationProtectEntities)
        retranslateIfNeeded()
    }

    func setTranslationExpandVietnameseShorthand(_ enabled: Bool) {
        translationExpandVietnameseShorthand = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationExpandVietnameseShorthand)
        retranslateIfNeeded()
    }

    func setTranslationPolishPersianTypography(_ enabled: Bool) {
        translationPolishPersianTypography = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationPolishPersianTypography)
        retranslateIfNeeded()
    }

    func setTranslationPivotNonEnglish(_ enabled: Bool) {
        translationPivotNonEnglish = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationPivotNonEnglish)
        retranslateIfNeeded()
    }

    func setTranslationUseAppleNative(_ enabled: Bool) {
        translationUseAppleNative = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationUseAppleNative)
        retranslateIfNeeded()
    }

    func setTranslationShowDictionary(_ enabled: Bool) {
        translationShowDictionary = enabled
        defaults.set(enabled, forKey: DefaultsKey.translationShowDictionary)
        retranslateIfNeeded()
    }

    func setTranslationAIProvider(_ provider: AIProvider?) {
        translationAIProvider = provider
        if let provider {
            defaults.set(provider.rawValue, forKey: DefaultsKey.translationAIProvider)
            if let existingModel = translationAIModel,
               provider != .local && !provider.models.contains(where: { $0.id == existingModel }) {
                translationAIModel = provider.defaultModel
                defaults.set(provider.defaultModel, forKey: DefaultsKey.translationAIModel)
            }
        } else {
            defaults.removeObject(forKey: DefaultsKey.translationAIProvider)
            translationAIModel = nil
            defaults.removeObject(forKey: DefaultsKey.translationAIModel)
        }
    }

    func setTranslationAIModel(_ modelID: String?) {
        let trimmed = modelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        translationAIModel = (trimmed?.isEmpty == false) ? trimmed : nil
        if let value = translationAIModel {
            defaults.set(value, forKey: DefaultsKey.translationAIModel)
        } else {
            defaults.removeObject(forKey: DefaultsKey.translationAIModel)
        }
    }

    func setLocalServerURL(_ url: String) {
        let normalized = AIClient.normalizedLocalBaseURL(url)
        localServerURL = normalized
        defaults.set(normalized, forKey: DefaultsKey.localServerURL)
    }

    func setLocalCustomModel(_ modelName: String) {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        localCustomModel = trimmed
        defaults.set(trimmed, forKey: DefaultsKey.localCustomModel)
        if provider == .local && !trimmed.isEmpty {
            setModel(trimmed)
        }
    }

    func addGlossaryTerm(source: String, target: String, keepAsIs: Bool) {
        let cleanedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedSource.isEmpty else { return }
        let cleanedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKeep = keepAsIs || cleanedTarget.isEmpty
        if let idx = translationGlossary.firstIndex(where: { $0.source.caseInsensitiveCompare(cleanedSource) == .orderedSame }) {
            translationGlossary[idx] = GlossaryTerm(
                id: translationGlossary[idx].id,
                source: cleanedSource,
                target: effectiveKeep ? "" : cleanedTarget,
                keepAsIs: effectiveKeep
            )
        } else {
            translationGlossary.append(
                GlossaryTerm(source: cleanedSource, target: effectiveKeep ? "" : cleanedTarget, keepAsIs: effectiveKeep)
            )
        }
        persistGlossary()
        retranslateIfNeeded()
    }

    func removeGlossaryTerm(_ id: UUID) {
        translationGlossary.removeAll { $0.id == id }
        persistGlossary()
        retranslateIfNeeded()
    }

    private func persistGlossary() {
        if let data = try? JSONEncoder().encode(translationGlossary) {
            defaults.set(data, forKey: DefaultsKey.translationGlossary)
        }
    }

    private func retranslateIfNeeded() {
        if mode == .translate && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleTranslation(for: input, immediate: true)
        }
    }

    func discoverLocalModels() {
        guard !isDiscoveringLocalModels else { return }
        isDiscoveringLocalModels = true
        localDiscoveryError = nil
        let baseURL = localServerURL
        let apiKey = currentAPIKey(for: .local)
        let client = self.client

        Task { [weak self] in
            do {
                let models = try await client.discoverLocalModels(baseURL: baseURL, apiKey: apiKey)
                guard let self else { return }
                self.discoveredLocalModels = models
                self.isDiscoveringLocalModels = false
                if models.isEmpty {
                    self.localDiscoveryError = "Server responded, but no models are installed."
                }
            } catch {
                guard let self else { return }
                self.isDiscoveringLocalModels = false
                self.localDiscoveryError = "Could not reach \(baseURL). Start Ollama or LM Studio first."
            }
        }
    }

    // MARK: - On-Demand Pro Translation Actions

    /// Upgrades the active translation using the configured AI provider (cloud or local Ollama/LM Studio)
    /// with live streaming, even when Engine Mode is set to Offline.
    func refineCurrentTranslationWithAI() {
        let sourceText = translationResult.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty,
              let src = translationResult.sourceLanguage,
              let tgt = translationResult.targetLanguage else { return }

        guard let creds = resolveTranslationAICredentials() else {
            translationResult = TranslationResult(
                sourceText: translationResult.sourceText,
                translatedText: translationResult.translatedText,
                sourceLanguage: src,
                targetLanguage: tgt,
                tone: translationResult.tone,
                isStreaming: false,
                durationMs: translationResult.durationMs,
                missingLanguages: [],
                errorMessage: "Add an API key or set Local AI in Settings to refine with AI.",
                origin: translationResult.origin,
                dictionaryEntry: translationResult.dictionaryEntry
            )
            return
        }

        translationTask?.cancel()
        enrichmentTask?.cancel()
        backTranslationTask?.cancel()

        let req = AITranslationRequest(
            text: sourceText,
            source: src,
            target: tgt,
            controls: currentControlOptions(for: tgt),
            style: translationStylePreset,
            glossary: translationGlossary,
            appContext: translationResult.appContext,
            polishPersianTypography: translationPolishPersianTypography
        )
        let aiService = aiTranslationService
        let preservedDict = translationResult.dictionaryEntry
        translationResult.isRefiningWithAI = true

        translationTask = Task { [weak self] in
            do {
                let out = try await aiService.streamTranslate(
                    request: req,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    model: creds.model,
                    localBaseURL: creds.localBaseURL
                ) { [weak self] partial in
                    Task { @MainActor [weak self] in
                        guard let self, self.translationResult.sourceText == sourceText else { return }
                        self.translationResult = TranslationResult(
                            sourceText: sourceText,
                            translatedText: partial,
                            sourceLanguage: src,
                            targetLanguage: tgt,
                            tone: req.controls.tone,
                            isStreaming: false,
                            durationMs: nil,
                            missingLanguages: [],
                            errorMessage: nil,
                            origin: .ai(provider: creds.provider, model: creds.model),
                            isRefiningWithAI: true,
                            dictionaryEntry: preservedDict
                        )
                    }
                }
                guard !Task.isCancelled, let self else { return }
                self.translationResult = TranslationResult(
                    sourceText: sourceText,
                    translatedText: out.translated,
                    sourceLanguage: src,
                    targetLanguage: tgt,
                    tone: req.controls.tone,
                    isStreaming: false,
                    durationMs: out.durationMs,
                    missingLanguages: [],
                    errorMessage: nil,
                    origin: .ai(provider: creds.provider, model: creds.model),
                    isRefiningWithAI: false,
                    dictionaryEntry: preservedDict
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.translationResult.isRefiningWithAI = false
                self.translationResult = TranslationResult(
                    sourceText: self.translationResult.sourceText,
                    translatedText: self.translationResult.translatedText,
                    sourceLanguage: src,
                    targetLanguage: tgt,
                    tone: self.translationResult.tone,
                    isStreaming: false,
                    durationMs: self.translationResult.durationMs,
                    missingLanguages: [],
                    errorMessage: error.localizedDescription,
                    origin: self.translationResult.origin,
                    dictionaryEntry: preservedDict
                )
            }
        }
    }

    /// Loads 2-3 phrasing alternatives + optional idiom/slang nuance note via AI.
    func loadTranslationAlternatives() {
        let sourceText = translationResult.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentOut = translationResult.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty, !currentOut.isEmpty,
              let src = translationResult.sourceLanguage,
              let tgt = translationResult.targetLanguage else { return }

        if translationResult.enrichment != nil {
            translationResult.enrichment = nil
            return
        }
        guard let creds = resolveTranslationAICredentials() else { return }

        enrichmentTask?.cancel()
        translationResult.isLoadingEnrichment = true
        let aiService = aiTranslationService

        enrichmentTask = Task { [weak self] in
            do {
                let enrichment = try await aiService.fetchEnrichment(
                    sourceText: sourceText,
                    currentTranslation: currentOut,
                    source: src,
                    target: tgt,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    model: creds.model,
                    localBaseURL: creds.localBaseURL
                )
                guard !Task.isCancelled, let self, self.translationResult.sourceText == sourceText else { return }
                self.translationResult.enrichment = enrichment
                self.translationResult.isLoadingEnrichment = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.translationResult.isLoadingEnrichment = false
            }
        }
    }

    /// Translates the output back into the original source language so the user can verify exact meaning.
    func runBackTranslationCheck() {
        let currentOut = translationResult.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceText = translationResult.sourceText
        guard !currentOut.isEmpty,
              let src = translationResult.sourceLanguage,
              let tgt = translationResult.targetLanguage else { return }

        if translationResult.backTranslation != nil {
            translationResult.backTranslation = nil
            return
        }

        backTranslationTask?.cancel()
        translationResult.isLoadingBackTranslation = true

        let aiCreds = resolveTranslationAICredentials()
        let aiService = aiTranslationService
        let offlineEngine = translationEngine
        let offlineInstalled = installedTranslationLanguages.contains(src) && installedTranslationLanguages.contains(tgt)
        let offlineCfg = currentOfflineConfig(for: src, toneOverride: .auto, liveTyping: false)

        backTranslationTask = Task { [weak self] in
            do {
                let back: String
                if let creds = aiCreds {
                    back = try await aiService.backTranslate(
                        translatedText: currentOut,
                        originalSource: src,
                        translatedTarget: tgt,
                        provider: creds.provider,
                        apiKey: creds.apiKey,
                        model: creds.model,
                        localBaseURL: creds.localBaseURL
                    )
                } else if offlineInstalled {
                    let res = try await offlineEngine.translate(
                        text: currentOut,
                        source: tgt,
                        target: src,
                        config: offlineCfg
                    )
                    back = res.translated
                } else {
                    back = ""
                }
                guard !Task.isCancelled, let self, self.translationResult.sourceText == sourceText else { return }
                self.translationResult.backTranslation = back.isEmpty ? nil : back
                self.translationResult.isLoadingBackTranslation = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.translationResult.isLoadingBackTranslation = false
            }
        }
    }

    /// Translates a pasted screenshot/image in Translate mode using a vision-capable AI model.
    func translateAttachedImage() {
        guard let image = translationImageAttachment else { return }
        guard let creds = resolveTranslationAICredentials() else {
            translationResult = TranslationResult(
                sourceText: "[Image]",
                translatedText: "",
                sourceLanguage: nil,
                targetLanguage: translateTarget,
                tone: translateTone,
                isStreaming: false,
                durationMs: nil,
                missingLanguages: [],
                errorMessage: "Configure a vision-capable AI provider (OpenAI, Claude, Gemini, or Groq Qwen) in Settings to translate screenshots."
            )
            return
        }
        guard creds.provider.supportsImages(model: creds.model) else {
            translationResult = TranslationResult(
                sourceText: "[Image]",
                translatedText: "",
                sourceLanguage: nil,
                targetLanguage: translateTarget,
                tone: translateTone,
                isStreaming: false,
                durationMs: nil,
                missingLanguages: [],
                errorMessage: "\(creds.model) on \(creds.provider.title) does not support images. Pick a vision model in Settings."
            )
            return
        }

        translationTask?.cancel()
        let src: AIResponseLanguage
        if case .language(let explicit) = translateSource {
            src = explicit
        } else {
            src = translateTarget == .english ? .persian : .english
        }
        let tgt = translateTarget
        let req = AITranslationRequest(
            text: input,
            images: [image],
            source: src,
            target: tgt,
            controls: currentControlOptions(for: tgt),
            style: translationStylePreset,
            glossary: translationGlossary,
            polishPersianTypography: translationPolishPersianTypography
        )
        let aiService = aiTranslationService

        translationResult = TranslationResult(
            sourceText: input.isEmpty ? "[Screenshot]" : input,
            translatedText: "",
            sourceLanguage: src,
            targetLanguage: tgt,
            tone: translateTone,
            isStreaming: true,
            durationMs: nil,
            missingLanguages: [],
            errorMessage: nil,
            origin: .ai(provider: creds.provider, model: creds.model)
        )

        translationTask = Task { [weak self] in
            do {
                let out = try await aiService.streamTranslate(
                    request: req,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    model: creds.model,
                    localBaseURL: creds.localBaseURL
                ) { [weak self] partial in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.translationResult = TranslationResult(
                            sourceText: self.translationResult.sourceText,
                            translatedText: partial,
                            sourceLanguage: src,
                            targetLanguage: tgt,
                            tone: req.controls.tone,
                            isStreaming: true,
                            durationMs: nil,
                            missingLanguages: [],
                            errorMessage: nil,
                            origin: .ai(provider: creds.provider, model: creds.model)
                        )
                    }
                }
                guard !Task.isCancelled, let self else { return }
                self.translationResult = TranslationResult(
                    sourceText: self.translationResult.sourceText,
                    translatedText: out.translated,
                    sourceLanguage: src,
                    targetLanguage: tgt,
                    tone: req.controls.tone,
                    isStreaming: false,
                    durationMs: out.durationMs,
                    missingLanguages: [],
                    errorMessage: nil,
                    origin: .ai(provider: creds.provider, model: creds.model)
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.translationResult = TranslationResult(
                    sourceText: self.translationResult.sourceText,
                    translatedText: "",
                    sourceLanguage: src,
                    targetLanguage: tgt,
                    tone: req.controls.tone,
                    isStreaming: false,
                    durationMs: nil,
                    missingLanguages: [],
                    errorMessage: error.localizedDescription,
                    origin: .ai(provider: creds.provider, model: creds.model)
                )
            }
        }
    }
}
