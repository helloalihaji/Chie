import AppKit
import SwiftUI

final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SelectionHUDState: ObservableObject {
    @Published var sourceText: String = ""
    @Published var sourceLanguage: AIResponseLanguage?
    @Published var targetLanguage: AIResponseLanguage?
    @Published var tone: TranslationTone = .casual
    @Published var origin: TranslationOrigin = .offline
    @Published var translatedText: String = ""
    @Published var isStreaming: Bool = false
    @Published var isRefiningWithAI: Bool = false
    @Published var canRefineWithAI: Bool = false
    @Published var dictionaryEntry: DictionaryEntry?
    @Published var appContext: FrontmostAppContext?
    @Published var needsAccessibility: Bool = false
    @Published var errorMessage: String?
}

@MainActor
final class SelectionTranslateHUDController {
    private let hudState = SelectionHUDState()
    private weak var appState: AppState?
    private let engine: TranslationEngine
    private let store: TranslationModelStore
    private let dictionaryEngine: DictionaryEngine
    private var panel: NonActivatingHUDPanel?
    private var hostingView: NSHostingView<SelectionTranslateHUDView>?
    private var activeTask: Task<Void, Never>?
    private var outsideClickGlobalMonitor: Any?
    private var outsideClickLocalMonitor: Any?
    private var escGlobalMonitor: Any?
    private var escLocalMonitor: Any?
    private var anchorPoint: NSPoint = .zero

    init(
        appState: AppState? = nil,
        engine: TranslationEngine = .shared,
        store: TranslationModelStore = .shared,
        dictionaryEngine: DictionaryEngine = .shared
    ) {
        self.appState = appState
        self.engine = engine
        self.store = store
        self.dictionaryEngine = dictionaryEngine
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func triggerFromOptionHold(tone: TranslationTone = .casual) {
        anchorPoint = NSEvent.mouseLocation
        let capturedContext = FrontmostAppContext.captureCurrent()

        if !NSApp.isActive && !SystemSelectionReader.hasAccessibilityPermission() {
            showAccessibilityPrompt()
            return
        }

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            guard let selected = await SystemSelectionReader.captureSelectedText(),
                  !selected.isEmpty else {
                return
            }
            guard !Task.isCancelled else { return }
            await self.translateAndDisplay(text: selected, tone: tone, appContext: capturedContext)
        }
    }

