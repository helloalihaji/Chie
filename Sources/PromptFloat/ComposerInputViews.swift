import AppKit
import SwiftUI
import UniformTypeIdentifiers

func imageData(from pasteboard: NSPasteboard) -> Data? {
    if let data = encodedImageData(dataForType: { pasteboard.data(forType: $0) }) {
        return data
    }

    if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
        .urlReadingFileURLsOnly: true,
        .urlReadingContentsConformToTypes: [UTType.image.identifier]
    ]) as? [URL],
       let firstURL = urls.first,
       let data = try? Data(contentsOf: firstURL),
       !data.isEmpty {
        return data
    }

    guard let image = NSImage(pasteboard: pasteboard),
          let tiff = image.tiffRepresentation,
          !tiff.isEmpty else { return nil }
    return tiff
}

func encodedImageData(
    dataForType: (NSPasteboard.PasteboardType) -> Data?
) -> Data? {
    let imageTypes: [NSPasteboard.PasteboardType] = [
        .png,
        .tiff,
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.webP.identifier),
        NSPasteboard.PasteboardType(UTType.gif.identifier)
    ]
    for type in imageTypes {
        if let data = dataForType(type), !data.isEmpty {
            return data
        }
    }
    return nil
}

struct ComposerTextInput: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var placeholder: String = "Translate…"
    var onSubmit: () -> Void
    var onNewConversation: () -> Void
    var onPasteImage: (Data) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ComposerNSTextView()
        textView.delegate = context.coordinator
        textView.placeholderString = placeholder
        textView.onSubmit = onSubmit
        textView.onNewConversation = onNewConversation
        textView.onPasteImage = onPasteImage
        textView.onCancel = onCancel
        textView.onHeightChange = { [weak coordinator = context.coordinator] height in
            coordinator?.updateMeasuredHeight(height)
        }
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13, weight: .regular)
        textView.textColor = .labelColor
        textView.insertionPointColor = .white
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: 20)
        textView.autoresizingMask = [.width]

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerNSTextView else { return }
        if textView.placeholderString != placeholder {
            textView.placeholderString = placeholder
            textView.needsDisplay = true
        }
        textView.onSubmit = onSubmit
        textView.onNewConversation = onNewConversation
        textView.onPasteImage = onPasteImage
        textView.onCancel = onCancel

        if textView.string != text {
            textView.string = text
            textView.applyWritingDirection()
            textView.needsDisplay = true
            textView.notifyHeightChange()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextInput
        weak var textView: ComposerNSTextView?
        private var focusObserver: NSObjectProtocol?
        private var keyWindowObserver: NSObjectProtocol?

        init(_ parent: ComposerTextInput) {
            self.parent = parent
            super.init()
            focusObserver = NotificationCenter.default.addObserver(
                forName: .promptFloatFocusInput,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.focusTextView()
                }
            }
            keyWindowObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? NSWindow,
                          window === self?.textView?.window else { return }
                    self?.focusTextView()
                }
            }
        }

        deinit {
            if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
            if let keyWindowObserver { NotificationCenter.default.removeObserver(keyWindowObserver) }
        }

        @MainActor
        func focusTextView() {
            guard let textView, let window = textView.window else { return }
            if window.firstResponder !== textView {
                window.makeFirstResponder(textView)
            }
        }

        func updateMeasuredHeight(_ height: CGFloat) {
            if abs(parent.measuredHeight - height) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if abs(self.parent.measuredHeight - height) > 0.5 {
                        self.parent.measuredHeight = height
                    }
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? ComposerNSTextView else { return }
            textView.applyWritingDirection()
            textView.needsDisplay = true
            if parent.text != textView.string {
                parent.text = textView.string
            }
            textView.notifyHeightChange()
        }
    }
}

final class ComposerNSTextView: NSTextView {
    var placeholderString: String = "Translate…"
    var onSubmit: (() -> Void)?
    var onNewConversation: (() -> Void)?
    var onPasteImage: ((Data) -> Void)?
    var onCancel: (() -> Void)?
    var onHeightChange: ((CGFloat) -> Void)?

