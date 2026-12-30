import SwiftUI

struct TranslationQualitySettingsSection: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionBox(
                title: "Translation Engine & Quality",
                footer: state.translationEngineMode.subtitle
            ) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        rowLabel(title: "Engine Mode", subtitle: "Offline instant, Hybrid upgrade, or Direct AI")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { state.translationEngineMode },
                            set: { state.setTranslationEngineMode($0) }
                        )) {
                            ForEach(TranslationEngineMode.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        rowLabel(title: "AI Style Preset", subtitle: "Used in Hybrid, AI Only, and Refine")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { state.translationStylePreset },
                            set: { state.setTranslationStylePreset($0) }
                        )) {
                            ForEach(TranslationStylePreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 155)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        rowLabel(title: "Translate AI Provider", subtitle: "Follow Ask AI or dedicate a fast/local model")
                        Spacer()
                        Picker("", selection: Binding<String>(
                            get: { state.translationAIProvider?.rawValue ?? "follow" },
                            set: { raw in
                                state.setTranslationAIProvider(raw == "follow" ? nil : AIProvider(rawValue: raw))
                            }
                        )) {
                            Text("Same as Ask AI (\(state.provider.title))").tag("follow")
                            Divider()
                            ForEach(AIProvider.allCases) { p in
                                Text(p.title).tag(p.rawValue)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    if let explicitProvider = state.translationAIProvider {
                        Divider().padding(.leading, 14)
                        HStack(spacing: 12) {
                            rowLabel(title: "\(explicitProvider.title) Model", subtitle: "Model used for Refine, Hybrid & AI Translate")
                            Spacer()
                            let modelChoices: [String] = {
                                var ids = explicitProvider.models.map(\.id)
                                if explicitProvider == .local {
                                    for d in state.discoveredLocalModels where !ids.contains(d) {
                                        ids.append(d)
                                    }
                                    if !state.localCustomModel.isEmpty && !ids.contains(state.localCustomModel) {
                                        ids.insert(state.localCustomModel, at: 0)
                                    }
                                }
                                return ids
                            }()
                            Picker("", selection: Binding<String>(
                                get: { state.effectiveTranslationAIModel },
                                set: { state.setTranslationAIModel($0) }
                            )) {
                                ForEach(modelChoices, id: \.self) { mid in
                                    let title = explicitProvider.models.first(where: { $0.id == mid })?.title ?? mid
                                    Text(title).tag(mid)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }

                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        rowLabel(title: "Offline Beam Search", subtitle: "Higher beam improves accuracy on complex phrasing")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { Int(state.translationBeamQuality) },
                            set: { state.setTranslationBeamQuality(UInt32($0)) }
                        )) {
                            Text("4 · Fast").tag(4)
                            Text("6 · High").tag(6)
                            Text("8 · Max").tag(8)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    Divider().padding(.leading, 14)
                    toggleRow(
                        title: "Protect URLs, code, @mentions & glossary",
                        subtitle: "Uses TinyTranslate native HTML masking slots",
                        isOn: Binding(get: { state.translationProtectEntities }, set: { state.setTranslationProtectEntities($0) })
                    )

                    Divider().padding(.leading, 14)
                    toggleRow(
                        title: "Polish Persian typography (نیم‌فاصله)",
                        subtitle: "Fixes ZWNJ on می‌/نمی‌/ها/تر and punctuation spacing",
                        isOn: Binding(get: { state.translationPolishPersianTypography }, set: { state.setTranslationPolishPersianTypography($0) })
                    )

                    Divider().padding(.leading, 14)
                    toggleRow(
                        title: "Expand Vietnamese chat shorthand",
                        subtitle: "Normalizes ko, đc, đh, kh, sp, mng before offline translation",
                        isOn: Binding(get: { state.translationExpandVietnameseShorthand }, set: { state.setTranslationExpandVietnameseShorthand($0) })
                    )

                    Divider().padding(.leading, 14)
                    toggleRow(
                        title: "Show offline dictionary for 1–2 word lookups",
                        subtitle: "Displays IPA, part of speech, meanings & examples (EN ↔ FA)",
                        isOn: Binding(get: { state.translationShowDictionary }, set: { state.setTranslationShowDictionary($0) })
                    )

                    Divider().padding(.leading, 14)
                    toggleRow(
                        title: "Pivot non-English offline pairs via English",
                        subtitle: "Routes pairs like VI → FA through English (VI → EN → FA)",
                        isOn: Binding(get: { state.translationPivotNonEnglish }, set: { state.setTranslationPivotNonEnglish($0) })
                    )

                    if AppleNativeTranslator.isSupportedOnCurrentOS {
                        Divider().padding(.leading, 14)
                        toggleRow(
                            title: "Use Apple High-Fidelity engine when installed",
                            subtitle: "Boosts supported pairs like EN ↔ VI on macOS 26+",
                            isOn: Binding(get: { state.translationUseAppleNative }, set: { state.setTranslationUseAppleNative($0) })
                        )
                    }
                }
            }

            sectionBox(title: "Register, Gender & Regional Variants") {
                VStack(spacing: 0) {
                    toggleRow(
                        title: "Polite / Plural \"You\" (شما)",
                        subtitle: "Uses plural second-person pronouns in Persian and other languages",
                        isOn: Binding(get: { state.translationPluralYou }, set: { state.setTranslationPluralYou($0) })
                    )

                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        rowLabel(title: "Speaker / Addressee Gender", subtitle: "Optional grammatical gender hint")
                        Spacer()
                        Picker("Speaker", selection: Binding(
                            get: { state.translationSpeakerGender },
                            set: { state.setTranslationSpeakerGender($0) }
                        )) {
                            ForEach(TranslationGender.allCases) { g in Text("I: \(g.title)").tag(g) }
                        }
                        .labelsHidden()
                        .frame(width: 96)

                        Picker("Listener", selection: Binding(
                            get: { state.translationAddresseeGender },
                            set: { state.setTranslationAddresseeGender($0) }
                        )) {
                            ForEach(TranslationGender.allCases) { g in Text("You: \(g.title)").tag(g) }
                        }
                        .labelsHidden()
                        .frame(width: 108)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    ForEach([AIResponseLanguage.english, .arabic, .chinese, .spanish], id: \.self) { lang in
                        let variants = TranslationRegionalVariant.variants(for: lang)
                        if !variants.isEmpty {
                            Divider().padding(.leading, 14)
                            HStack(spacing: 12) {
                                rowLabel(title: "\(lang.name) Variant", subtitle: "Target dialect / script")
                                Spacer()
                                Picker("", selection: Binding<UInt16>(
                                    get: { state.translationRegionalVariants[lang.rawValue] ?? 0 },
                                    set: { state.setRegionalVariant($0, for: lang) }
                                )) {
                                    ForEach(variants) { v in
                                        Text(v.label).tag(v.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 165)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7.5)
                        }
                    }
                }
            }
        }
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            rowLabel(title: title, subtitle: subtitle)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
    }

    private func rowLabel(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12, weight: .medium))
            Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func sectionBox<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            content()
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
            if let footer {
                Text(footer)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 4)
            }
        }
    }
}

