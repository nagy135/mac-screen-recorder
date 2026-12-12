import AppKit
import RecorderCore
import ScreenCaptureKit

/// The panel takes keyboard focus only during area selection, so Escape works without
/// installing a global event tap or asking for Accessibility permission.
@MainActor
final class RecordingAreaPanel: NSPanel {
    let display: RecordingCountdown.Display
    private let canvas: RecordingAreaView
    var onFinish: ((RecordingArea?) -> Void)?
    var area: RecordingArea? { canvas.area }
    override var canBecomeKey: Bool { true }

    // Only the magnified view needs a still image. Exclude our own overlay and cursor.
    static func capturePreview(_ display: RecordingCountdown.Display) async throws -> NSImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let screen = content.displays.first(where: { $0.displayID == display.id }),
              let app = content.applications.first(where: { $0.processID == pid }) else {
            throw CocoaError(.fileReadUnknown)
        }
        let filter = SCContentFilter(display: screen, excludingApplications: [app], exceptingWindows: [])
        filter.includeMenuBar = true
        let config = SCStreamConfiguration()
        config.width = Int(display.frame.width * display.scale)
        config.height = Int(display.frame.height * display.scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return NSImage(cgImage: image, size: display.frame.size)
    }

    init(display: RecordingCountdown.Display, area: RecordingArea?, reduceMotion: @escaping () -> Bool,
         preview: @escaping (RecordingCountdown.Display) async throws -> NSImage) {
        self.display = display
        canvas = RecordingAreaView(size: display.frame.size, scale: display.scale, area: area,
                                   reduceMotion: reduceMotion, preview: { try await preview(display) })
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
        canvas.onFinish = { [weak self] area in self?.onFinish?(area) }
    }

    override func cancelOperation(_ sender: Any?) { onFinish?(nil) }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 {
            if !event.isARepeat { cancelOperation(nil) }
            return
        }
        super.sendEvent(event)
    }
}

/// The crop always stays in display points. Only the preview and overlay geometry are projected.
private struct AreaViewport {
    var zoom: CGFloat = 1
    var offset = CGPoint.zero

