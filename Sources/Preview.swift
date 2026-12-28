import AppKit

/// Give the glass room to draw its refracted edge and shadow inside the panel.
private func glassSurface(_ content: NSView, radius: CGFloat) -> NSView {
    content.autoresizingMask = [.width, .height]
    if #available(macOS 26, *) {
        let glass = NSGlassEffectView(frame: content.bounds)
        glass.style = .clear
        glass.appearance = NSAppearance(named: .darkAqua)
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.backgroundColor = NSColor(white: 0.035, alpha: 0.58).cgColor
        glass.cornerRadius = radius
        glass.contentView = content
        return glass
    }
    let blur = NSVisualEffectView(frame: content.bounds)
    blur.material = .hudWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerRadius = radius
    blur.layer?.masksToBounds = true
    blur.addSubview(content)
    return blur
}

final class Preview {
    private let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 220))
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    private let strip = NSView(frame: NSRect(x: 0, y: 0, width: 268, height: 52))
    private let caption = NSView(frame: NSRect(x: 0, y: 0, width: 416, height: 70))
    private lazy var pill = glassSurface(strip, radius: 26)
    private lazy var bubble = glassSurface(caption, radius: 23)
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let clock = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let wave = NSView(frame: NSRect(x: 75, y: 9, width: 118, height: 34))
    private let bars = (0..<23).map { _ in CALayer() }
    private var levels = Array(repeating: CGFloat.zero, count: 23)
    private var dismiss: Timer?
    private var working = false
    private var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        canvas.wantsLayer = true
        panel.setContentSize(canvas.bounds.size)
        panel.contentView = canvas
        canvas.addSubview(pill)

        title.font = .systemFont(ofSize: 14, weight: .semibold)
        clock.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        clock.alignment = .right
        clock.frame = NSRect(x: 197, y: 17, width: 51, height: 18)
        detail.font = .systemFont(ofSize: 16, weight: .medium)
        detail.alignment = .center
        detail.maximumNumberOfLines = 4
        detail.lineBreakMode = .byWordWrapping
        caption.addSubview(detail)
        icon.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        icon.frame = NSRect(x: 15, y: 14, width: 23, height: 24)
        for view in [title, clock, icon, wave] as [NSView] { strip.addSubview(view) }
        wave.wantsLayer = true
        for (i, bar) in bars.enumerated() {
            bar.position = CGPoint(x: 4 + i * 5, y: 17)
            bar.bounds = CGRect(x: 0, y: 0, width: 3, height: 3)
            bar.cornerRadius = 1.5
            wave.layer?.addSublayer(bar)
        }
    }

    private func reveal(_ view: NSView) {
        guard !reduce, let layer = view.layer else { return }
        let lift = CASpringAnimation(keyPath: "transform.translation.y")
        lift.fromValue = -12
        lift.toValue = 0
        lift.stiffness = 350
        lift.damping = 30
        lift.duration = lift.settlingDuration
        layer.add(lift, forKey: "lift")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.18
        layer.add(fade, forKey: "fade")
    }

    func show(_ heading: String, _ text: String = "", listening: Bool = false, busy: Bool = false) {
        dismiss?.invalidate()
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let entering = !panel.isVisible
        let success = heading.hasPrefix("✓")
        let active = listening || busy
        let newState = entering || working != busy || wave.isHidden == active
        working = busy
        let symbol = listening ? "mic.fill" : busy ? "sparkle" : success ? "checkmark.circle.fill" : "waveform"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: heading)
        icon.contentTintColor = listening ? .systemRed : success ? .systemGreen : .labelColor
        title.stringValue = listening ? (heading.contains("فارسی") ? "FA" : "EN") :
            busy ? "Finishing" : success ? "Sent" : heading
        title.sizeToFit()
        title.setFrameOrigin(NSPoint(x: 41, y: round((52 - title.frame.height) / 2)))
        let width = listening ? 268 : busy ? 254 : max(120, title.frame.width + 62)
        pill.frame = NSRect(x: round((500 - width) / 2), y: 22, width: width, height: 52)
        wave.frame.origin.x = busy ? 118 : 75
        wave.isHidden = !active
        clock.isHidden = !listening
        if newState {
            clock.stringValue = "0:00"
            levels = Array(repeating: 0, count: bars.count)
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                let t = CGFloat(index) / 22
                bar.backgroundColor = NSColor(srgbRed: 0.98 - 0.46*t, green: 0.22 + 0.08*t,
                                              blue: 0.32 + 0.66*t, alpha: 1).cgColor
                bar.bounds.size.height = busy ? 9 : 3
                if busy && !reduce {
                    let pulse = CABasicAnimation(keyPath: "transform.scale.y")
                    pulse.fromValue = 0.35
                    pulse.toValue = 2.2
                    pulse.duration = 0.42
                    pulse.autoreverses = true
                    pulse.repeatCount = .infinity
                    pulse.timeOffset = Double(index) * 0.045
                    bar.add(pulse, forKey: "finish")
                }
            }
        }
        let firstCaption = bubble.superview == nil || entering
        if text.isEmpty { bubble.removeFromSuperview() }
        else if bubble.superview == nil { canvas.addSubview(bubble) }
        detail.stringValue = String(text.suffix(100))
        if !text.isEmpty {
            let w = min(376, max(110, ceil((detail.stringValue as NSString).size(withAttributes: [.font: detail.font!]).width) + 24))
            let h = min(82, ceil(detail.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: 200)).height))
            bubble.frame = NSRect(x: round((460 - w) / 2), y: 84, width: w + 40, height: h + 26)
            detail.frame = NSRect(x: 20, y: 13, width: w, height: h)
        }
        if entering {
            panel.setFrameOrigin(NSPoint(x: screen.midX - 250, y: screen.minY + 6))
            panel.orderFrontRegardless()
        }
        if newState { reveal(pill) }
        if firstCaption && !text.isEmpty { reveal(bubble) }
        if !active {
            dismiss = Timer.scheduledTimer(withTimeInterval: text.isEmpty ? 1.6 : 5, repeats: false) { [weak self] _ in self?.hide() }
        }
    }

    func update(_ peak: Float, seconds: Int) {
        clock.stringValue = String(format: "%d:%02d", seconds / 60, seconds % 60)
        levels.removeFirst()
        levels.append(min(1, sqrt(max(0, CGFloat(peak) - 0.002) * 5)))
        // Blend adjacent samples and taper at both ends of the waveform.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let average = (levels[max(i-1, 0)] + 2 * levels[i] + levels[min(i+1, 22)]) / 4
            let envelope = 0.45 + 0.55 * sin(CGFloat(i) * .pi / 22)
            let height = 3 + 27 * envelope * average
            let previous = bar.presentation()?.bounds.height ?? bar.bounds.height
            bar.bounds.size.height = height
            if !reduce && abs(previous - height) > 0.1 {
                let move = CABasicAnimation(keyPath: "bounds.size.height")
                move.fromValue = previous
                move.toValue = height
                move.duration = height > previous ? 0.09 : 0.18
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.add(move, forKey: "height")
            }
        }
        CATransaction.commit()
    }

    func hide() {
        dismiss?.invalidate()
        panel.orderOut(nil)
        bubble.removeFromSuperview()
        detail.stringValue = ""
        bars.forEach { $0.removeAllAnimations() }
    }
}
