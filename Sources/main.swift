import AppKit
import AVFoundation
import ApplicationServices
import Carbon
import Darwin

final class DictationApp: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let status = NSMenuItem(title: "Ready", action: nil, keyEquivalent: "")
    private let toggle = NSMenuItem(title: "Start Dictation", action: #selector(toggleRecording), keyEquivalent: "")
    private let cancel = NSMenuItem(title: "Cancel Recording · Esc", action: #selector(cancelRecording), keyEquivalent: "")
    private let copy = NSMenuItem(title: "Copy Last Transcript", action: #selector(copyTranscript), keyEquivalent: "")
    private var languageItems: [NSMenuItem] = []
    private var live: LiveTranscriber?
    private var liveFailed = false
    private var pump: Timer?
    private var languageKey: EventHotKeyRef?
    private let preview = Preview()
    private let switchItem = NSMenuItem(title: "Switch Language", action: #selector(switchLanguage), keyEquivalent: "")
    private let previewItem = NSMenuItem(title: "Show Live Preview", action: #selector(togglePreview), keyEquivalent: "")
    private var hotKey: EventHotKeyRef?
    private var escapeKey: EventHotKeyRef?
    private var heldEscapeKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var recording: AudioCapture?
    private var target: PasteTarget?
    private var recordingLanguage: Language = .en
    private var limitTimer: Timer?
    private var decoding = false
    private var requestingMicAccess = false
    private var lastTranscript = ""
    private var dictationShortcut = Shortcut.load("dictationShortcut", default: .defaultDictation)
    private var languageShortcut = Shortcut.load("languageShortcut", default: .defaultLanguage)
    private var shortcut: String { dictationShortcut.title }
    private var holdToTalk: Bool { UserDefaults.standard.bool(forKey: "holdToTalk") }
    private var holdStart: TimeInterval?
    private var readyMessage: String { (holdToTalk ? "Hold" : "Press") + " \(shortcut) to dictate" }
    private lazy var settings = SettingsWindow(
        dictation: dictationShortcut, language: languageShortcut,
        onListening: { [weak self] listening in
            if listening { self?.unregisterShortcuts() } else { self?.registerShortcuts() }
        },
        apply: { [weak self] in self?.changeShortcuts(dictation: $0, language: $1) ?? false },
        onHoldChange: { [weak self] in
            guard let self, self.recording == nil, !self.decoding else { return }
            self.show(self.readyMessage)
        })
    private var language = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .en

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        for item in [toggle, cancel, copy] {
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for choice in Language.allCases {
            let item = NSMenuItem(title: choice.title, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            menu.addItem(item)
            languageItems.append(item)
        }
        menu.addItem(.separator())
        switchItem.target = self
        menu.addItem(switchItem)
        previewItem.target = self
        previewItem.state = UserDefaults.standard.bool(forKey: "hidePreview") ? .off : .on
        menu.addItem(previewItem)
        menu.addItem(.separator())
        let access = NSMenuItem(title: "Enable Pasting…", action: #selector(requestAccessibility), keyEquivalent: "")
        access.target = self
        menu.addItem(access)
        let preferences = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        preferences.target = self
        menu.addItem(preferences)
        let quit = NSMenuItem(title: "Quit TinyASR Dictation", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu

        let registered = installHotKey()
        toggle.toolTip = registered ? shortcut : "The global shortcut could not be registered."
        show(registered ? readyMessage : "Shortcut unavailable. Start from this menu.")
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancelRecording()
        unregisterShortcuts()
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
    }

    private func installHotKey() -> Bool {
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let appTarget = GetApplicationEventTarget()
        let handlerStatus = InstallEventHandler(appTarget, { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<DictationApp>.fromOpaque(context).takeUnretainedValue()
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x54415352 else { return OSStatus(eventNotHandledErr) }
            let id = key.id
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async {
                if id == 1 { app.dictationKey(pressed: pressed) }
                if id == 2 && !pressed { app.switchLanguage() }
                if id == 3 && !pressed { app.cancelRecording() }
            }
            return noErr
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandler)
        guard handlerStatus == noErr else { return false }
        return registerShortcuts().dictation
    }

    private func dictationKey(pressed: Bool) {
        if pressed {
            guard holdToTalk else { return }
            if recording != nil { stopAndDecode(); return }
            toggleRecording()
            holdStart = recording == nil ? nil : ProcessInfo.processInfo.systemUptime
        } else if let start = holdStart {
            holdStart = nil
            // An accidental tap is too short to hold any speech.
            if ProcessInfo.processInfo.systemUptime - start < 0.3 { cancelRecording() } else { stopAndDecode() }
        } else if !holdToTalk {
            toggleRecording()
        }
    }

    @discardableResult
    private func registerShortcuts() -> (dictation: Bool, language: Bool) {
        unregisterShortcuts()
        let first = register(dictationShortcut, id: 1, &hotKey)
        let second = register(languageShortcut, id: 2, &languageKey)
        switchItem.title = second ? "Switch Language · \(languageShortcut.title)" : "Switch Language"
        return (first, second)
    }

    private func register(_ shortcut: Shortcut, id: UInt32, _ key: inout EventHotKeyRef?) -> Bool {
        RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: 0x54415352, id: id), // TASR
                            GetApplicationEventTarget(), 0, &key) == noErr
    }

    private func unregisterShortcuts() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let languageKey { UnregisterEventHotKey(languageKey) }
        hotKey = nil
        languageKey = nil
    }

    private func changeShortcuts(dictation: Shortcut, language: Shortcut) -> Bool {
        let previous = (dictationShortcut, languageShortcut)
        (dictationShortcut, languageShortcut) = (dictation, language)
        guard registerShortcuts() == (true, true) else {
            (dictationShortcut, languageShortcut) = previous
            registerShortcuts()
            return false
        }
        dictation.save("dictationShortcut")
        language.save("languageShortcut")
        toggle.toolTip = shortcut
        if recording == nil && !decoding { show(readyMessage) }
        return true
    }

    @objc private func openSettings() { settings.open() }

    /// Claim Esc only while recording, so other apps keep it the rest of the time.
    private func captureEscape(_ on: Bool) {
        if let escapeKey { UnregisterEventHotKey(escapeKey) }
        if let heldEscapeKey { UnregisterEventHotKey(heldEscapeKey) }
        escapeKey = nil
        heldEscapeKey = nil
        guard on else { return }
        // While holding to talk, the shortcut's modifiers are down when Esc is pressed.
        if holdToTalk && dictationShortcut.modifiers != 0 {
            _ = register(Shortcut(keyCode: UInt32(kVK_Escape), modifiers: dictationShortcut.modifiers), id: 3, &heldEscapeKey)
        }
        _ = register(Shortcut(keyCode: UInt32(kVK_Escape), modifiers: 0), id: 3, &escapeKey)
    }

    @objc private func togglePreview() {
        previewItem.state = previewItem.state == .on ? .off : .on
        UserDefaults.standard.set(previewItem.state == .off, forKey: "hidePreview")
        if recording != nil { preview.show("Listening · " + recordingLanguage.title, listening: true) }
    }

    @objc private func switchLanguage() {
        guard recording == nil else { NSSound.beep(); return }
        select(language == .en ? .fa : .en)
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String, let choice = Language(rawValue: code) else { return }
        select(choice)
    }

    private func select(_ choice: Language) {
        language = choice
        UserDefaults.standard.set(choice.rawValue, forKey: "language")
        show("Language: \(choice.title)")
    }

    @objc private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let enabled = AXIsProcessTrustedWithOptions(options)
        show(enabled ? "Pasting is enabled." : "Allow access in Privacy & Security → Accessibility.")
    }

    @objc private func copyTranscript() {
        guard !lastTranscript.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastTranscript, forType: .string)
        show("Copied last transcript.")
    }

    @objc func toggleRecording() {
        if recording != nil { stopAndDecode(); return }
        guard !decoding, !requestingMicAccess else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            requestingMicAccess = true
            show("Waiting for microphone permission…")
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    self.requestingMicAccess = false
                    self.show(granted ? "Microphone enabled. Start dictation again." : "Microphone permission denied.")
                }
            }
            return
        case .authorized: break
        default:
            show("Allow recording in Privacy & Security → Microphone.")
            return
        }
        guard !IsSecureEventInputEnabled() else {
            show("Dictation is unavailable during secure keyboard entry.")
            return
        }
        let capture = AudioCapture()
        target = PasteTarget()
        recordingLanguage = language
        capture.onInterruption = { [weak self, weak capture] in
            guard let self, let capture, self.recording === capture else { return }
            self.stopAndDecode() // Keep what was said before the microphone disappeared.
        }
        do {
            try capture.start()
            recording = capture
            captureEscape(true)
            let start = ProcessInfo.processInfo.systemUptime
            let choice = recordingLanguage
            let heading = "Listening · " + choice.title
            preview.show(heading, listening: true)
            liveFailed = false
            let timer = Timer(timeInterval: 0.075, repeats: true) { [weak self] _ in
                guard let self, self.recording === capture else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                self.updateLive(language: choice)
                let (peak, audio) = capture.poll(from: self.live?.bytesSent ?? .max)
                self.live?.feed(audio)
                self.preview.update(peak, seconds: Int(elapsed), limit: AudioCapture.maxSeconds)
            }
            pump = timer
            RunLoop.main.add(timer, forMode: .common)
            limitTimer = Timer(timeInterval: Double(AudioCapture.maxSeconds), repeats: false) { [weak self] _ in
                self?.stopAndDecode()
            }
            RunLoop.main.add(limitTimer!, forMode: .common)
            show("Recording \(recordingLanguage.title) · \(holdToTalk ? "release" : "press") \(shortcut) to stop")
        } catch {
            cancelRecording()
            target = nil
            show("Microphone: \(error.localizedDescription)")
        }
    }

    /// Start or stop live words to match the menu, including in the middle of a recording.
    private func updateLive(language: Language) {
        guard previewItem.state == .on else { stopLive(); return }
        guard live == nil, !liveFailed else { return }
        // Live words are a preview only. If they fail, the final transcript is unaffected.
        do {
            let next = try LiveTranscriber(language: language)
            next.onUpdate = { [weak self, weak next] text in
                guard let self, let next, self.live === next else { return }
                self.preview.showLive(text, rightToLeft: language == .fa)
            }
            live = next
        } catch { liveFailed = true }
    }

    private func stopLive() {
        live?.stop()
        live = nil
    }

    @objc private func cancelRecording() {
        guard let recording else { return }
        stopLive()
        captureEscape(false)
        preview.hide()
        pump?.invalidate()
        pump = nil
        limitTimer?.invalidate()
        limitTimer = nil
        _ = try? recording.stop()
        self.recording = nil
        target = nil
        show("Recording discarded.")
    }

    private func stopAndDecode() {
        guard let recording else { return }
        captureEscape(false)
        stopLive()
        pump?.invalidate()
        pump = nil
        limitTimer?.invalidate()
        limitTimer = nil
        self.recording = nil
        let destination = target
        target = nil
        let choice = recordingLanguage
        do {
            let pcm = try recording.stop()
            decoding = true
            show("Transcribing locally…")
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try TinyASR.transcribe(pcm, language: choice) }
                DispatchQueue.main.async {
                    self.decoding = false
                    switch result {
                    case .success(let text) where text.isEmpty:
                        self.show("No speech detected.")
                    case .success(let text):
                        self.lastTranscript = text
                        if let destination {
                            switch destination.paste(text) {
                            case .sent: self.show("Sent transcript to the active app.")
                            case .sentKeepingTranscript:
                                self.show("Sent transcript. The old clipboard was too large to restore.")
                            case .failed(let heading, let reason):
                                self.showUnpasted(text, heading: heading, reason: reason)
                            }
                        } else {
                            self.showUnpasted(text, heading: "No text field",
                                              reason: "No typing target. Use Copy Last Transcript.")
                        }
                    case .failure(let error):
                        self.show("Transcription failed: \(error.localizedDescription)")
                    }
                }
            }
        } catch {
            show("Microphone: \(error.localizedDescription)")
        }
    }

    private func showUnpasted(_ text: String, heading: String, reason: String) {
        show(reason)
        preview.offerCopy(heading, text) { [weak self] in self?.copyTranscript() }
    }

    private func show(_ message: String) {
        status.title = message
        if decoding {
            preview.show("Transcribing locally…", busy: true, keepCaption: true)
        } else if recording == nil {
            if message.hasPrefix("Sent transcript") {
                preview.show("✓  Sent to active app")
            } else if message == readyMessage {
                preview.show("Ready · " + language.title, AXIsProcessTrusted() ? message : "Choose Enable Pasting… in the microphone menu to allow automatic paste.")
            } else if message.count < 36 {
                preview.show(message)
            } else {
                preview.show("TinyASR Dictation", message)
            }
        }
        toggle.title = recording == nil ? "Start Dictation · \(shortcut)" : "Stop Dictation · \(shortcut)"
        toggle.isEnabled = !decoding && !requestingMicAccess
        cancel.isEnabled = recording != nil
        copy.isEnabled = !lastTranscript.isEmpty
        switchItem.isEnabled = recording == nil
        for item in languageItems {
            item.state = item.representedObject as? String == language.rawValue ? .on : .off
            item.isEnabled = recording == nil
        }
        let icon = recording != nil ? "mic.fill" : decoding ? "ellipsis.circle" : "mic"
        let button = statusItem.button
        button?.imagePosition = .imageLeading
        button?.title = " " + language.rawValue.uppercased()
        button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "TinyASR Dictation")
        button?.contentTintColor = recording == nil ? nil : .systemRed
        button?.toolTip = message
    }
}

// Keep an early helper failure (closed stdin) from terminating the app.
signal(SIGPIPE, SIG_IGN)
let mode = CommandLine.arguments.dropFirst().first
if mode == "--transcribe-file" || mode == "--test-live" {
    guard CommandLine.arguments.count == 4, let language = Language(rawValue: CommandLine.arguments[2]) else {
        fputs("Usage: TinyASRDictation --transcribe-file en|fa AUDIO_FILE\n", stderr)
        exit(2)
    }
    do {
        let pcm = try AudioCapture.readFile(URL(fileURLWithPath: CommandLine.arguments[3]), checkLevels: mode == "--test-live")
        if mode == "--test-live" {
            // Feed the audio at the speed it would be spoken and print each update.
            let live = try LiveTranscriber(language: language)
            live.onUpdate = { print($0.settled + ($0.tail.isEmpty ? "" : " [" + $0.tail + "]")) }
            while live.bytesSent < pcm.count {
                live.feed(Data(pcm.dropFirst(live.bytesSent).prefix(6400)))
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            live.stop()
            exit(0)
        }
        print(try TinyASR.transcribe(pcm, language: language))
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = DictationApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
