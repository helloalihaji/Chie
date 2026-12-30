import Foundation

extension AppState {
    func setTranslateSource(_ selection: TranslationSourceSelection) {
        guard translateSource != selection else { return }
        if case .language(let chosen) = selection, chosen == translateTarget {
            let flipped = alternateLanguage(notEqualTo: chosen)
            translateTarget = flipped
            defaults.set(flipped.rawValue, forKey: DefaultsKey.translateTarget)
        }
        translateSource = selection
        defaults.set(selection.storageValue, forKey: DefaultsKey.translateSource)
        scheduleTranslation(for: input, immediate: true)
    }

    func setTranslateTarget(_ language: AIResponseLanguage) {
        guard translateTarget != language else { return }
        let previous = translateTarget
        if previous != language {
            translateAlternateTarget = previous
            defaults.set(previous.rawValue, forKey: DefaultsKey.translateAlternateTarget)
        }
        if case .language(let explicitSrc) = translateSource, explicitSrc == language {
            translateSource = .language(previous)
            defaults.set(translateSource.storageValue, forKey: DefaultsKey.translateSource)
        }
        translateTarget = language
        defaults.set(language.rawValue, forKey: DefaultsKey.translateTarget)
        scheduleTranslation(for: input, immediate: true)
    }

    func setTranslateTone(_ tone: TranslationTone) {
        guard translateTone != tone else { return }
        translateTone = tone
        defaults.set(tone.rawValue, forKey: DefaultsKey.translateTone)
        scheduleTranslation(for: input, immediate: true)
    }

    func swapTranslationLanguages() {
        let pair = resolveTranslationPair(for: input)
        let newSource = pair.target
        let newTarget = pair.source

        translateAlternateTarget = newSource
        defaults.set(newSource.rawValue, forKey: DefaultsKey.translateAlternateTarget)
        translateTarget = newTarget
        defaults.set(newTarget.rawValue, forKey: DefaultsKey.translateTarget)

        let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let translatedOut = translationResult.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedInput.isEmpty && !translatedOut.isEmpty {
            if case .language = translateSource {
                translateSource = .language(newSource)
                defaults.set(translateSource.storageValue, forKey: DefaultsKey.translateSource)
            }
            input = translatedOut
            scheduleTranslation(for: translatedOut, immediate: true)
        } else {
            if case .language = translateSource {
                translateSource = .language(newSource)
                defaults.set(translateSource.storageValue, forKey: DefaultsKey.translateSource)
            } else if !trimmedInput.isEmpty {
                translateSource = .language(newSource)
                defaults.set(translateSource.storageValue, forKey: DefaultsKey.translateSource)
            }
            scheduleTranslation(for: input, immediate: true)
        }
    }

    func translateNow() {
        guard mode == .translate else { return }
        scheduleTranslation(for: input, immediate: true)
    }

    func resolveTranslationPair(for text: String) -> (source: AIResponseLanguage, target: AIResponseLanguage) {
        switch translateSource {
        case .language(let explicit):
            let target = explicit == translateTarget ? alternateLanguage(notEqualTo: explicit) : translateTarget
            return (explicit, target)
        case .auto:
            let fallback: AIResponseLanguage = translateTarget == .english ? .persian : .english
            let detected = TranslationLanguageDetector.detect(
                text: text,
                installed: installedTranslationLanguages,
                fallback: fallback
            )
            if detected == translateTarget {
                return (detected, alternateLanguage(notEqualTo: detected))
            }
            return (detected, translateTarget)
        }
    }

    private func alternateLanguage(notEqualTo lang: AIResponseLanguage) -> AIResponseLanguage {
        if translateAlternateTarget != lang && installedTranslationLanguages.contains(translateAlternateTarget) {
            return translateAlternateTarget
        }
        if lang != .english && installedTranslationLanguages.contains(.english) {
            return .english
        }
        if lang != .persian && installedTranslationLanguages.contains(.persian) {
            return .persian
        }
        return lang == .english ? .persian : .english
    }

