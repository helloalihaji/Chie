import SwiftUI

enum SettingsPage: Int, CaseIterable, Identifiable {
    case languages
    case general

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .languages: return "Translate"
        case .general: return "Ask AI"
        }
    }

    var symbol: String {
        switch self {
        case .languages: return "globe"
        case .general: return "sparkles"
        }
    }

    var badgeColor: Color {
        switch self {
        case .languages: return Color(nsColor: .systemTeal)
        case .general: return Color(nsColor: .systemBlue)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var sidebarNamespace
    @Namespace private var providerNamespace

    @State private var apiKeys: [AIProvider: String]
    @State private var revealedProviders: Set<AIProvider> = []
    @State private var keyStatus: [AIProvider: String] = [:]
    @State private var recentlySavedProvider: AIProvider?
    @State private var showModelWheelPopover = false
    @State private var selectedPage: SettingsPage
    @State private var hasAccessibility: Bool = SystemSelectionReader.hasAccessibilityPermission()

    init(state: AppState, initialPage: SettingsPage = .languages) {
        self.state = state
        _apiKeys = State(initialValue: Dictionary(
            uniqueKeysWithValues: AIProvider.allCases.map { ($0, state.currentAPIKey(for: $0)) }
        ))
        _selectedPage = State(initialValue: initialPage)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 680, height: 480)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(nsColor: .systemTeal), Color(nsColor: .systemBlue)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "globe")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Chie")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Settings")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ForEach(SettingsPage.allCases) { page in
                sidebarRow(page)
            }

            Spacer()

            activeStatusCard
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 10)
        .frame(width: 184)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.03))
    }

    private func sidebarRow(_ page: SettingsPage) -> some View {
        let isSelected = selectedPage == page
        return Button {
            if !isSelected { HapticsEngine.lightTap() }
            withAnimation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion)) {
                selectedPage = page
            }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(page.badgeColor)
                    Image(systemName: page.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 21, height: 21)

                Text(page.title)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor)
                        .matchedGeometryEffect(id: "sidebarHighlight", in: sidebarNamespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(HoverButtonStyle(cornerRadius: 7, hoverOpacity: isSelected ? 0 : 0.06))
    }

    private var activeStatusCard: some View {
        let isConfigured = state.hasAPIKey
        let activeModelTitle = state.provider.models.first(where: { $0.id == state.model })?.title ?? state.model

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6.5, height: 6.5)
                Text("\(state.translationEngineMode.title) · \(state.installedTranslationLanguages.count) langs")
                    .font(.system(size: 10.5, weight: .semibold))
                Spacer()
            }
            Text(isConfigured ? "AI: \(state.provider.title) · \(activeModelTitle)" : "AI: API key not set")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var detailPane: some View {
        switch selectedPage {
        case .languages:
            languagesPage
        case .general:
            generalPage
        }
    }

    // MARK: - Translate / Languages Page

    private var languagesPage: some View {
        let installedCount = state.installedTranslationLanguages.count
        let totalCount = AIResponseLanguage.allCases.count
        let cachedBytes = state.translationModelStore.totalCachedBytes()
        let formattedSize = ByteCountFormatter.string(fromByteCount: cachedBytes, countStyle: .file)
        let summary = cachedBytes > 0
            ? "\(installedCount) of \(totalCount) languages ready · \(formattedSize) cached"
            : "\(installedCount) of \(totalCount) languages ready (EN, FA, VI built-in)"

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader(
                    title: "Translate",
                    subtitle: "Combine instant offline TinyTranslate packs with optional AI refinement, glossary rules, and single-word dictionary enrichment."
                )

                TranslationQualitySettingsSection(state: state)

                GlossarySettingsSection(state: state)

                settingsSection(title: "Quick Translate Selection (Hold ⌥ Option)") {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            settingsRowLabel(
                                title: "Hold Option to translate selected text",
                                subtitle: "FA → EN · EN → FA · VI → FA anywhere on macOS"
                            )
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { state.optionHoldTranslateEnabled },
                                set: { state.setOptionHoldTranslateEnabled($0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        Divider().padding(.leading, 14)

                        HStack(spacing: 12) {
                            settingsRowLabel(
                                title: "Quick translate tone",
                                subtitle: "Register used when holding Option"
                            )
                            Spacer()
                            Picker("", selection: Binding(
                                get: { state.optionHoldTone },
                                set: { state.setOptionHoldTone($0) }
                            )) {
                                ForEach(TranslationTone.allCases) { tone in
                                    Text(tone.title).tag(tone)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 195)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        Divider().padding(.leading, 14)

                        HStack(spacing: 10) {
                            Circle()
                                .fill(hasAccessibility ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hasAccessibility ? "Accessibility permission granted" : "Accessibility permission required to read selected text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(hasAccessibility ? Color.secondary : Color.orange)
                                if !hasAccessibility {
                                    Text("If Chie is already listed, remove it with (−) once and re-add /Applications/Chie.app.")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            if !hasAccessibility {
                                Button {
                                    SystemSelectionReader.requestAccessibilityPermission()
                                } label: {
                                    Text("Grant Access…")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                    }
                }
                .onAppear { hasAccessibility = SystemSelectionReader.hasAccessibilityPermission() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    hasAccessibility = SystemSelectionReader.hasAccessibilityPermission()
                }
                .task(id: hasAccessibility) {
                    guard !hasAccessibility else { return }
                    while !Task.isCancelled && !hasAccessibility {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        hasAccessibility = SystemSelectionReader.hasAccessibilityPermission()
                    }
                }

                settingsSection(title: "Offline Language Packs") {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: "cpu")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.accentColor)
                            Text(summary)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        Divider().padding(.leading, 14)

                        ForEach(Array(AIResponseLanguage.allCases.enumerated()), id: \.element.id) { idx, lang in
                            offlinePackRow(for: lang)
                            if idx < AIResponseLanguage.allCases.count - 1 {
                                Divider().padding(.leading, 14)
                            }
                        }
                    }
                }

                settingsSection(
                    title: "Ask Response Languages (Optional)",
                    footer: "Selected languages appear as quick pills in Ask mode."
                ) {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        ForEach(AIResponseLanguage.allCases) { language in
                            languageToggleButton(for: language)
                        }
                    }
                    .padding(12)
                }
            }
            .padding(20)
        }
    }

    private func offlinePackRow(for lang: AIResponseLanguage) -> some View {
        let isBundled = state.isTranslationLanguageBundled(lang)
        let isInstalled = state.installedTranslationLanguages.contains(lang)
        let progress = state.downloadingTranslationLanguages[lang]
        let errorMsg = state.translationDownloadErrors[lang]

        return HStack(spacing: 10) {
            Text(lang.isoCode.uppercased())
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(isInstalled ? Color.accentColor : Color.secondary)
                .frame(width: 26, height: 20)
                .background(
                    (isInstalled ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(lang.name).font(.system(size: 12, weight: .medium))
                    Text(lang.nativeName).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let errorMsg {
                    Text(errorMsg).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
                }
            }

            Spacer()

            if isBundled {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text("Built-in").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
            } else if let progress {
                HStack(spacing: 7) {
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .frame(width: 88)
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                    Button {
                        state.cancelTranslationDownload(lang)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(HoverButtonStyle(cornerRadius: 5))
                    .foregroundStyle(.secondary)
                }
            } else if isInstalled {
                HStack(spacing: 7) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("Installed").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }
                    Button {
                        HapticsEngine.lightTap()
                        state.deleteTranslationLanguage(lang)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(HoverButtonStyle(cornerRadius: 5))
                    .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    HapticsEngine.lightTap()
                    state.downloadTranslationLanguage(lang)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 10))
                        Text("Download · ~17 MB").font(.system(size: 10.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(HoverButtonStyle(cornerRadius: 6))
                .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7.5)
    }

    private func languageToggleButton(for language: AIResponseLanguage) -> some View {
        let isSelected = state.responseLanguages.contains(language)
        return Button {
            HapticsEngine.lightTap()
            var updated = Set(state.responseLanguages)
            if isSelected { updated.remove(language) } else { updated.insert(language) }
            state.saveResponseLanguages(updated)
        } label: {
            HStack(spacing: 6) {
                Text(language.code)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                    )
                Text(language.name)
                    .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Ask AI Page

    private var generalPage: some View {
        let modelOptions: [ModelOption] = {
            var list = state.provider.models
            if state.provider == .local {
                for discovered in state.discoveredLocalModels where !list.contains(where: { $0.id == discovered }) {
                    list.append(ModelOption(id: discovered, title: discovered, detail: "Discovered on local server"))
                }
                if !state.localCustomModel.isEmpty && !list.contains(where: { $0.id == state.localCustomModel }) {
                    list.insert(ModelOption(id: state.localCustomModel, title: state.localCustomModel, detail: "Custom local model"), at: 0)
                }
            }
            return list
        }()
        let activeModel = modelOptions.first(where: { $0.id == state.model })
            ?? ModelOption(id: state.model, title: state.model, detail: state.provider.companyName)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader(
                    title: "Ask AI",
                    subtitle: "Choose the AI provider and API key used when you switch to Ask mode."
                )

                settingsSection(title: "AI Model") {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            settingsRowLabel(title: "Provider", subtitle: state.provider.companyName)
                            Spacer()
                            HStack(spacing: 5) {
                                ForEach(AIProvider.allCases) { item in
                                    providerPill(item)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        Divider().padding(.leading, 14)

                        HStack(spacing: 12) {
                            settingsRowLabel(title: "Model", subtitle: activeModel.detail)
                            Spacer()
                            Button {
                                showModelWheelPopover.toggle()
                            } label: {
                                HStack(spacing: 6) {
                                    Text(activeModel.title)
                                        .font(.system(size: 11.5, weight: .medium))
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(HoverButtonStyle(cornerRadius: 6))
                            .popover(isPresented: $showModelWheelPopover, arrowEdge: .bottom) {
                                CenterLockedWheelPicker(
                                    header: "\(state.provider.title) models",
                                    options: modelOptions.map {
                                        WheelPickerOption(
                                            id: $0.id,
                                            title: $0.title,
                                            subtitle: $0.detail,
                                            badge: state.provider.supportsImages(model: $0.id) ? "Vision" : ""
                                        )
                                    },
                                    initialID: state.model,
                                    origin: .top,
                                    width: 255,
                                    rowHeight: 34
                                ) { chosen in
                                    showModelWheelPopover = false
                                    state.setModel(chosen)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }

                settingsSection(
                    title: "API Keys",
                    footer: "Keys are stored locally on this Mac and sent only to your chosen provider."
                ) {
                    VStack(spacing: 0) {
                        let cloudProviders = AIProvider.allCases.filter(\.requiresAPIKey)
                        ForEach(Array(cloudProviders.enumerated()), id: \.element.id) { idx, item in
                            providerKeyRow(for: item)
                            if idx < cloudProviders.count - 1 {
                                Divider().padding(.leading, 14)
                            }
                        }
                    }
                }

                LocalServerSettingsSection(state: state)
            }
            .padding(20)
        }
    }

    private func providerPill(_ provider: AIProvider) -> some View {
        let isSelected = state.provider == provider
        let hasKey = state.configuredProviders.contains(provider)
        return Button {
            if !isSelected { HapticsEngine.lightTap() }
            withAnimation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion)) {
                state.setProvider(provider)
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(hasKey ? Color.green : (isSelected ? Color.white.opacity(0.6) : Color.secondary.opacity(0.35)))
                    .frame(width: 6, height: 6)
                Text(provider.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor)
                        .matchedGeometryEffect(id: "activeProviderPill", in: providerNamespace)
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(HoverButtonStyle(cornerRadius: 6, hoverOpacity: isSelected ? 0 : 0.08))
    }

    private func providerKeyRow(for provider: AIProvider) -> some View {
        let isConfigured = state.configuredProviders.contains(provider)
        let currentDraft = (apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let savedKey = state.currentAPIKey(for: provider)
        let hasUnsavedChange = currentDraft != savedKey
        let isRevealed = revealedProviders.contains(provider)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(provider.title).font(.system(size: 12, weight: .medium))
                Text(keyStatus[provider] ?? (isConfigured ? "Configured" : provider.endpointHost))
                    .font(.system(size: 10))
                    .foregroundStyle(isConfigured ? Color.green : Color.secondary)
                    .lineLimit(1)
            }
            .frame(width: 112, alignment: .leading)

            HStack(spacing: 5) {
                Group {
                    if isRevealed {
                        TextField(provider.keyPlaceholder, text: apiKeyBinding(for: provider))
                    } else {
                        SecureField(provider.keyPlaceholder, text: apiKeyBinding(for: provider))
                    }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .onSubmit { saveKey(for: provider) }

                Button {
                    if isRevealed { revealedProviders.remove(provider) } else { revealedProviders.insert(provider) }
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            Button {
                saveKey(for: provider)
            } label: {
                Text(recentlySavedProvider == provider ? "Saved" : "Save")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 52, height: 26)
                    .background(
                        hasUnsavedChange ? Color.accentColor : Color.primary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .foregroundStyle(hasUnsavedChange ? Color.white : Color.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func apiKeyBinding(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { apiKeys[provider] ?? "" },
            set: { apiKeys[provider] = $0 }
        )
    }

    private func saveKey(for provider: AIProvider) {
        let draft = (apiKeys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try state.saveAPIKey(draft, for: provider)
            apiKeys[provider] = draft
            keyStatus[provider] = draft.isEmpty ? "Removed" : "Saved"
            recentlySavedProvider = provider
            HapticsEngine.lightTap()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if recentlySavedProvider == provider { recentlySavedProvider = nil }
                keyStatus.removeValue(forKey: provider)
            }
        } catch {
            keyStatus[provider] = error.localizedDescription
        }
    }

    private func pageHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
    }

    private func settingsSection<Content: View>(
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
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                )

            if let footer {
                Text(footer)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 4)
            }
        }
    }

    private func settingsRowLabel(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12.5, weight: .medium))
            Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}
