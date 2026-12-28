import AppKit
import ApplicationServices
import Carbon

enum PasteResult {
    case sent
    /// Pasted, but the old clipboard was too large to keep, so the transcript stays there.
    case sentKeepingTranscript
    case failed(String, reason: String)
}

struct PasteTarget {
    private let pid: pid_t
    private let focusedWindow: AXUIElement?
    private let focusedElement: AXUIElement?

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        pid = app.processIdentifier
        let element = AXUIElementCreateApplication(pid)
        focusedWindow = Self.child(element, kAXFocusedWindowAttribute)
        focusedElement = Self.child(element, kAXFocusedUIElementAttribute)
    }

    func paste(_ text: String) -> PasteResult {
        guard AXIsProcessTrusted() else { return .failed("Pasting is off", reason: "Enable Accessibility, or use Copy Last Transcript.") }
        guard !IsSecureEventInputEnabled(), let current = PasteTarget(), pid == current.pid,
              Self.matches(focusedWindow, current.focusedWindow),
              Self.matches(focusedElement, current.focusedElement) else {
            return .failed("Focus changed", reason: "Typing focus changed or is protected. Use Copy Last Transcript.")
        }
        if let element = current.focusedElement {
            var subrole: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
               subrole as? String == kAXSecureTextFieldSubrole {
                return .failed("Password field", reason: "Won’t paste into a password field.")
            }
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return .failed("Couldn’t paste", reason: "Couldn’t send Paste. Use Copy Last Transcript.")
        }
        let pasteboard = NSPasteboard.general
        let originalChange = pasteboard.changeCount
        let saved = Self.snapshot(pasteboard)
        guard pasteboard.changeCount == originalChange else {
            return .failed("Couldn’t paste", reason: "The clipboard changed. Use Copy Last Transcript.")
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return .failed("Focus changed", reason: "Typing focus changed. Use Copy Last Transcript.")
        }
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            if let saved { Self.restore(saved, to: pasteboard) }
            return .failed("Couldn’t paste", reason: "Couldn’t write to the clipboard.")
        }
        let ourChange = pasteboard.changeCount
        down.flags = .maskCommand
        up.flags = .maskCommand
        // Target the original app rather than sending keystrokes to whichever app is active next.
        down.postToPid(pid)
        up.postToPid(pid)
        guard let saved else { return .sentKeepingTranscript }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if pasteboard.changeCount == ourChange { Self.restore(saved, to: pasteboard) }
        }
        return .sent
    }

    private static func child(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func matches(_ original: AXUIElement?, _ current: AXUIElement?) -> Bool {
        guard let original else { return true }
        guard let current else { return false }
        return CFEqual(original, current)
    }

    /// Returns nil when the contents are too large to hold in memory.
    private static func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem]? {
        var saved: [NSPasteboardItem] = []
        var remaining = 64 * 1024 * 1024
        guard let items = pasteboard.pasteboardItems else {
            return (pasteboard.types ?? []).isEmpty ? [] : nil
        }
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                // An app can advertise a type and then not provide it. Keep the rest.
                guard let data = item.data(forType: type) else { continue }
                guard data.count <= remaining else { return nil }
                if copy.setData(data, forType: type) { remaining -= data.count }
            }
            if !copy.types.isEmpty { saved.append(copy) }
        }
        return saved
    }

    private static func restore(_ items: [NSPasteboardItem], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }
}
