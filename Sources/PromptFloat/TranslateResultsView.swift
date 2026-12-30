import AppKit
import SwiftUI

struct TranslateResultsView: View {
    @ObservedObject var state: AppState
    var onDoubleClickHeader: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var resultHovered = false
    @State private var showFullDictionaryDetails = false
    @State private var copiedAlternativeID: String?

    private var result: TranslationResult { state.translationResult }

    var body: some View {
        Group {
            if !result.missingLanguages.isEmpty {
                missingLanguagesView(result.missingLanguages)
            } else if let error = result.errorMessage, result.translatedText.isEmpty {
                errorBanner(error)
            } else if !result.sourceText.isEmpty {
                translatedOutputView
            } else {
                WindowDragRegion(onDoubleClick: onDoubleClickHeader)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var translatedOutputView: some View {
        let target = result.targetLanguage ?? state.translateTarget
        let textDir: LayoutDirection = target.isRTL ? .rightToLeft : TextFlow.dominantDirection(for: result.translatedText)
        let displayText = TextFlow.bidiDisplayString(result.translatedText, direction: textDir)

        return ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                if !result.translatedText.isEmpty || result.isRefiningWithAI {
                    resultMetaBar
                }

                if result.translatedText.isEmpty && result.isStreaming {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(result.origin.isAI ? "Translating with \(result.origin.badgeTitle)…" : "Translating…")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(displayText)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.primary)
                        .lineSpacing(3.5)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, textDir)
                }

                if let error = result.errorMessage, !result.translatedText.isEmpty {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }

                if let back = result.backTranslation, !back.isEmpty {
                    backTranslationStrip(back)
                }

                if let enrichment = result.enrichment,
                   (!enrichment.alternatives.isEmpty || enrichment.nuanceNote != nil) {
                    enrichmentCard(enrichment, targetDir: textDir)
                }

                if let dict = result.dictionaryEntry {
                    dictionaryCard(dict)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { hovering in
            withAnimation(MotionCurves.resolved(MotionCurves.outFast, reduceMotion: reduceMotion)) {
                resultHovered = hovering
            }
        }
    }

    private var resultMetaBar: some View {
        HStack(spacing: 5) {
            HStack(spacing: 4) {
                Text(result.origin.badgeTitle)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(result.origin.isAI ? Color.accentColor : Color.secondary)
                if let ms = result.durationMs, !result.isStreaming, !result.isRefiningWithAI {
                    Text("\(ms)ms")
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if result.isRefiningWithAI {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                (result.origin.isAI ? Color.accentColor.opacity(0.14) : Color.white.opacity(0.06)),
                in: Capsule()
            )

            Spacer(minLength: 4)

            if state.canUseAIForTranslation && !result.translatedText.isEmpty {
                microActionButton(
                    title: result.origin.isAI ? "Re-run" : "Refine",
                    symbol: "sparkles",
                    isActive: result.origin.isAI,
                    isLoading: result.isRefiningWithAI
                ) {
                    HapticsEngine.lightTap()
                    state.refineCurrentTranslationWithAI()
                }
                .help("Upgrade translation with AI")

                microActionButton(
                    title: "Alt",
                    symbol: "text.badge.star",
                    isActive: result.enrichment != nil,
                    isLoading: result.isLoadingEnrichment
                ) {
                    HapticsEngine.lightTap()
                    state.loadTranslationAlternatives()
                }
                .help("Show phrasing alternatives & nuance")
            }

            if !result.translatedText.isEmpty {
                microActionButton(
                    title: "Check",
                    symbol: "arrow.uturn.backward",
                    isActive: result.backTranslation != nil,
                    isLoading: result.isLoadingBackTranslation
                ) {
                    HapticsEngine.lightTap()
                    state.runBackTranslationCheck()
                }
                .help("Back-translate to verify meaning")

                ChoreographedCopyButton(
                    title: nil,
                    idleSymbol: "doc.on.doc",
                    cornerRadius: 6,
                    height: 20,
                    useTabClickOverlay: true
                ) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.translatedText, forType: .string)
                }
                .opacity(resultHovered ? 0.98 : 0.62)
                .help("Copy translation")
            }
        }
    }

    private func microActionButton(
        title: String,
        symbol: String,
        isActive: Bool,
        isLoading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 8.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
            }
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(
                (isActive ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.06)),
                in: Capsule()
            )
        }
        .buttonStyle(HoverButtonStyle(cornerRadius: 10))
        .overlay { TabClickHandler(onLeftClick: action) }
        .opacity(resultHovered || isActive || isLoading ? 0.98 : 0.55)
    }

    private func backTranslationStrip(_ back: String) -> some View {
        let src = result.sourceLanguage ?? .english
        let dir: LayoutDirection = src.isRTL ? .rightToLeft : TextFlow.dominantDirection(for: back)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Back-translation (\(src.name))")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.tertiary)
            Text(TextFlow.bidiDisplayString(back, direction: dir))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, dir)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75)
        }
    }

    private func enrichmentCard(_ enrichment: TranslationEnrichment, targetDir: LayoutDirection) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(enrichment.alternatives) { alt in
                let isCopied = copiedAlternativeID == alt.id
                let copyAlt = {
                    HapticsEngine.lightTap()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(alt.text, forType: .string)
                    copiedAlternativeID = alt.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if copiedAlternativeID == alt.id { copiedAlternativeID = nil }
                    }
                }
                Button(action: copyAlt) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(alt.label)
                                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(isCopied ? Color.green : Color.accentColor)
                            Spacer()
                            Text(isCopied ? "Copied" : "Click to copy")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                        }
                        Text(TextFlow.bidiDisplayString(alt.text, direction: targetDir))
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, targetDir)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(HoverButtonStyle(cornerRadius: 7))
                .overlay { TabClickHandler(onLeftClick: copyAlt) }
            }

            if let note = enrichment.nuanceNote {
                let noteDir = TextFlow.dominantDirection(for: note)
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1.5)
                    Text(TextFlow.bidiDisplayString(note, direction: noteDir))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, noteDir)
                }
                .padding(.horizontal, 4)
                .padding(.top, 1)
            }
        }
    }

    private func dictionaryCard(_ entry: DictionaryEntry) -> some View {
        let meaningsDir: LayoutDirection = entry.direction == .enToFa ? .rightToLeft : .leftToRight
        let hasDetails = !entry.englishDefinitions.isEmpty || !entry.examples.isEmpty

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "book.closed")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(entry.word)
                    .font(.system(size: 11, weight: .semibold))
                if !entry.pronunciation.isEmpty {
                    Text(entry.pronunciation)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if !entry.partOfSpeech.isEmpty {
                    Text(entry.partOfSpeech)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if hasDetails {
                    Button {
                        showFullDictionaryDetails.toggle()
                    } label: {
                        Text(showFullDictionaryDetails ? "Less" : "More")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !entry.meanings.isEmpty {
                let text = entry.meanings.prefix(showFullDictionaryDetails ? 8 : 4).joined(separator: " · ")
                Text(TextFlow.bidiDisplayString(text, direction: meaningsDir))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, meaningsDir)
            }

            if showFullDictionaryDetails {
                if let def = entry.englishDefinitions.first {
                    Text(def.pos.isEmpty ? def.text : "\(def.pos) \(def.text)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
                if let ex = entry.examples.first {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("“\(ex.text)”")
                            .font(.system(size: 10.5))
                            .italic()
                            .foregroundStyle(.secondary)
                        if !ex.translation.isEmpty {
                            let exDir = TextFlow.dominantDirection(for: ex.translation)
                            Text(TextFlow.bidiDisplayString(ex.translation, direction: exDir))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .environment(\.layoutDirection, exDir)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75)
        }
    }

    private func missingLanguagesView(_ missing: [AIResponseLanguage]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(missing) { lang in
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(lang.name) offline pack (~17 MB)")
                                .font(.system(size: 11.5, weight: .medium))
                            if let err = state.translationDownloadErrors[lang] {
                                Text(err)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        if let progress = state.downloadingTranslationLanguages[lang] {
                            HStack(spacing: 5) {
                                ProgressView(value: progress, total: 1.0)
                                    .progressViewStyle(.linear)
                                    .frame(width: 72)
                                Text("\(Int((progress * 100).rounded()))%")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button {
                                    state.cancelTranslationDownload(lang)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(HoverButtonStyle(cornerRadius: 5))
                                .foregroundStyle(.secondary)
                            }
                        } else {
                            Button {
                                HapticsEngine.lightTap()
                                state.downloadTranslationLanguage(lang)
                            } label: {
                                Text("Download")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 9)
                                    .frame(height: 22)
                                    .background(Color.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Translation failed", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

struct TranslateBottomBar: View {
    @ObservedObject var state: AppState
    let onOpenSettings: () -> Void
    let onOpenLanguages: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var toneNamespace
    @State private var swapRotation: Double = 0

    private var result: TranslationResult { state.translationResult }

    var body: some View {
        let resolvedSrc = result.sourceLanguage
        let resolvedDst = result.targetLanguage ?? state.translateTarget

        HStack(spacing: 3) {
            sourceMenu(resolvedSource: resolvedSrc)

            Button {
                HapticsEngine.lightTap()
                if !reduceMotion {
                    withAnimation(MotionCurves.out) { swapRotation += 180 }
                }
                state.swapTranslationLanguages()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 9.5, weight: .medium))
                    .rotationEffect(.degrees(swapRotation))
                    .frame(width: 19, height: 24)
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 6))
            .foregroundStyle(.secondary)
            .help("Swap languages")

            targetMenu(resolvedTarget: resolvedDst)

            Spacer(minLength: 2)

            engineStyleMenu

            toneControl

            modeSwitchButton

            Button {
                HapticsEngine.lightTap()
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .regular))
                    .frame(width: 22, height: 24)
                    .contentShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 6))
            .overlay {
                TabClickHandler(onLeftClick: {
                    HapticsEngine.lightTap()
                    onOpenSettings()
                })
            }
            .foregroundStyle(.secondary)
            .help("Settings")
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func sourceMenu(resolvedSource: AIResponseLanguage?) -> some View {
        let labelText: String = {
            switch state.translateSource {
            case .auto:
                if let resolvedSource, !result.sourceText.isEmpty {
                    return "Auto · \(resolvedSource.isoCode.uppercased())"
                }
                return "Auto"
            case .language(let lang):
                return lang.name
            }
        }()

        let installed = AIResponseLanguage.allCases.filter { state.installedTranslationLanguages.contains($0) }
        let downloadable = AIResponseLanguage.allCases.filter { !state.installedTranslationLanguages.contains($0) }

        return Menu {
            Button {
                state.setTranslateSource(.auto)
            } label: {
                state.translateSource == .auto ? Label("Auto Detect", systemImage: "checkmark") : Label("Auto Detect", systemImage: "sparkle")
            }
            Divider()
            Section("Installed") {
                ForEach(installed) { lang in
                    Button {
                        state.setTranslateSource(.language(lang))
                    } label: {
                        if state.translateSource == .language(lang) {
                            Label("\(lang.name) (\(lang.nativeName))", systemImage: "checkmark")
                        } else {
                            Text("\(lang.name) (\(lang.nativeName))")
                        }
                    }
                }
            }
            if !downloadable.isEmpty {
                Divider()
                Section("Downloadable (~17 MB)") {
                    ForEach(downloadable) { lang in
                        Button {
                            state.setTranslateSource(.language(lang))
                        } label: {
                            Label(lang.name, systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
        } label: {
            languagePill(title: labelText, isAuto: state.translateSource == .auto)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Source language")
    }

    private func targetMenu(resolvedTarget: AIResponseLanguage) -> some View {
        let isAutoFlipped = state.translateSource == .auto && !result.sourceText.isEmpty && resolvedTarget != state.translateTarget
        let labelText = isAutoFlipped ? resolvedTarget.name : state.translateTarget.name
        let installed = AIResponseLanguage.allCases.filter { state.installedTranslationLanguages.contains($0) }
        let downloadable = AIResponseLanguage.allCases.filter { !state.installedTranslationLanguages.contains($0) }

        return Menu {
            Section("Installed") {
                ForEach(installed) { lang in
                    Button {
                        state.setTranslateTarget(lang)
                    } label: {
                        if state.translateTarget == lang {
                            Label("\(lang.name) (\(lang.nativeName))", systemImage: "checkmark")
                        } else {
                            Text("\(lang.name) (\(lang.nativeName))")
                        }
                    }
                }
            }
            if !downloadable.isEmpty {
                Divider()
                Section("Downloadable (~17 MB)") {
                    ForEach(downloadable) { lang in
                        Button {
                            state.setTranslateTarget(lang)
                        } label: {
                            Label(lang.name, systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
            Divider()
            Button("Manage Offline Packs…", action: onOpenLanguages)
        } label: {
            languagePill(title: labelText, isAuto: false)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Target language")
    }

    private func languagePill(title: String, isAuto: Bool) -> some View {
        HStack(spacing: 3.5) {
            if isAuto {
                Image(systemName: "sparkle")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6.5)
        .frame(height: 23)
        .background(Color.white.opacity(0.075), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    private var engineStyleMenu: some View {
        let symbol: String = {
            switch state.translationEngineMode {
            case .offline: return "cpu"
            case .hybrid: return "sparkles"
            case .aiOnly: return "bolt.fill"
            }
        }()
        let isEnhanced = state.translationEngineMode != .offline

        return Menu {
            Section("Translation Engine") {
                ForEach(TranslationEngineMode.allCases) { item in
                    Button {
                        state.setTranslationEngineMode(item)
                    } label: {
                        if state.translationEngineMode == item {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            }
            Divider()
            Section("Style Preset") {
                ForEach(TranslationStylePreset.allCases) { preset in
                    Button {
                        state.setTranslationStylePreset(preset)
                    } label: {
                        if state.translationStylePreset == preset {
                            Label(preset.title, systemImage: "checkmark")
                        } else {
                            Text(preset.title)
                        }
                    }
                }
            }
            Divider()
            Button {
                state.setTranslationPluralYou(!state.translationPluralYou)
            } label: {
                if state.translationPluralYou {
                    Label("Polite / Plural You (شما)", systemImage: "checkmark")
                } else {
                    Text("Polite / Plural You (شما)")
                }
            }
            Button {
                state.setTranslationPivotNonEnglish(!state.translationPivotNonEnglish)
            } label: {
                if state.translationPivotNonEnglish {
                    Label("Pivot Non-English via English", systemImage: "checkmark")
                } else {
                    Text("Pivot Non-English via English")
                }
            }
            Divider()
            Button("Glossary & Quality Settings…", action: onOpenSettings)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isEnhanced ? Color.accentColor : Color.secondary)
                .frame(width: 24, height: 23)
                .background(
                    (isEnhanced ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.06)),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(
                            isEnhanced ? Color.accentColor.opacity(0.32) : Color.white.opacity(0.06),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Engine: \(state.translationEngineMode.title) · Style: \(state.translationStylePreset.title)")
    }

    private var toneControl: some View {
        HStack(spacing: 1) {
            ForEach(TranslationTone.allCases) { tone in
                let isSelected = state.translateTone == tone
                let action = {
                    if !isSelected { HapticsEngine.lightTap() }
                    withAnimation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion)) {
                        state.setTranslateTone(tone)
                    }
                }
                Button(action: action) {
                    Text(tone.title)
                        .font(.system(size: 9.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 5.5)
                        .frame(height: 19)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.white.opacity(0.145))
                                    .matchedGeometryEffect(id: "activeToneCapsule", in: toneNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .overlay { TabClickHandler(onLeftClick: action) }
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .fixedSize()
        .help("Register: Auto, Casual, or Formal")
    }

    private var modeSwitchButton: some View {
        let action = {
            HapticsEngine.lightTap()
            withAnimation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion)) {
                state.setMode(.ask)
            }
            NotificationCenter.default.post(name: .promptFloatFocusInput, object: nil)
        }
        return Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9, weight: .medium))
                Text("Ask")
                    .font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 6.5)
            .frame(height: 23)
            .background(Color.white.opacity(0.06), in: Capsule())
            .foregroundStyle(.secondary)
            .fixedSize()
        }
        .buttonStyle(HoverButtonStyle(cornerRadius: 11.5))
        .overlay { TabClickHandler(onLeftClick: action) }
        .fixedSize()
        .help("Switch to Ask AI")
    }
}