struct GlossarySettingsSection: View {
    @ObservedObject var state: AppState
    @State private var draftSource = ""
    @State private var draftTarget = ""
    @State private var draftKeepAsIs = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Custom Glossary (Do-Not-Translate & Forced Terms)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("Term (e.g. Allingo, SPX, COD)", text: $draftSource)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit { addTerm() }

                    if !draftKeepAsIs {
                        TextField("Preferred translation", text: $draftTarget)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .onSubmit { addTerm() }
                    }

                    Toggle("Keep as-is", isOn: $draftKeepAsIs)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 10.5))

                    Button("Add", action: addTerm)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 25)
                        .background(
                            draftSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.primary.opacity(0.07)
                                : Color.accentColor,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .foregroundStyle(
                            draftSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.secondary
                                : Color.white
                        )
                        .buttonStyle(.plain)
                        .disabled(draftSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if !state.translationGlossary.isEmpty {
                    Divider().padding(.leading, 14)
                    ForEach(Array(state.translationGlossary.enumerated()), id: \.element.id) { idx, term in
                        HStack(spacing: 8) {
                            Text(term.source)
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Text(term.keepAsIs ? "Keep verbatim" : term.effectiveTarget)
                                .font(.system(size: 11))
                                .foregroundStyle(term.keepAsIs ? Color.secondary : Color.accentColor)
                            Spacer()
                            Button {
                                HapticsEngine.lightTap()
                                state.removeGlossaryTerm(term.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(HoverButtonStyle(cornerRadius: 5))
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6.5)

                        if idx < state.translationGlossary.count - 1 {
                            Divider().padding(.leading, 14)
                        }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))

            Text("Applied both to offline TinyTranslate HTML masking and AI translation prompts.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.leading, 4)
        }
    }

    private func addTerm() {
        let src = draftSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else { return }
        HapticsEngine.lightTap()
        state.addGlossaryTerm(source: src, target: draftTarget, keepAsIs: draftKeepAsIs)
        draftSource = ""
        draftTarget = ""
    }
}

struct LocalServerSettingsSection: View {
    @ObservedObject var state: AppState
    @State private var urlDraft: String
    @State private var customModelDraft: String

    init(state: AppState) {
        self.state = state
        _urlDraft = State(initialValue: state.localServerURL)
        _customModelDraft = State(initialValue: state.localCustomModel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Local AI Server (Ollama / LM Studio / MLX-LM)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Base URL").font(.system(size: 12, weight: .medium))
                        Text("OpenAI-compatible /v1 endpoint").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .frame(width: 145, alignment: .leading)

                    TextField("http://localhost:11434/v1", text: $urlDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit { state.setLocalServerURL(urlDraft) }

                    Button("Save") {
                        HapticsEngine.lightTap()
                        state.setLocalServerURL(urlDraft)
                        urlDraft = state.localServerURL
                    }
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 52, height: 26)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                Divider().padding(.leading, 14)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Custom Model ID").font(.system(size: 12, weight: .medium))
                        Text("e.g. hy-mt3:1.8b, translategemma:4b").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .frame(width: 145, alignment: .leading)

                    TextField("hy-mt3:1.8b", text: $customModelDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit { state.setLocalCustomModel(customModelDraft) }

                    Button("Apply") {
                        HapticsEngine.lightTap()
                        state.setLocalCustomModel(customModelDraft)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 52, height: 26)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                Divider().padding(.leading, 14)

                HStack(spacing: 8) {
                    Button("Ollama :11434") {
                        urlDraft = "http://localhost:11434/v1"
                        state.setLocalServerURL(urlDraft)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("LM Studio :1234") {
                        urlDraft = "http://localhost:1234/v1"
                        state.setLocalServerURL(urlDraft)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button {
                        HapticsEngine.lightTap()
                        state.setLocalServerURL(urlDraft)
                        state.discoverLocalModels()
                    } label: {
                        HStack(spacing: 5) {
                            if state.isDiscoveringLocalModels {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10))
                            }
                            Text("Detect Models")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                if let err = state.localDiscoveryError {
                    Divider().padding(.leading, 14)
                    Text(err)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                } else if !state.discoveredLocalModels.isEmpty {
                    Divider().padding(.leading, 14)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(state.discoveredLocalModels, id: \.self) { mid in
                                Button {
                                    HapticsEngine.lightTap()
                                    customModelDraft = mid
                                    state.setLocalCustomModel(mid)
                                    if state.provider == .local { state.setModel(mid) }
                                    if state.translationAIProvider == .local { state.setTranslationAIModel(mid) }
                                } label: {
                                    Text(mid)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))

            Text("Run strong offline models like Hy-MT3, TranslateGemma, Qwen 3.5, or Gemma 4 privately on Apple Silicon with zero API cost.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.leading, 4)
        }
    }
}