    func cycleToneAndRetranslate() {
        let nextTone: TranslationTone
        switch hudState.tone {
        case .auto: nextTone = .casual
        case .casual: nextTone = .formal
        case .formal: nextTone = .auto
        }
        let text = hudState.sourceText
        let ctx = hudState.appContext
        guard !text.isEmpty else { return }
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.translateAndDisplay(text: text, tone: nextTone, appContext: ctx)
        }
    }

    func refineCurrentWithAI() {
        guard let appState,
              let creds = appState.resolveTranslationAICredentials(),
              let src = hudState.sourceLanguage,
              let tgt = hudState.targetLanguage,
              !hudState.sourceText.isEmpty else { return }

        let text = hudState.sourceText
        let tone = hudState.tone
        let ctx = hudState.appContext
        let req = AITranslationRequest(
            text: text,
            source: src,
            target: tgt,
            controls: appState.currentControlOptions(for: tgt, toneOverride: tone),
            style: appState.translationStylePreset,
            glossary: appState.translationGlossary,
            appContext: ctx,
            polishPersianTypography: appState.translationPolishPersianTypography
        )
        let aiService = appState.aiTranslationService

        activeTask?.cancel()
        hudState.isRefiningWithAI = true
        hudState.errorMessage = nil
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await aiService.streamTranslate(
                    request: req,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    model: creds.model,
                    localBaseURL: creds.localBaseURL
                ) { [weak self] partial in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.hudState.translatedText = partial
                        self.hudState.origin = .ai(provider: creds.provider, model: creds.model)
                        self.resizeAndPositionPanel()
                    }
                }
                guard !Task.isCancelled else { return }
                self.hudState.translatedText = res.translated
                self.hudState.origin = .ai(provider: creds.provider, model: creds.model)
                self.hudState.isRefiningWithAI = false
                self.resizeAndPositionPanel()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.hudState.isRefiningWithAI = false
                self.hudState.errorMessage = error.localizedDescription
                self.resizeAndPositionPanel()
            }
        }
    }

    func translateAndDisplay(
        text: String,
        tone: TranslationTone = .casual,
        appContext: FrontmostAppContext? = nil
    ) async {
        let installed = store.installedLanguages()
        let pair = QuickSelectionRouting.resolvePair(for: text, installed: installed)
        let engineMode = appState?.translationEngineMode ?? .offline
        let aiCreds = appState?.resolveTranslationAICredentials()
        let wantsDirectAI = engineMode == .aiOnly && aiCreds != nil
        let wantsHybridAI = engineMode == .hybrid && aiCreds != nil
        let showDict = appState?.translationShowDictionary ?? true

        hudState.needsAccessibility = false
        hudState.sourceText = text
        hudState.sourceLanguage = pair.source
        hudState.targetLanguage = pair.target
        hudState.tone = tone
        hudState.appContext = appContext
        hudState.canRefineWithAI = aiCreds != nil
        hudState.dictionaryEntry = nil
        hudState.isRefiningWithAI = false
        hudState.errorMessage = nil

        if !wantsDirectAI {
            guard installed.contains(pair.source), installed.contains(pair.target) else {
                let missing = [pair.source, pair.target]
                    .filter { !installed.contains($0) }
                    .map(\.name)
                    .joined(separator: ", ")
                hudState.translatedText = ""
                hudState.isStreaming = false
                hudState.errorMessage = "Download offline pack in Settings: \(missing)"
                showPanel(at: anchorPoint)
                return
            }
        }

        hudState.translatedText = ""
        hudState.isStreaming = true
        hudState.origin = wantsDirectAI && aiCreds != nil
            ? .ai(provider: aiCreds!.provider, model: aiCreds!.model)
            : .offline
        showPanel(at: anchorPoint)

        let dictTask: Task<DictionaryEntry?, Never>? = (showDict && DictionaryEngine.shouldEnrichTranslation(text: text, source: pair.source, target: pair.target))
            ? Task { [dictionaryEngine] in
                let res = await dictionaryEngine.lookup(text, maxRelated: 2)
                return res.didYouMean ? nil : res.primary
            }
            : nil

        do {
            if wantsDirectAI, let creds = aiCreds, let appState {
                let req = AITranslationRequest(
                    text: text,
                    source: pair.source,
                    target: pair.target,
                    controls: appState.currentControlOptions(for: pair.target, toneOverride: tone),
                    style: appState.translationStylePreset,
                    glossary: appState.translationGlossary,
                    appContext: appContext,
                    polishPersianTypography: appState.translationPolishPersianTypography
                )
                let res = try await appState.aiTranslationService.streamTranslate(
                    request: req,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    model: creds.model,
                    localBaseURL: creds.localBaseURL
                ) { [weak self] partial in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.hudState.translatedText = partial
                        self.resizeAndPositionPanel()
                    }
                }
                guard !Task.isCancelled else { return }
                hudState.translatedText = res.translated
                hudState.origin = .ai(provider: creds.provider, model: creds.model)
                hudState.isStreaming = false
                hudState.dictionaryEntry = await dictTask?.value
                resizeAndPositionPanel()
                return
            }

            let offlineConfig: OfflineTranslationConfig
            if let appState {
                offlineConfig = appState.currentOfflineConfig(for: pair.target, toneOverride: tone, liveTyping: false)
            } else {
                var cfg = OfflineTranslationConfig()
                cfg.controls.tone = tone
                cfg.beam = 6
                offlineConfig = cfg
            }

            let res = try await engine.translate(
                text: text,
                source: pair.source,
                target: pair.target,
                config: offlineConfig
            ) { [weak self] partial in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.hudState.translatedText = partial
                    self.resizeAndPositionPanel()
                }
            }
            guard !Task.isCancelled else { return }
            hudState.translatedText = res.translated
            hudState.origin = res.origin
            hudState.isStreaming = false
            hudState.dictionaryEntry = await dictTask?.value
            resizeAndPositionPanel()

            if wantsHybridAI, let creds = aiCreds, let appState {
                hudState.isRefiningWithAI = true
                let req = AITranslationRequest(
                    text: text,
                    source: pair.source,
                    target: pair.target,
                    controls: appState.currentControlOptions(for: pair.target, toneOverride: tone),
                    style: appState.translationStylePreset,
                    glossary: appState.translationGlossary,
                    appContext: appContext,
                    polishPersianTypography: appState.translationPolishPersianTypography
                )
                do {
                    let aiRes = try await appState.aiTranslationService.streamTranslate(
                        request: req,
                        provider: creds.provider,
                        apiKey: creds.apiKey,
                        model: creds.model,
                        localBaseURL: creds.localBaseURL
                    ) { [weak self] partial in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.hudState.translatedText = partial
                            self.hudState.origin = .ai(provider: creds.provider, model: creds.model)
                            self.resizeAndPositionPanel()
                        }
                    }
                    guard !Task.isCancelled else { return }
                    hudState.translatedText = aiRes.translated
                    hudState.origin = .ai(provider: creds.provider, model: creds.model)
                    hudState.isRefiningWithAI = false
                    resizeAndPositionPanel()
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    hudState.isRefiningWithAI = false
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            hudState.isStreaming = false
            hudState.isRefiningWithAI = false
            hudState.errorMessage = error.localizedDescription
            resizeAndPositionPanel()
        }
    }

    private func showAccessibilityPrompt() {
        hudState.needsAccessibility = true
        hudState.sourceLanguage = nil
        hudState.targetLanguage = nil
        hudState.translatedText = ""
        hudState.isStreaming = false
        hudState.errorMessage = nil
        showPanel(at: anchorPoint)
    }

    func dismiss() {
        activeTask?.cancel()
        activeTask = nil
        removeDismissMonitors()
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NonActivatingHUDPanel {
        if let panel { return panel }

        let p = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.animationBehavior = .utilityWindow

        let root = SelectionTranslateHUDView(
            state: hudState,
            onRequestAccessibility: { [weak self] in
                self?.dismiss()
                SystemSelectionReader.requestAccessibilityPermission()
            },
            onClose: { [weak self] in
                self?.dismiss()
            },
            onCycleTone: { [weak self] in
                HapticsEngine.lightTap()
                self?.cycleToneAndRetranslate()
            },
            onRefineWithAI: { [weak self] in
                HapticsEngine.lightTap()
                self?.refineCurrentWithAI()
            }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        p.contentView = hosting
        self.hostingView = hosting
        self.panel = p
        return p
    }

    private func showPanel(at point: NSPoint) {
        anchorPoint = point
        let p = ensurePanel()
        resizeAndPositionPanel()
        p.orderFrontRegardless()
        installDismissMonitors()
    }

    private func resizeAndPositionPanel() {
        guard let panel, let hostingView else { return }
        let width = preferredWidth()
        let height: CGFloat
        if hudState.needsAccessibility {
            height = 56
        } else if let err = hudState.errorMessage {
            height = measuredCardHeight(for: err, width: width, fontSize: 11, lineSpacing: 2)
        } else if hudState.translatedText.isEmpty {
            height = 66
        } else {
            height = measuredCardHeight(for: hudState.translatedText, width: width, fontSize: 13.5, lineSpacing: 3.5)
        }

        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchorPoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = round(anchorPoint.x - width / 2)
        var y = round(anchorPoint.y + 18)
        if y + height > visible.maxY - 12 {
            y = round(anchorPoint.y - height - 18)
        }
        x = min(max(x, visible.minX + 12), visible.maxX - width - 12)
        y = min(max(y, visible.minY + 12), visible.maxY - height - 12)

        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    private func measuredCardHeight(for text: String, width: CGFloat, fontSize: CGFloat, lineSpacing: CGFloat) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
            .paragraphStyle: paragraph
        ]
        let textWidth = max(120, width - 26)
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        // Header (20) + spacing (6) + vertical padding (18) + breathing room (8) + optional dictionary strip
        let dictExtra: CGFloat = hudState.dictionaryEntry != nil ? 38 : 0
        let total = ceil(rect.height) + 52 + dictExtra
        return min(260, max(66, total))
    }

    private func preferredWidth() -> CGFloat {
        if hudState.needsAccessibility { return 305 }
        let count = hudState.translatedText.count
        if hudState.dictionaryEntry != nil { return max(310, count <= 75 ? 320 : 375) }
        if count <= 28 { return 260 }
        if count <= 75 { return 320 }
        return 375
    }

    private func installDismissMonitors() {
        removeDismissMonitors()

        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clickMask) { [weak self] _ in
            let mouse = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                guard let self, let frame = self.panel?.frame, self.isVisible else { return }
                if !frame.contains(mouse) {
                    self.dismiss()
                }
            }
        }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: clickMask) { [weak self] event in
            guard let self, let panel = self.panel, self.isVisible else { return event }
            if event.window !== panel {
                self.dismiss()
            }
            return event
        }

        escGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor [weak self] in
                    self?.dismiss()
                }
            }
        }
        escLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, self?.isVisible == true {
                self?.dismiss()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = outsideClickGlobalMonitor { NSEvent.removeMonitor(m) }
        if let m = outsideClickLocalMonitor { NSEvent.removeMonitor(m) }
        if let m = escGlobalMonitor { NSEvent.removeMonitor(m) }
        if let m = escLocalMonitor { NSEvent.removeMonitor(m) }
        outsideClickGlobalMonitor = nil
        outsideClickLocalMonitor = nil
        escGlobalMonitor = nil
        escLocalMonitor = nil
    }
}

