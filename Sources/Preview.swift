import AppKit

/// Give the glass room to draw its refracted edge and shadow inside the panel.
private func glassSurface(_ content: NSView, radius: CGFloat) -> NSView {
    content.autoresizingMask = [.width, .height]
    // Dark enough to keep text and colors readable over a white window.
    let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    content.wantsLayer = true
    content.layer?.cornerRadius = radius
    content.layer?.backgroundColor = NSColor(white: 0.035, alpha: solid ? 1 : 0.8).cgColor
    content.layer?.borderWidth = 1
    content.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
    if #available(macOS 26, *) {
        let glass = NSGlassEffectView(frame: content.bounds)
        glass.style = .clear
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.cornerRadius = radius
        glass.contentView = content
        return glass
    }
    let blur = NSVisualEffectView(frame: content.bounds)
    blur.material = .hudWindow
    blur.appearance = NSAppearance(named: .darkAqua)
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerRadius = radius
    blur.layer?.masksToBounds = true
    blur.addSubview(content)
    return blur
}

/// Works on the first click, because the panel never becomes key.
private final class PanelButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Preview: NSObject {
    private static let red = NSColor(srgbRed: 1, green: 0.45, blue: 0.42, alpha: 1)
    private static let amber = NSColor(srgbRed: 1, green: 0.72, blue: 0.3, alpha: 1)
    private static let green = NSColor(srgbRed: 0.35, green: 0.9, blue: 0.5, alpha: 1)
    private let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 220))
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    private let strip = NSView(frame: NSRect(x: 0, y: 0, width: 268, height: 52))
    private let caption = NSView(frame: NSRect(x: 0, y: 0, width: 416, height: 70))
    private lazy var pill = glassSurface(strip, radius: 26)
    private lazy var bubble = glassSurface(caption, radius: 23)
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    /// Clips live captions to the latest lines.
    private let captionClip = NSView()
    private let captionFade = CAGradientLayer()
    private let clock = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let copyButton = PanelButton(title: "Copy", target: nil, action: #selector(copyPressed))
    private var onCopy: (() -> Void)?
    private let wave = NSView(frame: NSRect(x: 75, y: 9, width: 118, height: 34))
    private let bars = (0..<23).map { _ in CALayer() }
    private var levels = Array(repeating: CGFloat.zero, count: 23)
    private var dismiss: Timer?
    private var working = false
    private var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override init() {
        super.init()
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
        captionClip.wantsLayer = true
        captionClip.layer?.masksToBounds = true
        captionClip.addSubview(detail)
        caption.addSubview(captionClip)
        captionFade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        captionFade.locations = [0, 0.75, 1]
        icon.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        icon.frame = NSRect(x: 15, y: 14, width: 23, height: 24)
        for view in [title, clock, icon, wave, copyButton] as [NSView] { strip.addSubview(view) }
        copyButton.target = self
        copyButton.isBordered = false
        copyButton.font = .systemFont(ofSize: 13, weight: .semibold)
        copyButton.contentTintColor = .white
        copyButton.wantsLayer = true
        copyButton.layer?.cornerRadius = 14
        copyButton.layer?.backgroundColor = NSColor(white: 1, alpha: 0.2).cgColor
        copyButton.isHidden = true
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

    /// Show a transcript that couldn't be pasted, with a button to copy it.
    func offerCopy(_ heading: String, _ transcript: String, action: @escaping () -> Void) {
        show(heading, transcript.count > 140 ? transcript.prefix(139) + "…" : transcript, copy: action)
    }

    /// Show words as they are recognized. The width is fixed and full lines scroll up,
    /// so words you have already read stay where they are.
    func showLive(_ text: LiveText, rightToLeft: Bool) {
        guard panel.isVisible, !text.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = rightToLeft ? .right : .left
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        let font = detail.font!
        let line = NSMutableAttributedString()
        for (part, alpha) in [(text.settled, 1), (text.tail, 0.65)] as [(String, CGFloat)] where !part.isEmpty {
            line.append(NSAttributedString(string: (line.length == 0 ? "" : " ") + part, attributes: [
                .font: font, .foregroundColor: NSColor(white: 1, alpha: alpha), .paragraphStyle: style]))
        }
        detail.maximumNumberOfLines = 0
        detail.attributedStringValue = line
        let width: CGFloat = 376
        let full = ceil(detail.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height)
        let visible = min(full, 3 * ceil(font.ascender - font.descender + font.leading))
        let entering = bubble.superview == nil
        bubble.frame = NSRect(x: 42, y: 84, width: width + 40, height: visible + 26)
        captionClip.frame = NSRect(x: 20, y: 13, width: width, height: visible)
        detail.frame = NSRect(x: 0, y: 0, width: width, height: full)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        captionFade.frame = captionClip.bounds
        captionClip.layer?.mask = full > visible ? captionFade : nil
        CATransaction.commit()
        if entering {
            canvas.addSubview(bubble)
            reveal(bubble)
        }
    }

    @objc private func copyPressed() { onCopy?() }

    func show(_ heading: String, _ text: String = "", listening: Bool = false, busy: Bool = false,
              keepCaption: Bool = false, copy: (() -> Void)? = nil) {
        dismiss?.invalidate()
        onCopy = copy
        copyButton.isHidden = copy == nil
        panel.ignoresMouseEvents = copy == nil
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let entering = !panel.isVisible
        let success = heading.hasPrefix("✓")
        let active = listening || busy
        let newState = entering || working != busy || wave.isHidden == active
        working = busy
        let symbol = listening ? "mic.fill" : busy ? "sparkle" : copy != nil ? "exclamationmark.circle.fill" : success ? "checkmark.circle.fill" : "waveform"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: heading)
        icon.contentTintColor = listening ? Self.red : success ? Self.green : .labelColor
        title.stringValue = listening ? (heading.contains("فارسی") ? "FA" : "EN") :
            busy ? "Finishing" : success ? "Sent" : heading
        title.sizeToFit()
        title.setFrameOrigin(NSPoint(x: 41, y: round((52 - title.frame.height) / 2)))
        let width = listening ? 268 : busy ? 254 : max(120, title.frame.width + (copy == nil ? 62 : 131))
        copyButton.frame = NSRect(x: width - 74, y: 12, width: 62, height: 28)
        pill.frame = NSRect(x: round((500 - width) / 2), y: 22, width: width, height: 52)
        wave.frame.origin.x = busy ? 118 : 75
        wave.isHidden = !active
        clock.isHidden = !listening
        if newState {
            clock.stringValue = "0:00"
            clock.textColor = .labelColor
            levels = Array(repeating: 0, count: bars.count)
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                let t = CGFloat(index) / 22
                bar.backgroundColor = NSColor(srgbRed: 1 - 0.28*t, green: 0.45 + 0.17*t,
                                              blue: 0.42 + 0.58*t, alpha: 1).cgColor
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
        if text.isEmpty { if !keepCaption { bubble.removeFromSuperview() } }
        else if bubble.superview == nil { canvas.addSubview(bubble) }
        if !text.isEmpty {
            captionClip.layer?.mask = nil
            detail.maximumNumberOfLines = 4
            detail.alignment = .center
            detail.stringValue = text
            let w = min(376, max(110, ceil((detail.stringValue as NSString).size(withAttributes: [.font: detail.font!]).width) + 24))
            let h = min(82, ceil(detail.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: 200)).height))
            bubble.frame = NSRect(x: round((460 - w) / 2), y: 84, width: w + 40, height: h + 26)
            captionClip.frame = NSRect(x: 20, y: 13, width: w, height: h)
            detail.frame = captionClip.bounds
        }
        if entering {
            panel.setFrameOrigin(NSPoint(x: screen.midX - 250, y: screen.minY + 6))
            panel.orderFrontRegardless()
        }
        if newState { reveal(pill) }
        if firstCaption && !text.isEmpty { reveal(bubble) }
        if !active {
            dismiss = Timer.scheduledTimer(withTimeInterval: copy != nil ? 12 : text.isEmpty ? 1.6 : 5, repeats: false) { [weak self] _ in self?.hide() }
        }
    }

    func update(_ peak: Float, seconds: Int, limit: Int) {
        // Count down through the last seconds so the automatic stop isn't a surprise.
        let left = max(0, limit - seconds)
        let ending = left <= 10
        let shown = ending ? left : seconds
        clock.stringValue = (ending ? "−" : "") + String(format: "%d:%02d", shown / 60, shown % 60)
        clock.textColor = ending ? Self.amber : .labelColor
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
