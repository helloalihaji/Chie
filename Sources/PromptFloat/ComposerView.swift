import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let promptFloatPastedImage = Notification.Name("PromptFloatPastedImage")
    static let promptFloatFocusInput = Notification.Name("PromptFloatFocusInput")
}

struct ComposerView: View {
    @ObservedObject var state: AppState
    let openSettings: () -> Void
    var openLanguagesSettings: (() -> Void)? = nil
    var resetWindowFrame: () -> Void = {}
    let closePanel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var langCapsuleNamespace

    @State private var hoveredMessageID: UUID?
    @State private var headerHovered = false
    @State private var showAttachmentOptions = false
    @State private var inputHeight: CGFloat = 20
    @State private var deletingAttachmentIDs: Set<UUID> = []
    @State private var hoveredAttachmentID: UUID?
    @State private var sendPopScale: CGFloat = 1.0

    private let bottomID = "conversation-bottom"

    private var hasTopContent: Bool {
        if state.isTranslateMode {
            return !state.translationResult.sourceText.isEmpty
                || !state.translationResult.missingLanguages.isEmpty
                || state.translationResult.errorMessage != nil
                || state.translationImageAttachment != nil
        }
        return !state.messages.isEmpty || state.isSending || state.errorMessage != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            contentPane
                .clipped()

            if hasTopContent {
                Divider()
                    .overlay(Color.white.opacity(0.07))
                    .padding(.horizontal, 12)
            }

            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.085), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: .promptFloatPastedImage)) { note in
            guard let data = note.object as? Data else { return }
            state.addImage(data: data)
        }
        .onExitCommand(perform: closePanel)
    }

    private var header: some View {
        HStack(spacing: 0) {
            WindowDragRegion(onDoubleClick: resetWindowFrame)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button(action: closePanel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .regular))
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 7))
            .overlay { TabClickHandler(onLeftClick: closePanel) }
            .foregroundStyle(.secondary)
            .opacity(headerHovered ? 0.88 : 0.0)
            .padding(.trailing, 8)
            .help("Close (Esc)")
        }
        .frame(height: 22)
        .animation(MotionCurves.resolved(MotionCurves.outFast, reduceMotion: reduceMotion), value: headerHovered)
        .onHover { headerHovered = $0 }
    }

    @ViewBuilder
    private var contentPane: some View {
        if state.isTranslateMode {
            TranslateResultsView(
                state: state,
                onDoubleClickHeader: resetWindowFrame
            )
            .onAppear {
                if !state.input.isEmpty {
                    state.translateNow()
                }
            }
        } else {
            askConversation
        }
    }

    @ViewBuilder
    private var askConversation: some View {
        if state.messages.isEmpty && !state.isSending && state.errorMessage == nil {
            WindowDragRegion(onDoubleClick: resetWindowFrame)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        ForEach(state.messages) { message in
                            messageView(message)
                        }

                        if state.isSending {
                            HStack(spacing: 7) {
                                ProgressView().controlSize(.mini)
                                Text("\(state.provider.title)…")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }

                        if let error = state.errorMessage {
                            errorView(error)
                        }

                        Color.clear.frame(height: 1).id(bottomID)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }
                .onAppear { scrollToBottom(proxy, animated: false) }
                .onChange(of: state.messages.count) { _, _ in scrollToBottom(proxy) }
                .onChange(of: state.isSending) { _, _ in scrollToBottom(proxy) }
                .onChange(of: state.errorMessage) { _, _ in scrollToBottom(proxy) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func messageView(_ message: ChatMessage) -> some View {
        let direction = TextFlow.direction(for: message.text)
        let showActions = hoveredMessageID == message.id

        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 2) {
                VStack(alignment: .leading, spacing: 6) {
                    if !message.attachments.isEmpty {
                        historyAttachments(message.attachments)
                    }
                    if !message.text.isEmpty {
                        RichTextView(markdown: message.text)
                            .environment(\.layoutDirection, direction)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

        case .assistant:
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(message.provider?.title ?? "Ask")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    ChoreographedCopyButton(
                        title: nil,
                        idleSymbol: "doc.on.doc",
                        cornerRadius: 5,
                        height: 20
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.text, forType: .string)
                    }
                    .opacity(showActions ? 0.95 : 0.0)
                    .allowsHitTesting(showActions)
                }
                .environment(\.layoutDirection, .leftToRight)

                RichTextView(markdown: message.text)
                    .environment(\.layoutDirection, direction)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(MotionCurves.resolved(MotionCurves.outFast, reduceMotion: reduceMotion)) {
                    hoveredMessageID = hovering ? message.id : (hoveredMessageID == message.id ? nil : hoveredMessageID)
                }
            }
        }
    }

    private func historyAttachments(_ attachments: [ImageAttachment]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    if let image = AttachmentPreviewCache.image(for: attachment) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 72, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
    }

    private func errorView(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Couldn’t complete the request", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.orange)
            Text(error)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if !state.hasAPIKey {
                Button("Open Settings", action: openSettings)
                    .buttonStyle(HoverButtonStyle(cornerRadius: 6))
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    .controlSize(.mini)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if state.isAskMode && !state.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.attachments) { attachment in
                            DisintegratingRowContainer(
                                isDeleting: deletingAttachmentIDs.contains(attachment.id),
                                onFinishDelete: {
                                    deletingAttachmentIDs.remove(attachment.id)
                                    state.removeAttachment(attachment.id)
                                }
                            ) {
                                attachmentThumbnail(attachment)
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }

            if state.isTranslateMode, let img = state.translationImageAttachment {
                HStack(spacing: 6) {
                    if let nsImg = AttachmentPreviewCache.image(for: img) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Text("Screenshot attached")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        HapticsEngine.lightTap()
                        state.clearTranslationImage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove screenshot")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 4)
            }

            ComposerTextInput(
                text: $state.input,
                measuredHeight: $inputHeight,
                placeholder: state.isTranslateMode ? "Translate text or paste screenshot (⌘V)…" : "Ask anything…",
                onSubmit: {
                    if state.isTranslateMode {
                        if state.translationImageAttachment != nil {
                            state.translateAttachedImage()
                        } else {
                            state.translateNow()
                        }
                    } else if state.canSend {
                        triggerSend()
                    }
                },
                onNewConversation: {
                    HapticsEngine.lightTap()
                    state.clearConversation()
                    NotificationCenter.default.post(name: .promptFloatFocusInput, object: nil)
                },
                onPasteImage: { data in
                    HapticsEngine.lightTap()
                    state.addImage(data: data)
                },
                onCancel: closePanel
            )
            .frame(height: inputHeight)
            .padding(.horizontal, 4)

            if state.isTranslateMode {
                TranslateBottomBar(
                    state: state,
                    onOpenSettings: { (openLanguagesSettings ?? openSettings)() },
                    onOpenLanguages: { (openLanguagesSettings ?? openSettings)() }
                )
            } else {
                askBottomBar
            }
        }
        .animation(MotionCurves.resolved(MotionCurves.outFast, reduceMotion: reduceMotion), value: inputHeight)
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var askBottomBar: some View {
        let backToTranslate = {
            HapticsEngine.lightTap()
            withAnimation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion)) {
                state.setMode(.translate)
            }
            NotificationCenter.default.post(name: .promptFloatFocusInput, object: nil)
        }

        return HStack(spacing: 4) {
            Button(action: backToTranslate) {
                HStack(spacing: 3.5) {
                    Image(systemName: "globe")
                        .font(.system(size: 9.5, weight: .medium))
                    Text("Translate")
                        .font(.system(size: 10, weight: .medium))
                }
                .padding(.horizontal, 8)
                .frame(height: 23)
                .background(Color.white.opacity(0.075), in: Capsule())
                .foregroundStyle(.secondary)
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 11.5))
            .overlay { TabClickHandler(onLeftClick: backToTranslate) }
            .help("Back to Offline Translate")

            WindowDragRegion(onDoubleClick: resetWindowFrame)
                .frame(maxWidth: .infinity, maxHeight: 24)

            if !state.responseLanguages.isEmpty {
                HStack(spacing: 2) {
                    ForEach(state.responseLanguages) { language in
                        let isActive = language.id == state.activeResponseLanguageID
                        let selectLang = {
                            if !isActive { HapticsEngine.lightTap() }
                            withAnimation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion)) {
                                state.selectResponseLanguage(language)
                            }
                        }
                        Button(action: selectLang) {
                            Text(language.code)
                                .font(.system(size: 9.5, weight: isActive ? .semibold : .regular, design: .rounded))
                                .padding(.horizontal, 6.5)
                                .frame(height: 22)
                                .background {
                                    if isActive {
                                        Capsule()
                                            .fill(Color.white.opacity(0.145))
                                            .matchedGeometryEffect(id: "activeLangCapsule", in: langCapsuleNamespace)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(HoverButtonStyle(cornerRadius: 11))
                        .overlay { TabClickHandler(onLeftClick: selectLang) }
                        .foregroundStyle(isActive ? .primary : .secondary)
                        .help("Respond in \(language.name)")
                    }
                }
            }

            Button {
                HapticsEngine.lightTap()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 6))
            .overlay {
                TabClickHandler(onLeftClick: {
                    HapticsEngine.lightTap()
                    openSettings()
                })
            }
            .foregroundStyle(.secondary)
            .help("Settings")

            Button {
                showAttachmentOptions.toggle()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12.5))
                    .rotationEffect(.degrees(showAttachmentOptions && !reduceMotion ? 45 : 0))
                    .animation(MotionCurves.resolved(MotionCurves.out, reduceMotion: reduceMotion), value: showAttachmentOptions)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 6))
            .overlay { TabClickHandler(onLeftClick: { showAttachmentOptions.toggle() }) }
            .popover(isPresented: $showAttachmentOptions, arrowEdge: .bottom) {
                CenterLockedWheelPicker(
                    header: "Attach image",
                    options: [
                        WheelPickerOption(id: "choose", title: "Choose Image…", badge: "File"),
                        WheelPickerOption(id: "paste", title: "Paste Image", badge: "⌘V")
                    ],
                    initialID: "choose",
                    origin: .bottom,
                    width: 175,
                    rowHeight: 28
                ) { selected in
                    showAttachmentOptions = false
                    DispatchQueue.main.async {
                        if selected == "choose" { chooseImage() } else { pasteImage() }
                    }
                }
            }
            .foregroundStyle(.secondary)
            .help("Attach image")

            Button(action: triggerSend) {
                ZStack {
                    Circle().fill(state.canSend ? Color.white : Color.white.opacity(0.1))
                    if state.isSending {
                        ProgressView().controlSize(.mini).tint(.black)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(state.canSend ? .black : .secondary)
                    }
                }
                .frame(width: 24, height: 24)
                .scaleEffect(sendPopScale)
            }
            .buttonStyle(HoverButtonStyle(cornerRadius: 12, hoverOpacity: 0.13))
            .overlay {
                TabClickHandler(isEnabled: state.canSend, onLeftClick: {
                    if state.canSend { triggerSend() }
                })
            }
            .disabled(!state.canSend)
            .help("Send (Return)")
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func triggerSend() {
        guard state.canSend else { return }
        HapticsEngine.mediumTap()
        if !reduceMotion {
            sendPopScale = 0.88
            withAnimation(MotionCurves.overshoot) { sendPopScale = 1.0 }
        }
        Task { await state.send() }
    }

    private func attachmentThumbnail(_ attachment: ImageAttachment) -> some View {
        let isHovered = hoveredAttachmentID == attachment.id
        return ZStack(alignment: .topTrailing) {
            if let image = AttachmentPreviewCache.image(for: attachment) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Button {
                deletingAttachmentIDs.insert(attachment.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.75))
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 1.0 : 0.0)
            .offset(x: 4, y: -4)
        }
        .padding(.top, 3)
        .padding(.trailing, 3)
        .onHover { hoveredAttachmentID = $0 ? attachment.id : (hoveredAttachmentID == attachment.id ? nil : hoveredAttachmentID) }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .webP, .gif]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let data = try? Data(contentsOf: url) {
                    state.addImage(data: data, filename: url.lastPathComponent)
                }
            }
        }
    }

    private func pasteImage() {
        guard let data = imageData(from: NSPasteboard.general) else {
            state.errorMessage = "There is no image on the clipboard."
            return
        }
        state.addImage(data: data)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.16)) { proxy.scrollTo(bottomID, anchor: .bottom) }
            } else {
                proxy.scrollTo(bottomID, anchor: .bottom)
            }
        }
    }
}

private enum AttachmentPreviewCache {
    private static let cache: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 40
        cache.totalCostLimit = 128 * 1_024 * 1_024
        return cache
    }()

    static func image(for attachment: ImageAttachment) -> NSImage? {
        let key = attachment.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: attachment.data) else { return nil }
        let size = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh * 4 }
            ?? attachment.data.count
        cache.setObject(image, forKey: key, cost: size)
        return image
    }
}