struct SelectionTranslateHUDView: View {
    @ObservedObject var state: SelectionHUDState
    let onRequestAccessibility: () -> Void
    let onClose: () -> Void
    var onCycleTone: () -> Void = {}
    var onRefineWithAI: () -> Void = {}

    var body: some View {
        Group {
            if state.needsAccessibility {
                accessibilityPrompt
            } else {
                translationContent
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var accessibilityPrompt: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Accessibility needed")
                    .font(.system(size: 11, weight: .semibold))
                Text("Allow Hover to read selected text")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(action: onRequestAccessibility) {
                Text("Allow")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .overlay { TabClickHandler(onLeftClick: onRequestAccessibility) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var translationContent: some View {
        let target = state.targetLanguage ?? .persian
        let textDir: LayoutDirection = target.isRTL ? .rightToLeft : TextFlow.direction(for: state.translatedText)
        let badge = "\(state.sourceLanguage?.isoCode.uppercased() ?? "AUTO") → \(target.isoCode.uppercased())"

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(badge)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.08), in: Capsule())

                Text(state.origin.badgeTitle)
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(state.origin.isAI ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        (state.origin.isAI ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.05)),
                        in: Capsule()
                    )

                if !state.sourceText.isEmpty {
                    Button(action: onCycleTone) {
                        Text(state.tone.title)
                            .font(.system(size: 8.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .overlay { TabClickHandler(onLeftClick: onCycleTone) }
                    .help("Cycle register (Auto / Casual / Formal)")
                }

                if state.isStreaming || state.isRefiningWithAI {
                    ProgressView().controlSize(.mini)
                }

                Spacer(minLength: 4)

                if state.canRefineWithAI && !state.translatedText.isEmpty && !state.isRefiningWithAI {
                    Button(action: onRefineWithAI) {
                        HStack(spacing: 2.5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 8.5, weight: .semibold))
                            if !state.origin.isAI {
                                Text("AI")
                                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                            }
                        }
                        .foregroundStyle(state.origin.isAI ? Color.accentColor : Color.primary)
                        .padding(.horizontal, 5.5)
                        .frame(height: 20)
                        .background(Color.accentColor.opacity(state.origin.isAI ? 0.14 : 0.22), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .overlay { TabClickHandler(onLeftClick: onRefineWithAI) }
                    .help("Refine translation with AI")
                }

                if !state.translatedText.isEmpty {
                    ChoreographedCopyButton(
                        title: nil,
                        idleSymbol: "doc.on.doc",
                        cornerRadius: 5,
                        height: 20,
                        useTabClickOverlay: true
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(state.translatedText, forType: .string)
                    }
                    .help("Copy")
                }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(HoverButtonStyle(cornerRadius: 5))
                .overlay { TabClickHandler(onLeftClick: onClose) }
                .foregroundStyle(.tertiary)
            }

            if let error = state.errorMessage {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if state.translatedText.isEmpty && state.isStreaming {
                Text("Translating…")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            } else {
                let displayText = TextFlow.bidiDisplayString(state.translatedText, direction: textDir)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(displayText)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(.primary)
                            .lineSpacing(3.5)
                            .multilineTextAlignment(.leading)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, textDir)

                        if let dict = state.dictionaryEntry {
                            hudDictionaryStrip(dict)
                        }
                    }
                }
                .frame(maxHeight: 195)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func hudDictionaryStrip(_ entry: DictionaryEntry) -> some View {
        let meaningsPreview = entry.meanings.prefix(4).joined(separator: " · ")
        let meaningsDir: LayoutDirection = entry.direction == .enToFa ? .rightToLeft : .leftToRight
        return VStack(alignment: .leading, spacing: 2.5) {
            Divider().overlay(Color.white.opacity(0.08))
            HStack(spacing: 5) {
                Text(entry.word)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !entry.pronunciation.isEmpty {
                    Text(entry.pronunciation)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if !entry.partOfSpeech.isEmpty {
                    Text(entry.partOfSpeech)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            if !meaningsPreview.isEmpty {
                Text(TextFlow.bidiDisplayString(meaningsPreview, direction: meaningsDir))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, meaningsDir)
            }
        }
        .padding(.top, 2)
    }
}