    var transform: CGAffineTransform {
        CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: offset.x, ty: offset.y)
    }

    mutating func magnify(by delta: CGFloat, at anchor: CGPoint, in bounds: CGRect) {
        let point = anchor.applying(transform.inverted())
        zoom = min(16, max(1, zoom * (1 + delta)))
        offset = CGPoint(x: anchor.x - point.x * zoom, y: anchor.y - point.y * zoom)
        clamp(in: bounds)
    }

    mutating func pan(by delta: CGPoint, in bounds: CGRect) {
        offset.x += delta.x
        offset.y += delta.y
        clamp(in: bounds)
    }

    private mutating func clamp(in bounds: CGRect) {
        offset.x = min(0, max(bounds.width * (1 - zoom), offset.x))
        offset.y = min(0, max(bounds.height * (1 - zoom), offset.y))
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

    var onFinish: ((RecordingArea?) -> Void)?
    private(set) var area: RecordingArea?
    override var isFlipped: Bool { true }

    private let scale: CGFloat
    private let preview: () async throws -> NSImage
    private var image: NSImage?
    private var loadingPreview = false
    private var previewFailed = false
    private var viewport = AreaViewport()
    private var transform: CGAffineTransform { image == nil ? .identity : viewport.transform }
    private let reduceMotion: () -> Bool
    private let toolbar = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 414, height: 56))
    private let ratioButton = NSPopUpButton(frame: NSRect(x: 62, y: 10, width: 112, height: 36))
    private let sizeLabel = NSTextField(labelWithString: "")
    private var drag: Drag?
    private var animation: Timer?
    private var animatedRect: CGRect?
    private var previousRect: CGRect?
    private var rect: CGRect? { (animatedRect ?? area?.rect)?.applying(transform) }
    private var drawing: Bool { drag != nil && drag?.original == nil }
    private let minimum: CGFloat = 18

    init(size: CGSize, scale: CGFloat, area: RecordingArea?, reduceMotion: @escaping () -> Bool,
         preview: @escaping () async throws -> NSImage) {
        self.area = area
        self.preview = preview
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
        cancel.toolTip = "Clear area and return to countdown (Esc)"
        cancel.setAccessibilityLabel("Clear recording area")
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

        let apply = NSButton(title: "Apply", target: self, action: #selector(applySelection))
        apply.frame = NSRect(x: 298, y: 10, width: 105, height: 36)
        apply.bezelStyle = .rounded
        apply.controlSize = .large
        apply.keyEquivalent = "\r"
        toolbar.addSubview(apply)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func applySelection() {
        guard let area, drag == nil else { return }
        finishAnimation()
        onFinish?(area)
    }

    @objc private func cancelSelection() { onFinish?(nil) }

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
        toolbar.isHidden = area == nil || drawing
        guard !toolbar.isHidden, let rect, let area else { return }
        let width = toolbar.frame.width, height = toolbar.frame.height
        let x = min(max(8, rect.midX - width / 2), bounds.width - width - 8)
        let below = rect.maxY + 17
        let above = rect.minY - height - 17
        let bottom = bounds.height - height - 8
        let y = below <= bottom ? below : (above >= 8 ? above : rect.maxY - height - 17)
        toolbar.setFrameOrigin(CGPoint(x: x.rounded(), y: min(bottom, max(8, y.rounded()))))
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
        addCursorRect(bounds, cursor: .crosshair)
        guard let rect, !drawing else { return }
        if rect.intersects(bounds) {
            addCursorRect(rect.intersection(bounds), cursor: drag == nil ? .openHand : .closedHand)
        }
        for (handle, center) in handles where hitBox(center).intersects(bounds) {
            addCursorRect(hitBox(center), cursor: .frameResize(position: handle, directions: .all))
        }
        addCursorRect(toolbar.frame, cursor: .arrow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func magnify(with event: NSEvent) {
        let anchor = convert(event.locationInWindow, from: nil)
        viewport.magnify(by: event.magnification, at: anchor, in: bounds)
        if viewport.zoom == 1 {
            image = nil
        } else if image == nil && !loadingPreview {
            // Accumulate the first pinch while ScreenCaptureKit prepares the frame.
            loadingPreview = true
            previewFailed = false
            Task { [weak self, preview] in
                let frame = try? await preview()
                guard let self else { return }
                loadingPreview = false
                guard viewport.zoom > 1 else { return }
                image = frame
                if frame == nil {
                    viewport = AreaViewport()
                    previewFailed = true
                }
                refresh()
            }
        }
        refresh()
    }

    override func scrollWheel(with event: NSEvent) {
        guard viewport.zoom > 1, drag == nil else { return }
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        viewport.pan(by: CGPoint(x: event.scrollingDeltaX * factor, y: event.scrollingDeltaY * factor), in: bounds)
        refresh()
    }

    private func displayPoint(_ point: CGPoint) -> CGPoint {
        let p = point.applying(transform.inverted())
        return CGPoint(x: min(max(0, (p.x * scale).rounded() / scale), bounds.width),
                       y: min(max(0, (p.y * scale).rounded() / scale), bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        finishAnimation()
        let location = convert(event.locationInWindow, from: nil)
        if !toolbar.isHidden && toolbar.frame.contains(location) { return }
        let handle = handles.first { hitBox($0.1).contains(location) }?.0
        let p = displayPoint(location)
        if handle == nil && area?.rect.contains(p) != true { area = nil }
        drag = Drag(start: p, original: area, handle: handle)
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = displayPoint(convert(event.locationInWindow, from: nil))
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
        if drawing, let rect = area?.rect, rect.width < minimum || rect.height < minimum { area = nil }
        drag = nil
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        // Keep even the transparent interior mouse-active for moving the selection.
        NSColor.black.withAlphaComponent(0.01).setFill()
        bounds.fill(using: .copy)
        image?.draw(in: bounds.applying(transform), from: .zero, operation: .copy, fraction: 1,
                    respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        let shade = NSBezierPath(rect: bounds)
        if let rect { shade.appendRect(rect) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.54).setFill()
        shade.fill()
        if previewFailed {
            hint("Zoom unavailable. Pinch to retry.", at: CGPoint(x: bounds.midX, y: 32))
        }
        guard let rect else {
            let gesture = image == nil ? "Pinch to zoom" : "Scroll to pan"
            hint("Drag to select     \(gesture)     Esc to clear", at: CGPoint(x: bounds.midX, y: 76))
            return
        }
        let border = NSBezierPath(rect: rect)
        NSColor.black.withAlphaComponent(0.55).setStroke()
        border.lineWidth = 3
        border.stroke()
        NSColor.white.setStroke()
        border.lineWidth = 1.5
        border.stroke()

        if drawing, let drag {
            let start = drag.start.applying(transform)
            let x = start.x == rect.minX ? rect.maxX + 80 : rect.minX - 80
            let y = start.y == rect.minY ? rect.maxY + 28 : rect.minY - 28
            hint(sizeText, at: CGPoint(x: min(max(72, x), bounds.width - 72),
                                       y: min(max(22, y), bounds.height - 22)))
            return
        }
        if let previousRect {
            let outline = NSBezierPath(rect: previousRect.applying(transform))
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
        if rect.minY > 94 && toolbar.frame.minY > rect.minY && rect.intersects(bounds) {
            let message = image == nil ? "Pinch to zoom · Drag a handle to resize" :
                "Scroll to pan · Pinch to zoom out"
            hint(message, at: CGPoint(x: min(max(180, rect.midX), bounds.width - 180), y: rect.minY - 40))
        }
    }

    private func hint(_ string: String, at center: CGPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white
        ]
        let size = (string as NSString).size(withAttributes: attributes)
        let frame = CGRect(x: center.x - size.width / 2 - 15, y: center.y - 18, width: size.width + 30, height: 36)
        let path = NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12)
        NSColor(white: 0.13, alpha: 0.94).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        path.stroke()
        (string as NSString).draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2),
                                  withAttributes: attributes)
    }
}