    func scheduleTranslation(for rawText: String, immediate: Bool) {
        translationTask?.cancel()
        enrichmentTask?.cancel()
        backTranslationTask?.cancel()

        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if translationImageAttachment == nil {
                translationResult = .empty
            }
            return
        }

        let pair = resolveTranslationPair(for: trimmed)
        let tone = translateTone
        let engineMode = translationEngineMode
        let controls = currentControlOptions(for: pair.target, toneOverride: tone)
        let style = translationStylePreset
        let glossary = translationGlossary
        let polishPersian = translationPolishPersianTypography
        let showDict = translationShowDictionary
        let aiCreds = resolveTranslationAICredentials()
        let wantsDirectAI = engineMode == .aiOnly
        let wantsHybridAI = engineMode == .hybrid && aiCreds != nil

        if !wantsDirectAI {
            var missing: [AIResponseLanguage] = []
            if !installedTranslationLanguages.contains(pair.source) {
                missing.append(pair.source)
            }
            if pair.target != pair.source && !installedTranslationLanguages.contains(pair.target) {
                missing.append(pair.target)
            }
            if !missing.isEmpty {
                translationResult = TranslationResult(
                    sourceText: trimmed,
                    translatedText: "",
                    sourceLanguage: pair.source,
                    targetLanguage: pair.target,
                    tone: tone,
                    isStreaming: false,
                    durationMs: nil,
                    missingLanguages: missing,
                    errorMessage: nil
                )
                return
            }
        } else if aiCreds == nil {
            translationResult = TranslationResult(
                sourceText: trimmed,
                translatedText: "",
                sourceLanguage: pair.source,
                targetLanguage: pair.target,
                tone: tone,
                isStreaming: false,
                durationMs: nil,
                missingLanguages: [],
                errorMessage: "Configure an API key (or Local Ollama/LM Studio) in Settings for AI Only mode."
            )
            return
        }

        let engine = translationEngine
        let dictEngine = dictionaryEngine
        let aiService = aiTranslationService
        let offlineConfig = currentOfflineConfig(for: pair.target, toneOverride: tone, liveTyping: !immediate)

