import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

struct OptionHoldStateMachine {
    enum Action: Equatable {
        case none
        case startTimer
        case cancelTimer
    }

    private(set) var isTrackingHold = false
    private(set) var suppressedUntilRelease = false

    mutating func handleFlagsChanged(_ rawFlags: NSEvent.ModifierFlags) -> Action {
        let relevant = rawFlags.intersection([.option, .command, .control, .shift])

        if relevant == .option {
            guard !suppressedUntilRelease, !isTrackingHold else { return .none }
            isTrackingHold = true
            return .startTimer
        }

        let wasTracking = isTrackingHold
        isTrackingHold = false
        if !relevant.contains(.option) {
            suppressedUntilRelease = false
        } else {
            // Option is held alongside another modifier (e.g. Option+Command or Option+Shift).
            suppressedUntilRelease = true
        }
        return wasTracking ? .cancelTimer : .none
    }

    mutating func handleInterrupt() -> Action {
        let wasTracking = isTrackingHold
        isTrackingHold = false
        suppressedUntilRelease = true
        return wasTracking ? .cancelTimer : .none
    }

    mutating func markTriggered() {
        isTrackingHold = false
        suppressedUntilRelease = true
    }
}

@MainActor
final class OptionHoldMonitor {
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalInterruptMonitor: Any?
    private var localInterruptMonitor: Any?
    private var holdTimer: Timer?
    private var machine = OptionHoldStateMachine()

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled {
                cancelPendingHold()
            }
        }
    }

    private let holdDuration: TimeInterval
    private let onHoldTriggered: @MainActor () -> Void

    init(
        holdDuration: TimeInterval = 0.32,
        onHoldTriggered: @escaping @MainActor () -> Void
    ) {
        self.holdDuration = holdDuration
        self.onHoldTriggered = onHoldTriggered
    }

    func start() {
        stop()

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            Task { @MainActor [weak self] in
                self?.processFlags(flags)
            }
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.processFlags(event.modifierFlags)
            return event
        }

        let interruptMask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalInterruptMonitor = NSEvent.addGlobalMonitorForEvents(matching: interruptMask) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.processInterrupt()
            }
        }

        localInterruptMonitor = NSEvent.addLocalMonitorForEvents(matching: interruptMask) { [weak self] event in
            self?.processInterrupt()
            return event
        }
    }

    func stop() {
        cancelPendingHold()
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = globalInterruptMonitor { NSEvent.removeMonitor(m) }
        if let m = localInterruptMonitor { NSEvent.removeMonitor(m) }
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalInterruptMonitor = nil
        localInterruptMonitor = nil
    }

    private func processFlags(_ flags: NSEvent.ModifierFlags) {
        guard isEnabled else { return }
        switch machine.handleFlagsChanged(flags) {
        case .startTimer:
            scheduleHoldTimer()
        case .cancelTimer:
            cancelPendingHold()
        case .none:
            break
        }
    }

    private func processInterrupt() {
        if machine.handleInterrupt() == .cancelTimer {
            cancelPendingHold()
        }
    }

    private func scheduleHoldTimer() {
        cancelPendingHold()
        holdTimer = Timer.scheduledTimer(withTimeInterval: holdDuration, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled else { return }
                let liveFlags = NSEvent.modifierFlags.intersection([.option, .command, .control, .shift])
                guard liveFlags == .option else {
                    _ = self.machine.handleFlagsChanged(liveFlags)
                    return
                }
                self.machine.markTriggered()
                self.onHoldTriggered()
            }
        }
    }

    private func cancelPendingHold() {
        holdTimer?.invalidate()
        holdTimer = nil
    }
}

@MainActor
enum SystemSelectionReader {
    static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Reads the currently selected text from any app on macOS.
    /// 1. Reads directly from Hover's own focused text view if Hover is active.
    /// 2. For native single-control Cocoa text fields/areas (`AXTextField` / `AXTextArea`) with clean text (no `U+FFFC`),
    ///    reads via Accessibility (`kAXSelectedTextAttribute`) with zero clipboard impact.
    /// 3. For web views, Electron/Chromium apps (Zalo, Chrome, Slack, VS Code, etc.), PDFs, and terminals,
    ///    uses an isolated `⌘C` synthesis with full clipboard snapshot/restore so only the exact highlighted selection is captured.
    static func captureSelectedText() async -> String? {
        if NSApp.isActive,
           let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            let range = textView.selectedRange()
            if range.length > 0 {
                let ns = textView.string as NSString
                if NSMaxRange(range) <= ns.length {
                    let selected = sanitizeSelection(ns.substring(with: range))
                    if !selected.isEmpty { return selected }
                }
            }
            return nil
        }

        guard AXIsProcessTrusted() else { return nil }

        // Only trust Accessibility directly on native editable text controls without embedded AX object markers (U+FFFC).
        // Electron/Chromium WebAreas (e.g. Zalo, Chrome, Slack) often dump sibling DOM messages, reaction codes, and U+FFFC into AXSelectedText.
        if let axText = readCleanNativeAccessibilitySelection() {
            return axText
        }

        if let copied = await readViaIsolatedCopy(), !copied.isEmpty {
            return copied
        }

        return readFallbackAccessibilitySelection()
    }

    private static func sanitizeSelection(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{FFFC}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readCleanNativeAccessibilitySelection() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedObj
        )
        guard status == .success, let focused = focusedObj else { return nil }
        let element = focused as! AXUIElement

        var roleObj: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleObj)
        let role = roleObj as? String ?? ""
        guard role == kAXTextFieldRole as String || role == kAXTextAreaRole as String else {
            return nil
        }

        var selectedObj: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selectedObj
        )
        guard textStatus == .success, let str = selectedObj as? String, !str.contains("\u{FFFC}") else {
            return nil
        }
        let cleaned = sanitizeSelection(str)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func readFallbackAccessibilitySelection() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedObj
        )
        guard status == .success, let focused = focusedObj else { return nil }
        let element = focused as! AXUIElement

        var selectedObj: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selectedObj
        )
        guard textStatus == .success, let str = selectedObj as? String, !str.contains("\u{FFFC}") else {
            return nil
        }
        let cleaned = sanitizeSelection(str)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func readViaIsolatedCopy() async -> String? {
        let pasteboard = NSPasteboard.general
        let savedItems = snapshotPasteboard(pasteboard)
        let beforeCount = pasteboard.changeCount

        // Use a private event source so physically held Option does NOT leak into Cmd+C as Opt+Cmd+C.
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else {
            return nil
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)

        var copied: String?
        for _ in 0..<14 {
            try? await Task.sleep(nanoseconds: 14_000_000)
            if pasteboard.changeCount != beforeCount {
                if let str = pasteboard.string(forType: .string) {
                    let cleaned = sanitizeSelection(str)
                    if !cleaned.isEmpty {
                        copied = cleaned
                    }
                }
                break
            }
        }

        if pasteboard.changeCount != beforeCount {
            try? await Task.sleep(nanoseconds: 15_000_000)
            restorePasteboard(pasteboard, items: savedItems)
        }

        return copied
    }

    private static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    private static func restorePasteboard(_ pasteboard: NSPasteboard, items: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}
