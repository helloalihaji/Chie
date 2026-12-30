import Foundation

struct AITranslationRequest: Sendable {
    let text: String
    let images: [ImageAttachment]
    let source: AIResponseLanguage
    let target: AIResponseLanguage
    let controls: TranslationControlOptions
    let style: TranslationStylePreset
    let glossary: [GlossaryTerm]
    let appContext: FrontmostAppContext?
    let polishPersianTypography: Bool

    init(
        text: String,
        images: [ImageAttachment] = [],
        source: AIResponseLanguage,
        target: AIResponseLanguage,
        controls: TranslationControlOptions = TranslationControlOptions(),
        style: TranslationStylePreset = .natural,
        glossary: [GlossaryTerm] = [],
        appContext: FrontmostAppContext? = nil,
        polishPersianTypography: Bool = true
    ) {
        self.text = text
        self.images = images
        self.source = source
        self.target = target
        self.controls = controls
        self.style = style
        self.glossary = glossary
        self.appContext = appContext
        self.polishPersianTypography = polishPersianTypography
    }
}

struct AITranslationService: Sendable {
    private let client: AIClient

    init(client: AIClient = AIClient()) {
        self.client = client
    }

    static func buildTranslationInstructions(for req: AITranslationRequest) -> String {
        let variantLabel = TranslationRegionalVariant.variants(for: req.target)
            .first(where: { $0.id == req.controls.variantID })?.label
        let targetSpec = variantLabel.map { "\(req.target.instructionName) (\($0))" } ?? req.target.instructionName

        var lines: [String] = [
            "You are a senior native translator and localization specialist.",
            "Translate the user's input from \(req.source.instructionName) into \(targetSpec)."
        ]

        if !req.images.isEmpty {
            lines.append("If images or screenshots are attached, extract the visible text and translate it faithfully into \(targetSpec). Preserve layout/line structure cleanly.")
        }

        lines.append("")
        lines.append("Style & Register:")
        lines.append("- Style: \(req.style.title). \(req.style.promptGuidance)")

        switch req.controls.tone {
        case .auto:
            lines.append("- Register: Match the natural register of the source text.")
        case .casual:
            lines.append("- Register: Casual, warm, everyday spoken phrasing.")
        case .formal:
            lines.append("- Register: Formal, respectful, polished phrasing.")
        }

        if req.controls.pluralYou {
            lines.append("- Address the listener using plural/polite 'you' (e.g., شما in Persian).")
        }
        if req.controls.speakerGender != .auto {
            lines.append("- Speaker gender: \(req.controls.speakerGender.rawValue).")
        }
        if req.controls.addresseeGender != .auto {
            lines.append("- Listener/addressee gender: \(req.controls.addresseeGender.rawValue).")
        }

        if let ctx = req.appContext {
            lines.append("- Source app context: \(ctx.appName) (\(ctx.category.promptLabel)). Adapt tone and jargon accordingly.")
        }

        let activeTerms = req.glossary.filter { !$0.source.isEmpty }
        if !activeTerms.isEmpty {
            lines.append("")
            lines.append("Mandatory Glossary:")
            for term in activeTerms {
                if term.keepAsIs || term.target.isEmpty {
                    lines.append("- Keep \"\(term.source)\" untouched verbatim (do not translate or transliterate).")
                } else {
                    lines.append("- Translate \"\(term.source)\" specifically as \"\(term.target)\".")
                }
            }
        }

        lines.append("")
        lines.append("Precision & Output Contract:")
        lines.append("- Return ONLY the final translation. No preamble, no quotes around the whole text, no explanations, no <think> tags.")
        lines.append("- Preserve URLs, emails, @mentions, #ticket/order IDs, inline code, numbers, and line breaks.")
        if req.source == .vietnamese {
            lines.append("- Interpret Vietnamese chat shorthand (e.g. ko, đc, đh, kh, sp, nv, mng, trc, ntn, ib) and unaccented Vietnamese naturally by context.")
        }
        if req.target == .persian {
            lines.append("- Write natural, idiomatic modern Persian (not stiff word-for-word translation). Use standard Persian letters (ی، ک) and proper half-spaces (ZWNJ) such as می‌خواهم، نمی‌شود، سفارش‌ها، دقیق‌تر.")
        }

        return lines.joined(separator: "\n")
    }

