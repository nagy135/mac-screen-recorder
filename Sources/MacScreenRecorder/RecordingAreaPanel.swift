import AppKit
import RecorderCore

/// The panel takes keyboard focus only during area selection, so Escape works without
/// installing a global event tap or asking for Accessibility permission.
@MainActor
final class RecordingAreaPanel: NSPanel {
    let display: RecordingCountdown.Display
    private let canvas: RecordingAreaView
    var onCancel: (() -> Void)?
    var onCountdown: ((Bool) -> Void)?
    var area: RecordingArea? { canvas.area }
    override var canBecomeKey: Bool { true }

    init(display: RecordingCountdown.Display, reduceMotion: @escaping () -> Bool) {
        self.display = display
        canvas = RecordingAreaView(size: display.frame.size, scale: display.scale, reduceMotion: reduceMotion)
        super.init(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = canvas
        setAccessibilityLabel("Select recording area")
        canvas.onRecord = { [weak self] in self?.onCountdown?(true) }
        canvas.onCancel = { [weak self] in self?.onCancel?() }
    }

    func showCountdown(_ seconds: Int) { canvas.countdown = seconds }

    override func cancelOperation(_ sender: Any?) {
        if canvas.countdown != nil {
            canvas.countdown = nil
            onCountdown?(false)
        } else {
            onCancel?()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 {
            if !event.isARepeat { cancelOperation(nil) }
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class RecordButton: NSButton {
    // Keep the fill red against the translucent HUD, even when the panel becomes key.
    override var allowsVibrancy: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        let dot: CGFloat = 10
        let gap: CGFloat = 8
        let left = bounds.midX - (dot + gap + size.width) / 2
        (isHighlighted ? NSColor(srgbRed: 0.84, green: 0.18, blue: 0.2, alpha: 1) : .systemRed).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: left, y: bounds.midY - dot / 2, width: dot, height: dot)).fill()
        (title as NSString).draw(at: CGPoint(x: left + dot + gap, y: bounds.midY - size.height / 2),
                                 withAttributes: attributes)
    }
}

@MainActor
private final class RecordingAreaView: NSView {
    private typealias Ratio = RecordingArea.Ratio
    private typealias Handle = NSCursor.FrameResizePosition
    private struct Drag {
        let start: CGPoint
        let original: RecordingArea?
        let handle: Handle?
    }

    var onRecord: (() -> Void)?
    var onCancel: (() -> Void)?
    private(set) var area: RecordingArea?
    var countdown: Int? { didSet { refresh() } }
    override var isFlipped: Bool { true }

    private let scale: CGFloat
    private let reduceMotion: () -> Bool
    private let toolbar = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 414, height: 56))
    private let ratioButton = NSPopUpButton(frame: NSRect(x: 62, y: 10, width: 112, height: 36))
    private let sizeLabel = NSTextField(labelWithString: "")
    private var drag: Drag?
    private var animation: Timer?
    private var animatedRect: CGRect?
    private var previousRect: CGRect?
    private var rect: CGRect? { animatedRect ?? area?.rect }
    private var drawing: Bool { drag != nil && drag?.original == nil }
    private let minimum: CGFloat = 18