    private static let minInputHeight: CGFloat = 20
    private static let maxInputHeight: CGFloat = 84

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
            self.notifyHeightChange()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.size.width
        super.setFrameSize(newSize)
        if abs(oldWidth - newSize.width) > 0.5 {
            notifyHeightChange()
        }
    }

    func notifyHeightChange() {
        onHeightChange?(calculatedHeight())
    }

    func calculatedHeight() -> CGFloat {
        let activeFont = font ?? .systemFont(ofSize: 13, weight: .regular)
        let lineHeight = ceil(layoutManager?.defaultLineHeight(for: activeFont) ?? 16)
        let verticalInset = textContainerInset.height * 2

        guard !string.isEmpty,
              let layoutManager,
              let textContainer else {
            return Self.minInputHeight
        }

        layoutManager.ensureLayout(for: textContainer)
        var contentHeight = ceil(layoutManager.usedRect(for: textContainer).height)
        if contentHeight < lineHeight {
            contentHeight = lineHeight
        }
        let total = contentHeight + verticalInset
        return min(max(total, Self.minInputHeight), Self.maxInputHeight)
    }

    func applyWritingDirection() {
        let direction = TextFlow.dominantDirection(for: string)
        let isRTL = direction == .rightToLeft
        baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        alignment = isRTL ? .right : .left
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let origin = textContainerOrigin
        let rect = NSRect(
            x: origin.x + 1,
            y: origin.y,
            width: max(0, bounds.width - origin.x - 2),
            height: max(0, bounds.height - origin.y)
        )
        (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
    }

    override func paste(_ sender: Any?) {
        if let data = imageData(from: .general) {
            onPasteImage?(data)
            return
        }
        super.paste(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let shortcutFlags = flags.intersection([.command, .control, .option, .shift])

        if shortcutFlags == .control && (event.charactersIgnoringModifiers?.lowercased() == "n" || event.keyCode == 45) {
            onNewConversation?()
            return true
        }
        if shortcutFlags == .command && (event.charactersIgnoringModifiers?.lowercased() == "v" || event.keyCode == 9) {
            paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let shortcutFlags = flags.intersection([.command, .control, .option, .shift])

        if shortcutFlags == .control && (event.charactersIgnoringModifiers?.lowercased() == "n" || event.keyCode == 45) {
            onNewConversation?()
            return
        }
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76) && !hasMarkedText() {
            if flags.contains(.shift) {
                super.insertNewlineIgnoringFieldEditor(nil)
            } else {
                onSubmit?()
            }
            return
        }
        super.keyDown(with: event)
    }
}

struct TabClickHandler: NSViewRepresentable {
    var isEnabled: Bool = true
    let onLeftClick: () -> Void
    var onRightClick: (() -> Void)? = nil
    var onHover: ((Bool) -> Void)? = nil

    func makeNSView(context: Context) -> TabClickNSView {
        let view = TabClickNSView()
        view.isEnabled = isEnabled
        view.onLeftClick = onLeftClick
        view.onRightClick = onRightClick
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: TabClickNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onLeftClick = onLeftClick
        nsView.onRightClick = onRightClick
        nsView.onHover = onHover
    }
}

final class TabClickNSView: NSView {
    var isEnabled: Bool = true
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    private var trackingAreaReference: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let trackingAreaReference { removeTrackingArea(trackingAreaReference) }
        let tracking = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
        trackingAreaReference = tracking
        super.updateTrackingAreas()
    }

    override func resetCursorRects() {
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseDown(with event: NSEvent) { if isEnabled { onLeftClick?() } }
    override func rightMouseDown(with event: NSEvent) { if isEnabled { onRightClick?() } }
}

struct WindowDragRegion: NSViewRepresentable {
    var onDoubleClick: () -> Void = {}

    func makeNSView(context: Context) -> WindowDragNSView {
        let view = WindowDragNSView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: WindowDragNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }
}

final class WindowDragNSView: NSView {
    var onDoubleClick: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        window?.performDrag(with: event)
    }
}
