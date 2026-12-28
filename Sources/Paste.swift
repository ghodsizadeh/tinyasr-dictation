import AppKit
import ApplicationServices
import Carbon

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

    func paste(_ text: String) -> String? {
        guard AXIsProcessTrusted() else { return "Enable Accessibility, or use Copy Last Transcript." }
        guard !IsSecureEventInputEnabled(), let current = PasteTarget(), pid == current.pid,
              Self.matches(focusedWindow, current.focusedWindow),
              Self.matches(focusedElement, current.focusedElement) else {
            return "Typing focus changed or is protected. Use Copy Last Transcript."
        }
        if let element = current.focusedElement {
            var subrole: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
               subrole as? String == kAXSecureTextFieldSubrole {
                return "Won’t paste into a password field."
            }
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return "Couldn’t send Paste. Use Copy Last Transcript."
        }
        let pasteboard = NSPasteboard.general
        let originalChange = pasteboard.changeCount
        guard let saved = Self.snapshot(pasteboard), pasteboard.changeCount == originalChange else {
            return "Couldn’t preserve the clipboard. Use Copy Last Transcript."
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return "Typing focus changed. Use Copy Last Transcript."
        }
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            Self.restore(saved, to: pasteboard)
            return "Couldn’t write to the clipboard."
        }
        let ourChange = pasteboard.changeCount
        down.flags = .maskCommand
        up.flags = .maskCommand
        // Target the original app rather than sending keystrokes to whichever app is active next.
        down.postToPid(pid)
        up.postToPid(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if pasteboard.changeCount == ourChange { Self.restore(saved, to: pasteboard) }
        }
        return nil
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

    private static func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem]? {
        var saved: [NSPasteboardItem] = []
        var remaining = 8 * 1024 * 1024
        guard let items = pasteboard.pasteboardItems else {
            return (pasteboard.types ?? []).isEmpty ? [] : nil
        }
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining,
                      copy.setData(data, forType: type) else { return nil }
                remaining -= data.count
            }
            saved.append(copy)
        }
        return saved
    }

    private static func restore(_ items: [NSPasteboardItem], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }
}