        translationTask = Task { [weak self] in
            if !immediate {
                let debounceNs: UInt64 = wantsDirectAI ? 380_000_000 : 160_000_000
                try? await Task.sleep(nanoseconds: debounceNs)
                guard !Task.isCancelled else { return }
            }
            guard let self else { return }

            let previousText = (self.translationResult.sourceLanguage == pair.source && self.translationResult.targetLanguage == pair.target)
                ? self.translationResult.translatedText
                : ""

            self.translationResult = TranslationResult(
                sourceText: trimmed,
                translatedText: previousText,
                sourceLanguage: pair.source,
                targetLanguage: pair.target,
                tone: tone,
                isStreaming: true,
                durationMs: nil,
                missingLanguages: [],
                errorMessage: nil,
                origin: wantsDirectAI && aiCreds != nil
                    ? .ai(provider: aiCreds!.provider, model: aiCreds!.model)
                    : .offline
            )

            // Parallel offline dictionary lookup for short 1-2 word EN<->FA lookups
            let dictTask: Task<DictionaryEntry?, Never>? = (showDict && DictionaryEngine.shouldEnrichTranslation(text: trimmed, source: pair.source, target: pair.target))
                ? Task {
                    let lookup = await dictEngine.lookup(trimmed, maxRelated: 3)
                    return lookup.didYouMean ? nil : lookup.primary
                }
                : nil

            do {
                if wantsDirectAI, let creds = aiCreds {
                    let req = AITranslationRequest(
                        text: trimmed,
                        source: pair.source,
                        target: pair.target,
                        controls: controls,
                        style: style,
                        glossary: glossary,
                        polishPersianTypography: polishPersian
                    )
                    let out = try await aiService.streamTranslate(
                        request: req,
                        provider: creds.provider,
                        apiKey: creds.apiKey,
                        model: creds.model,
                        localBaseURL: creds.localBaseURL
                    ) { [weak self] partial in
                        Task { @MainActor [weak self] in
                            guard let self, self.mode == .translate, self.translationResult.sourceText == trimmed else { return }
                            self.translationResult = TranslationResult(
                                sourceText: trimmed,
                                translatedText: partial,
                                sourceLanguage: pair.source,
                                targetLanguage: pair.target,
                                tone: tone,
                                isStreaming: true,
                                durationMs: nil,
                                missingLanguages: [],
                                errorMessage: nil,
                                origin: .ai(provider: creds.provider, model: creds.model),
                                dictionaryEntry: self.translationResult.dictionaryEntry
                            )
                        }
                    }
                    guard !Task.isCancelled else { return }
                    let dictEntry = await dictTask?.value
                    self.translationResult = TranslationResult(
                        sourceText: trimmed,
                        translatedText: out.translated,
                        sourceLanguage: pair.source,
                        targetLanguage: pair.target,
                        tone: tone,
                        isStreaming: false,
                        durationMs: out.durationMs,
                        missingLanguages: [],
                        errorMessage: nil,
                        origin: .ai(provider: creds.provider, model: creds.model),
                        dictionaryEntry: dictEntry
                    )
                    return
                }

                // Stage 1: Instant Offline Translation (TinyTranslate / Apple Native / Pivot)
                let output = try await engine.translate(
                    text: trimmed,
                    source: pair.source,
                    target: pair.target,
                    config: offlineConfig
                ) { [weak self] partial in
                    Task { @MainActor [weak self] in
                        guard let self, self.mode == .translate, self.translationResult.sourceText == trimmed else { return }
                        self.translationResult = TranslationResult(
                            sourceText: trimmed,
                            translatedText: partial,
                            sourceLanguage: pair.source,
                            targetLanguage: pair.target,
                            tone: tone,
                            isStreaming: true,
                            durationMs: nil,
                            missingLanguages: [],
                            errorMessage: nil,
                            origin: .offline,
                            dictionaryEntry: self.translationResult.dictionaryEntry
                        )
                    }
                }
                guard !Task.isCancelled else { return }
                let dictEntry = await dictTask?.value
                self.translationResult = TranslationResult(
                    sourceText: trimmed,
                    translatedText: output.translated,
                    sourceLanguage: pair.source,
                    targetLanguage: pair.target,
                    tone: tone,
                    isStreaming: false,
                    durationMs: output.durationMs,
                    missingLanguages: [],
                    errorMessage: nil,
                    origin: output.origin,
                    isRefiningWithAI: wantsHybridAI,
                    dictionaryEntry: dictEntry
                )

                // Stage 2 (Hybrid Mode): Quietly stream AI upgrade after a short pause so rapid typing never wastes API calls
                if wantsHybridAI, let creds = aiCreds {
                    if !immediate {
                        try? await Task.sleep(nanoseconds: 420_000_000)
                        guard !Task.isCancelled else { return }
                    }
                    let req = AITranslationRequest(
                        text: trimmed,
                        source: pair.source,
                        target: pair.target,
                        controls: controls,
                        style: style,
                        glossary: glossary,
                        polishPersianTypography: polishPersian
                    )
                    do {
                        let refined = try await aiService.streamTranslate(
                            request: req,
                            provider: creds.provider,
                            apiKey: creds.apiKey,
                            model: creds.model,
                            localBaseURL: creds.localBaseURL
                        ) { [weak self] partial in
                            Task { @MainActor [weak self] in
                                guard let self, self.mode == .translate, self.translationResult.sourceText == trimmed else { return }
                                self.translationResult = TranslationResult(
                                    sourceText: trimmed,
                                    translatedText: partial,
                                    sourceLanguage: pair.source,
                                    targetLanguage: pair.target,
                                    tone: tone,
                                    isStreaming: false,
                                    durationMs: nil,
                                    missingLanguages: [],
                                    errorMessage: nil,
                                    origin: .ai(provider: creds.provider, model: creds.model),
                                    isRefiningWithAI: true,
                                    dictionaryEntry: dictEntry
                                )
                            }
                        }
                        guard !Task.isCancelled else { return }
                        self.translationResult = TranslationResult(
                            sourceText: trimmed,
                            translatedText: refined.translated,
                            sourceLanguage: pair.source,
                            targetLanguage: pair.target,
                            tone: tone,
                            isStreaming: false,
                            durationMs: refined.durationMs,
                            missingLanguages: [],
                            errorMessage: nil,
                            origin: .ai(provider: creds.provider, model: creds.model),
                            isRefiningWithAI: false,
                            dictionaryEntry: dictEntry
                        )
                    } catch is CancellationError {
                        return
                    } catch {
                        // In Hybrid mode, gracefully preserve the instant offline result if AI fails or user is offline!
                        guard !Task.isCancelled else { return }
                        self.translationResult.isRefiningWithAI = false
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.translationResult = TranslationResult(
                    sourceText: trimmed,
                    translatedText: "",
                    sourceLanguage: pair.source,
                    targetLanguage: pair.target,
                    tone: tone,
                    isStreaming: false,
                    durationMs: nil,
                    missingLanguages: [],
                    errorMessage: error.localizedDescription
                )
            }
        }
    }

    // MARK: - On-Demand Language Pack Management

    func refreshInstalledTranslationLanguages() {
        installedTranslationLanguages = translationModelStore.installedLanguages()
    }

    func isTranslationLanguageBundled(_ language: AIResponseLanguage) -> Bool {
        translationModelStore.isLanguageBundled(language)
    }

    func downloadTranslationLanguage(_ language: AIResponseLanguage) {
        guard downloadingTranslationLanguages[language] == nil,
              !installedTranslationLanguages.contains(language) else { return }

        translationDownloadErrors.removeValue(forKey: language)
        downloadingTranslationLanguages[language] = 0.02
        let store = translationModelStore

        translationDownloadTasks[language] = Task { [weak self] in
            do {
                try await store.downloadLanguage(language) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.downloadingTranslationLanguages[language] = progress
                    }
                }
                guard let self else { return }
                self.downloadingTranslationLanguages.removeValue(forKey: language)
                self.translationDownloadTasks.removeValue(forKey: language)
                self.refreshInstalledTranslationLanguages()
                if self.mode == .translate && !self.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.scheduleTranslation(for: self.input, immediate: true)
                }
            } catch is CancellationError {
                self?.downloadingTranslationLanguages.removeValue(forKey: language)
                self?.translationDownloadTasks.removeValue(forKey: language)
            } catch {
                guard let self else { return }
                self.downloadingTranslationLanguages.removeValue(forKey: language)
                self.translationDownloadTasks.removeValue(forKey: language)
                self.translationDownloadErrors[language] = error.localizedDescription
            }
        }
    }

    func cancelTranslationDownload(_ language: AIResponseLanguage) {
        translationDownloadTasks[language]?.cancel()
        translationDownloadTasks.removeValue(forKey: language)
        downloadingTranslationLanguages.removeValue(forKey: language)
    }

    func deleteTranslationLanguage(_ language: AIResponseLanguage) {
        guard !translationModelStore.isLanguageBundled(language) else { return }
        let store = translationModelStore
        let engine = translationEngine
        Task { [weak self] in
            await engine.evictLanguage(language)
            try? store.deleteLanguage(language)
            guard let self else { return }
            self.refreshInstalledTranslationLanguages()
            if self.mode == .translate {
                self.scheduleTranslation(for: self.input, immediate: true)
            }
        }
    }
}