    init(size: CGSize, scale: CGFloat, reduceMotion: @escaping () -> Bool) {
        self.scale = scale
        self.reduceMotion = reduceMotion
        super.init(frame: CGRect(origin: .zero, size: size))
        appearance = NSAppearance(named: .darkAqua)
        toolbar.material = .hudWindow
        toolbar.state = .active
        toolbar.wantsLayer = true
        toolbar.layer?.cornerRadius = 17
        toolbar.layer?.masksToBounds = true
        toolbar.layer?.borderWidth = 1
        toolbar.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        addSubview(toolbar)

        let cancel = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!,
                              target: self, action: #selector(cancelSelection))
        cancel.frame = NSRect(x: 8, y: 8, width: 36, height: 40)
        cancel.isBordered = false
        cancel.contentTintColor = .white
        cancel.toolTip = "Cancel recording (Esc)"
        cancel.setAccessibilityLabel("Cancel recording")
        toolbar.addSubview(cancel)
        let separator = NSBox(frame: NSRect(x: 48, y: 14, width: 1, height: 28))
        separator.boxType = .separator
        toolbar.addSubview(separator)

        ratioButton.autoenablesItems = false
        ratioButton.font = .systemFont(ofSize: 15, weight: .semibold)
        ratioButton.bezelStyle = .rounded
        ratioButton.setAccessibilityLabel("Aspect ratio")
        ratioButton.toolTip = "Fit the area to an aspect ratio"
        for ratio in Ratio.allCases {
            ratioButton.addItem(withTitle: ratio.rawValue)
            let symbol: String
            switch ratio {
            case .free: symbol = "viewfinder"
            case .landscape: symbol = "rectangle"
            case .square: symbol = "square"
            case .portrait: symbol = "rectangle.portrait"
            }
            ratioButton.lastItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        ratioButton.target = self
        ratioButton.action = #selector(fitRatio)
        toolbar.addSubview(ratioButton)
        sizeLabel.frame = NSRect(x: 175, y: 17, width: 121, height: 22)
        sizeLabel.alignment = .center
        sizeLabel.textColor = .white
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        toolbar.addSubview(sizeLabel)

        let record = RecordButton(title: "Record", target: self, action: #selector(recordSelection))
        record.frame = NSRect(x: 298, y: 10, width: 105, height: 36)
        record.isBordered = false
        record.wantsLayer = true
        record.keyEquivalent = "\r"
        toolbar.addSubview(record)
        toolbar.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func recordSelection() {
        guard area != nil, drag == nil, countdown == nil else { return }
        finishAnimation()
        onRecord?()
    }

    @objc private func cancelSelection() { onCancel?() }

    @objc private func fitRatio() {
        guard let area, let ratio = Ratio(rawValue: ratioButton.titleOfSelectedItem ?? "") else { return }
        finishAnimation()
        let target = area.fitting(ratio)
        self.area = target
        guard !reduceMotion(), area.rect != target.rect else { refresh(); return }
        previousRect = area.rect
        animatedRect = area.rect
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                let t = min(1, (CACurrentMediaTime() - start) / 0.35)
                if t == 1 { self.finishAnimation(); return }
                let progress = t * t * (3 - 2 * t)
                let width = area.rect.width + (target.rect.width - area.rect.width) * progress
                let height = area.rect.height + (target.rect.height - area.rect.height) * progress
                self.animatedRect = CGRect(origin: area.rect.origin, size: CGSize(width: width, height: height))
                self.refresh()
            }
        }
        animation = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func finishAnimation() {
        animation?.invalidate()
        animation = nil
        animatedRect = nil
        previousRect = nil
        refresh()
    }

    private var sizeText: String {
        guard let area else { return "" }
        let dimensions = area.dimensions(scale: scale)
        return "\(dimensions.width) × \(dimensions.height)"
    }

    private func refresh() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        toolbar.isHidden = area == nil || drawing || countdown != nil
        guard !toolbar.isHidden, let rect, let area else { return }
        let width = toolbar.frame.width, height = toolbar.frame.height
        let x = min(max(8, rect.midX - width / 2), bounds.width - width - 8)
        let below = rect.maxY + 17
        let above = rect.minY - height - 17
        let y = below + height <= bounds.height - 8 ? below :
            (above >= 8 ? above : rect.maxY - height - 17)
        toolbar.setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
        sizeLabel.stringValue = sizeText
        ratioButton.selectItem(withTitle: area.ratio.rawValue)
        for (index, ratio) in Ratio.allCases.enumerated() {
            let fitted = area.fitting(ratio).rect
            ratioButton.item(at: index)?.isEnabled = min(fitted.width, fitted.height) >= minimum
        }
    }

    private var handles: [(Handle, CGPoint)] {
        guard let r = rect else { return [] }
        return [(.topLeft, r.origin), (.top, CGPoint(x: r.midX, y: r.minY)),
                (.topRight, CGPoint(x: r.maxX, y: r.minY)), (.right, CGPoint(x: r.maxX, y: r.midY)),
                (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)), (.bottom, CGPoint(x: r.midX, y: r.maxY)),
                (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)), (.left, CGPoint(x: r.minX, y: r.midY))]
    }

    private func hitBox(_ center: CGPoint) -> CGRect {
        CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)
    }

    override func resetCursorRects() {
        guard countdown == nil else { return }
        addCursorRect(bounds, cursor: .crosshair)
        guard let rect, !drawing else { return }
        addCursorRect(rect, cursor: drag == nil ? .openHand : .closedHand)
        for (handle, center) in handles {
            addCursorRect(hitBox(center), cursor: .frameResize(position: handle, directions: .all))
        }
        addCursorRect(toolbar.frame, cursor: .arrow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(0, p.x.rounded()), bounds.width),
                       y: min(max(0, p.y.rounded()), bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        guard countdown == nil else { return }
        finishAnimation()
        let p = point(event)
        if !toolbar.isHidden && toolbar.frame.contains(p) { return }
        let handle = handles.first { hitBox($0.1).contains(p) }?.0
        if handle == nil && area?.rect.contains(p) != true { area = nil }
        drag = Drag(start: p, original: area, handle: handle)
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = point(event)
        let delta = CGSize(width: p.x - drag.start.x, height: p.y - drag.start.y)
        if let original = drag.original {
            if let handle = drag.handle {
                let r = original.rect
                var left = r.minX, right = r.maxX, top = r.minY, bottom = r.maxY
                if [.left, .topLeft, .bottomLeft].contains(handle) {
                    left = max(0, min(left + delta.width, right - minimum))
                }
                if [.right, .topRight, .bottomRight].contains(handle) {
                    right = min(bounds.width, max(right + delta.width, left + minimum))
                }
                if [.top, .topLeft, .topRight].contains(handle) {
                    top = max(0, min(top + delta.height, bottom - minimum))
                }
                if [.bottom, .bottomLeft, .bottomRight].contains(handle) {
                    bottom = min(bounds.height, max(bottom + delta.height, top + minimum))
                }
                let resized = CGRect(x: left, y: top, width: right - left, height: bottom - top)
                area = resized == r ? original : RecordingArea(rect: resized)
            } else {
                area = original.moved(by: delta, in: bounds)
            }
        } else {
            area = RecordingArea(rect: CGRect(origin: drag.start, size: delta))
        }
        refresh()
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        mouseDragged(with: event)
        if drawing, let rect, rect.width < minimum || rect.height < minimum { area = nil }
        drag = nil
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        // Keep even the transparent interior mouse-active for moving the selection.
        NSColor.black.withAlphaComponent(0.01).setFill()
        bounds.fill(using: .copy)
        let shade = NSBezierPath(rect: bounds)
        if let rect { shade.appendRect(rect) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.54).setFill()
        shade.fill()
        guard let rect else {
            hint("Drag to select the recording area     Esc to cancel", at: CGPoint(x: bounds.midX, y: 76))
            return
        }
        let border = NSBezierPath(rect: rect)
        NSColor.black.withAlphaComponent(0.55).setStroke()
        border.lineWidth = 3
        border.stroke()
        NSColor.white.setStroke()
        border.lineWidth = 1.5
        border.stroke()

        if let countdown {
            let x = min(max(88, rect.midX), bounds.width - 88)
            let y = min(max(86, rect.midY), bounds.height - 86)
            background(CGRect(x: x - 82, y: y - 80, width: 164, height: 160), radius: 24)
            text(String(countdown), at: CGPoint(x: x, y: y - 29), size: 61)
            text(sizeText, at: CGPoint(x: x, y: y + 17), size: 14)
            text("Esc to change area", at: CGPoint(x: x, y: y + 58), size: 12)
            for i in 0..<3 {
                (i < countdown ? NSColor.systemRed : .white.withAlphaComponent(0.24)).setFill()
                let step = CGRect(x: x - 21 + CGFloat(i * 16), y: y + 35, width: 10, height: 4)
                NSBezierPath(roundedRect: step, xRadius: 2, yRadius: 2).fill()
            }
            return
        }
        if drawing, let drag {
            let x = drag.start.x == rect.minX ? rect.maxX + 80 : rect.minX - 80
            let y = drag.start.y == rect.minY ? rect.maxY + 28 : rect.minY - 28
            hint(sizeText, at: CGPoint(x: min(max(72, x), bounds.width - 72),
                                       y: min(max(22, y), bounds.height - 22)))
            return
        }
        if let previousRect {
            let outline = NSBezierPath(rect: previousRect)
            outline.setLineDash([5, 5], count: 2, phase: 0)
            NSColor.white.withAlphaComponent(0.65).setStroke()
            outline.stroke()
        }
        if drag != nil {
            NSColor.white.withAlphaComponent(0.45).setStroke()
            for fraction in [1.0 / 3, 2.0 / 3] {
                let x = rect.minX + fraction * rect.width, y = rect.minY + fraction * rect.height
                NSBezierPath.strokeLine(from: CGPoint(x: x, y: rect.minY), to: CGPoint(x: x, y: rect.maxY))
                NSBezierPath.strokeLine(from: CGPoint(x: rect.minX, y: y), to: CGPoint(x: rect.maxX, y: y))
            }
        }
        for (handle, center) in handles {
            let active = drag?.handle == handle || (handle == .topLeft && previousRect != nil)
            let frame = hitBox(center).insetBy(dx: 3.5, dy: 3.5)
            let path = NSBezierPath(roundedRect: frame, xRadius: 2, yRadius: 2)
            (active ? NSColor.systemBlue : .white).setFill()
            path.fill()
            (active ? NSColor.white : .black.withAlphaComponent(0.55)).setStroke()
            path.stroke()
        }
        if rect.minY > 94 && toolbar.frame.minY > rect.minY {
            let message = area?.ratio == .free ? "Drag inside to move or use a handle to resize" :
                "Drag a handle to resize freely"
            hint(message, at: CGPoint(x: min(max(180, rect.midX), bounds.width - 180), y: rect.minY - 40))
        }
    }

    private func background(_ frame: CGRect, radius: CGFloat) {
        let path = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
        NSColor(white: 0.13, alpha: 0.94).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        path.stroke()
    }

    private func hint(_ string: String, at center: CGPoint) {
        let width = (string as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium)]).width + 30
        background(CGRect(x: center.x - width / 2, y: center.y - 18, width: width, height: 36), radius: 12)
        text(string, at: center, size: 14)
    }

    private func text(_ string: String, at center: CGPoint, size: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white
        ]
        let measured = (string as NSString).size(withAttributes: attributes)
        (string as NSString).draw(at: CGPoint(x: center.x - measured.width / 2, y: center.y - measured.height / 2),
                                  withAttributes: attributes)
    }
}