    func streamTranslate(
        request: AITranslationRequest,
        provider: AIProvider,
        apiKey: String,
        model: String,
        localBaseURL: String = AIClient.defaultLocalBaseURL,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> (translated: String, durationMs: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let instructions = Self.buildTranslationInstructions(for: request)
        let inputText = request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !request.images.isEmpty
            ? "Translate all readable text in the attached image."
            : request.text

        let raw = try await client.streamRespond(
            provider: provider,
            apiKey: apiKey,
            model: model,
            instructions: instructions,
            text: inputText,
            images: request.images,
            localBaseURL: localBaseURL
        ) { partial in
            let cleaned = Self.finalize(partial, target: request.target, polishPersian: false)
            onPartial(cleaned)
        }

        let finalText = Self.finalize(raw, target: request.target, polishPersian: request.polishPersianTypography)
        let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
        onPartial(finalText)
        return (finalText, elapsedMs)
    }

    func fetchEnrichment(
        sourceText: String,
        currentTranslation: String,
        source: AIResponseLanguage,
        target: AIResponseLanguage,
        provider: AIProvider,
        apiKey: String,
        model: String,
        localBaseURL: String = AIClient.defaultLocalBaseURL
    ) async throws -> TranslationEnrichment {
        let instructions = """
        You are a senior bilingual editor helping a user pick the best phrasing in \(target.instructionName).
        Given the source text (\(source.instructionName)) and current translation, return STRICT JSON ONLY (no Markdown fences, no commentary) with this exact schema:
        {
          "alternatives": [
            {"label": "Natural", "text": "..."},
            {"label": "Concise", "text": "..."},
            {"label": "Formal", "text": "..."}
          ],
          "nuance": "Optional concise 1-sentence note in Persian or English ONLY if the source has an idiom, slang, cultural nuance, or ambiguity; otherwise null"
        }
        Rules:
        - Each alternative must be a distinct, natural phrasing in \(target.instructionName).
        - Keep URLs, code, @mentions, and proper nouns intact.
        """
        let userPrompt = "Source (\(source.name)):\n\(sourceText)\n\nCurrent translation (\(target.name)):\n\(currentTranslation)"
        let raw = try await client.respond(
            provider: provider,
            apiKey: apiKey,
            model: model,
            instructions: instructions,
            text: userPrompt,
            images: [],
            localBaseURL: localBaseURL
        )
        return Self.parseEnrichment(raw: raw, target: target)
    }

    func backTranslate(
        translatedText: String,
        originalSource: AIResponseLanguage,
        translatedTarget: AIResponseLanguage,
        provider: AIProvider,
        apiKey: String,
        model: String,
        localBaseURL: String = AIClient.defaultLocalBaseURL
    ) async throws -> String {
        let instructions = """
        Translate the following \(translatedTarget.instructionName) text faithfully back into \(originalSource.instructionName) so the author can verify its exact tone and meaning. Return ONLY the back-translation with zero commentary.
        """
        let raw = try await client.respond(
            provider: provider,
            apiKey: apiKey,
            model: model,
            instructions: instructions,
            text: translatedText,
            images: [],
            localBaseURL: localBaseURL
        )
        return Self.finalize(raw, target: originalSource, polishPersian: originalSource == .persian)
    }

    static func parseEnrichment(raw: String, target: AIResponseLanguage) -> TranslationEnrichment {
        var jsonCandidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = jsonCandidate.firstIndex(of: "{"),
           let end = jsonCandidate.lastIndex(of: "}") {
            jsonCandidate = String(jsonCandidate[start...end])
        }

        struct Payload: Decodable {
            struct Alt: Decodable {
                let label: String
                let text: String
            }
            let alternatives: [Alt]?
            let nuance: String?
        }

        if let data = jsonCandidate.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            let alts = (decoded.alternatives ?? []).compactMap { item -> TranslationAlternative? in
                let label = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
                var text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty, !text.isEmpty else { return nil }
                if target == .persian {
                    text = TranslationTextPipeline.polishPersianTypography(text)
                }
                return TranslationAlternative(label: label, text: text)
            }
            let note = decoded.nuance?.trimmingCharacters(in: .whitespacesAndNewlines)
            return TranslationEnrichment(
                alternatives: alts,
                nuanceNote: (note?.isEmpty == false) ? note : nil
            )
        }

        // Graceful line-based fallback if a small local model ignores JSON format
        let fallbackLines = raw
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .enumerated()
            .map { idx, line in
                TranslationAlternative(label: "Option \(idx + 1)", text: line)
            }
        return TranslationEnrichment(alternatives: Array(fallbackLines), nuanceNote: nil)
    }

    private static func finalize(_ text: String, target: AIResponseLanguage, polishPersian: Bool) -> String {
        var out = AIOutputSanitizer.clean(text)
        if target == .persian && polishPersian {
            out = TranslationTextPipeline.polishPersianTypography(out)
        }
        return out
    }
}
