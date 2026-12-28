import AppKit
import Carbon

/// Click it, then press a key combination.
final class ShortcutButton: NSButton {
    var shortcut: Shortcut { didSet { title = shortcut.title } }
    /// Called with true before listening, so the app can release its own global shortcuts.
    var onListening: ((Bool) -> Void)?
    var onChange: ((Shortcut) -> Void)?
    private var monitor: Any?

    init(_ shortcut: Shortcut, label: String) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        title = shortcut.title
        bezelStyle = .rounded
        target = self
        action = #selector(toggleListening)
        setAccessibilityLabel(label + " shortcut")
        widthAnchor.constraint(equalToConstant: 170).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func toggleListening() {
        if monitor != nil { stopListening(); return }
        onListening?(true)
        title = "Press shortcut…"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.capture(event)
            return nil
        }
    }

    private func capture(_ event: NSEvent) {
        let plain = event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty
        if plain && Int(event.keyCode) == kVK_Escape { stopListening(); return }
        guard let choice = Shortcut(event: event) else { NSSound.beep(); return }
        stopListening()
        onChange?(choice)
    }

    func stopListening() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        title = shortcut.title
        onListening?(false)
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private let dictation: ShortcutButton
    private let language: ShortcutButton
    private let hold = NSButton(checkboxWithTitle: "Hold the dictation shortcut to talk", target: nil,
                                action: #selector(toggleHold))
    private let onHoldChange: () -> Void
    private let note = NSTextField(wrappingLabelWithString: "")
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    /// Registers both shortcuts. Returns false, leaving the old ones in place, if either is taken.
    private let apply: (Shortcut, Shortcut) -> Bool

    init(dictation: Shortcut, language: Shortcut, onListening: @escaping (Bool) -> Void,
         apply: @escaping (Shortcut, Shortcut) -> Bool, onHoldChange: @escaping () -> Void) {
        self.dictation = ShortcutButton(dictation, label: "Dictation")
        self.language = ShortcutButton(language, label: "Switch language")
        self.apply = apply
        self.onHoldChange = onHoldChange
        super.init()
        self.dictation.onListening = { [weak self] on in
            if on { self?.language.stopListening() }
            onListening(on)
        }
        self.language.onListening = { [weak self] on in
            if on { self?.dictation.stopListening() }
            onListening(on)
        }
        self.dictation.onChange = { [weak self] in self?.change($0, self?.language.shortcut) }
        self.language.onChange = { [weak self] in self?.change(self?.dictation.shortcut, $0) }

        hold.target = self
        hold.state = UserDefaults.standard.bool(forKey: "holdToTalk") ? .on : .off
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 300
        let reset = NSButton(title: "Restore Default Shortcuts", target: self, action: #selector(restoreDefaults))
        let shortcuts = NSGridView(views: [
            [NSTextField(labelWithString: "Dictation:"), self.dictation],
            [NSTextField(labelWithString: "Switch language:"), self.language],
        ])
        shortcuts.column(at: 0).xPlacement = .trailing
        shortcuts.rowAlignment = .firstBaseline
        shortcuts.rowSpacing = 10
        let stack = NSStackView(views: [shortcuts, note, reset, hold])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        window.title = "TinyASR Dictation Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = stack
        explain()
    }

    func open() {
        window.setContentSize(window.contentView!.fittingSize)
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        dictation.stopListening()
        language.stopListening()
    }

    private func explain(_ message: String = "Click a shortcut, then press the new keys. Esc cancels.") {
        note.stringValue = message
        window.setContentSize(window.contentView!.fittingSize)
    }

    private func change(_ first: Shortcut?, _ second: Shortcut?) {
        guard let first, let second else { return }
        guard first != second else { explain("Choose a different shortcut for each action."); return }
        guard apply(first, second) else { explain("That shortcut is unavailable. Choose another one."); return }
        dictation.shortcut = first
        language.shortcut = second
        explain()
    }

    @objc private func toggleHold() {
        UserDefaults.standard.set(hold.state == .on, forKey: "holdToTalk")
        onHoldChange()
    }

    @objc private func restoreDefaults() {
        dictation.stopListening()
        language.stopListening()
        change(.defaultDictation, .defaultLanguage)
    }
}
