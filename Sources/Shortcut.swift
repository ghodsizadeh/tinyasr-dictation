import AppKit
import Carbon

/// A global shortcut, stored as a virtual key code and Carbon modifier flags.
struct Shortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32

    static let defaultDictation = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey))
    static let defaultLanguage = Shortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | shiftKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Returns nil for keys that would block normal typing if claimed globally.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        guard modifiers & (controlKey | optionKey | cmdKey) != 0
                || Self.functionKeys[Int(event.keyCode)] != nil else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers))
    }

    static func load(_ key: String, default fallback: Shortcut) -> Shortcut {
        guard let saved = UserDefaults.standard.array(forKey: key) as? [Int], saved.count == 2,
              let code = UInt32(exactly: saved[0]), let modifiers = UInt32(exactly: saved[1]) else { return fallback }
        return Shortcut(keyCode: code, modifiers: modifiers)
    }

    func save(_ key: String) {
        UserDefaults.standard.set([Int(keyCode), Int(modifiers)], forKey: key)
    }

    var title: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { Int(modifiers) & $0.0 != 0 }.map(\.1).joined() + keyName
    }

    private var keyName: String {
        let code = Int(keyCode)
        return Self.functionKeys[code] ?? Self.namedKeys[code] ?? layoutName ?? "Key \(code)"
    }

    /// The key's Latin label, even when a Persian keyboard layout is active.
    private var layoutName: String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let result = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
        }
        let name = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return result == noErr && !name.isEmpty ? name.uppercased() : nil
    }

    private static let namedKeys = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌅",
    ]
    private static let functionKeys = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
}
