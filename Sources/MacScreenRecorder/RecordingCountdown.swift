import AppKit
import AVFoundation
import QuartzCore
import RecorderCore

/// A nonactivating HUD that leaves the screen before capture starts.
@MainActor
final class RecordingCountdown: NSObject {
    struct Display {
        let id: CGDirectDisplayID
        let frame: NSRect
        let visibleFrame: NSRect
        var scale: CGFloat = 1

        static func attached() -> [Display] {
            NSScreen.screens.compactMap { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                      CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay else { return nil }
                return Display(id: id, frame: screen.frame, visibleFrame: screen.visibleFrame,
                               scale: screen.backingScaleFactor)
            }
        }
    }

    private let panel: NSPanel
    private let glass: CountdownHoverView
    private let countdownView = NSView()
    private let optionsView = CountdownOptionsView()
    private let optionsBody = NSView()
    private let advancedView = AdvancedHoverView()
    private let advancedButton = NSButton()
    private let leftSettingsCaret = NSImageView()
    private let rightSettingsCaret = NSImageView()
    private let folderClip = NSView()
    private let folderBody = CountdownOptionsView()
    private let folderLabel = NSTextField(labelWithString: "")
    private let chooseFolderButton = NSButton()
    private let defaultFolderButton = NSButton()
    private var folderPanel: NSOpenPanel?
    private let number = NSTextField(labelWithString: "3")
    private let numberMotion = NSView()
    private let titleMotion = NSView()
    private let startingLabel = NSTextField(labelWithString: "Starting recording")
    private let hoverHint = NSTextField(labelWithString: "Hover for options")
    private let audioTitle = NSTextField(labelWithString: "Audio")
    private let nextDisplayButton = NSButton()
    private let areaButton = NSButton()
    private var areaPanel: RecordingAreaPanel?
    private var crop: (display: Display, area: RecordingArea)? {
        didSet {
            let active = crop != nil
            let label = active ? "Edit recording area" : "Select area"
            areaButton.toolTip = active ? "Edit recording area or clear with ×" : label
            areaButton.setAccessibilityLabel(label)
            areaButton.contentTintColor = active ? .black : .white
            areaButton.layer?.backgroundColor = (active ? NSColor.systemYellow : .white.withAlphaComponent(0.10)).cgColor
        }
    }
    private let cancelButton = NSButton()
    private let systemAudioSwitch = NSSwitch()
    private let microphoneSwitch = NSSwitch()
    private let disableVideoSwitch = NSSwitch()
    private let settingsButton = NSButton()
    private var steps: [NSView] = []
    private var audioRows: [NSView] = []
    private var shortcutHints: [NSView] = []
    private var state = CountdownState()
    private var audio = RecordingAudioSettings() {
        didSet { updateVideoOption() }
    }
    private var timer: Task<Void, Never>?
    private var continuation: CheckedContinuation<RecordingSelection?, Never>?
    private var displayID: CGDirectDisplayID = kCGNullDirectDisplay
    private var runID = UUID()
    private var showingOptions = false
    private var transitionTimer: Timer?
    private var transitionProgress = 0.0
    private var transitionVelocity = 0.0
    private var transitionTime = 0.0
    private var transitionCenterX = 0.0
    private var transitionTop = 0.0
    private var showingAdvanced = false
    private var advancedProgress = 0.0
    private var advancedVelocity = 0.0
    private let preferences: RecordingPreferences
    private let chooseDirectory: ((URL) async -> URL?)?
    private let microphoneAuthorizationStatus: () -> AVAuthorizationStatus
    private let requestMicrophoneAccess: () async -> Bool
    private let reduceMotion: () -> Bool
    private let displays: () -> [Display]
    private let areaPreview: (Display) async throws -> NSImage
    private let movePointer: (CGDirectDisplayID, NSPoint) -> Void

    init(preferences: RecordingPreferences = RecordingPreferences(),
         chooseDirectory: ((URL) async -> URL?)? = nil,
         microphoneAuthorizationStatus: @escaping () -> AVAuthorizationStatus = {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }, requestMicrophoneAccess: @escaping () async -> Bool = {
        await AVCaptureDevice.requestAccess(for: .audio)
    }, reduceMotion: @escaping () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }, displays: @escaping () -> [Display] = { Display.attached() },
         areaPreview: @escaping (Display) async throws -> NSImage = RecordingAreaPanel.capturePreview,
         pointerLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation },
         movePointer: @escaping (CGDirectDisplayID, NSPoint) -> Void = { id, point in
        _ = CGDisplayMoveCursorToPoint(id, point)
    }) {
        self.microphoneAuthorizationStatus = microphoneAuthorizationStatus
        self.requestMicrophoneAccess = requestMicrophoneAccess
        self.reduceMotion = reduceMotion
        self.preferences = preferences
        self.chooseDirectory = chooseDirectory
        self.displays = displays
        self.areaPreview = areaPreview
        self.movePointer = movePointer
        let bounds = NSRect(x: 0, y: 0, width: 180, height: 184)
        panel = NSPanel(
            contentRect: bounds,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        glass = CountdownHoverView(frame: bounds)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.setAccessibilityLabel("Recording countdown")

        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 24
        glass.layer?.masksToBounds = true
        // Mask the WindowServer backdrop as well as the foreground layer.
        // A layer corner radius alone leaves a faint rectangular blur outside it.
        let radius: CGFloat = 24
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1),
                           flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        glass.maskImage = mask
        glass.pointerLocation = pointerLocation
        glass.onHover = { [weak self] hovering in self?.setHovering(hovering) }
        panel.contentView = glass

        countdownView.frame = bounds
        countdownView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        countdownView.wantsLayer = true
        countdownView.identifier = NSUserInterfaceItemIdentifier("countdown-content")
        glass.addSubview(countdownView)
        numberMotion.frame = bounds
        numberMotion.wantsLayer = true
        countdownView.addSubview(numberMotion)
        number.font = .monospacedDigitSystemFont(ofSize: 72, weight: .medium)
        number.textColor = .white
        number.alignment = .center
        number.frame = NSRect(x: 20, y: 65, width: 140, height: 92)
        number.setAccessibilityLabel("Recording countdown")
        numberMotion.addSubview(number)
        addLabel("Starting recording", to: countdownView,
                 frame: NSRect(x: 10, y: 40, width: 160, height: 18), size: 12, centered: true,
                 label: startingLabel)
        addLabel("Hover for options", to: countdownView,
                 frame: NSRect(x: 10, y: 5, width: 160, height: 14), size: 10, centered: true,
                 label: hoverHint)
        for index in 0..<3 {
            let step = NSView(frame: NSRect(x: 69 + index * 16, y: 25, width: 10, height: 4))
            step.wantsLayer = true
            step.identifier = NSUserInterfaceItemIdentifier("countdown-segment-\(index)")
            step.layer?.mask = CAShapeLayer()
            glass.addSubview(step)
            steps.append(step)
        }

        optionsView.frame = NSRect(x: -30, y: 0, width: 240, height: 184)
        optionsView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        optionsView.wantsLayer = true
        optionsView.isHidden = true
        glass.addSubview(optionsView)
        optionsBody.frame = NSRect(x: 0, y: 0, width: 240, height: 184)
        optionsBody.wantsLayer = true
        optionsView.addSubview(optionsBody)
        titleMotion.frame = NSRect(x: 0, y: 0, width: 240, height: 184)
        titleMotion.wantsLayer = true
        optionsBody.addSubview(titleMotion)
        addLabel("Audio", to: titleMotion,
                 frame: NSRect(x: 20, y: 148, width: 52, height: 20), size: 13, bold: true,
                 label: audioTitle)
        areaButton.frame = NSRect(x: 74, y: 146, width: 34, height: 24)
        areaButton.image = NSImage(systemSymbolName: "plus.viewfinder", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        areaButton.target = self
        areaButton.action = #selector(selectArea)
        nextDisplayButton.frame = NSRect(x: 116, y: 146, width: 42, height: 24)
        nextDisplayButton.image = Self.nextDisplayImage()
        for button in [areaButton, nextDisplayButton] {
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 7
            button.layer?.borderWidth = 1
            button.layer?.borderColor = NSColor.white.withAlphaComponent(0.17).cgColor
            button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            button.contentTintColor = .white
            optionsBody.addSubview(button)
        }
        nextDisplayButton.toolTip = "Move to next display"
        nextDisplayButton.setAccessibilityLabel("Move to next display")
        nextDisplayButton.target = self
        nextDisplayButton.action = #selector(moveToNextDisplay)
        cancelButton.frame = NSRect(x: 166, y: 146, width: 58, height: 24)
        cancelButton.title = "Cancel"
        cancelButton.font = .systemFont(ofSize: 11, weight: .semibold)
        cancelButton.isBordered = false
        cancelButton.wantsLayer = true
        cancelButton.layer?.cornerRadius = 7
        cancelButton.contentTintColor = .white
        cancelButton.toolTip = "Cancel recording"
        cancelButton.setAccessibilityLabel("Cancel recording")
        cancelButton.target = self
        cancelButton.action = #selector(cancelFromButton)
        optionsBody.addSubview(cancelButton)
        addAudioRow("Mac audio", symbol: "speaker.wave.2", y: 107, control: systemAudioSwitch,
                    action: #selector(systemAudioChanged))
        addAudioRow("Microphone", symbol: "mic", y: 71, control: microphoneSwitch,
                    action: #selector(microphoneChanged))
        addAudioRow("Disable video", symbol: "video.slash", y: 35, control: disableVideoSwitch,
                    action: #selector(updateVideoOption))
        disableVideoSwitch.toolTip = "Save audio only as an MP3"
        addLabel("MP3", to: audioRows[2], frame: NSRect(x: 122, y: 7, width: 32, height: 16), size: 10)
        addShortcutHint(action: .save, width: 88)
        addShortcutHint(action: .trim, width: 116)
        settingsButton.frame = NSRect(x: 137, y: 5, width: 18, height: 20)
        settingsButton.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil)
        settingsButton.isBordered = false
        settingsButton.contentTintColor = .systemOrange
        settingsButton.toolTip = "Allow microphone access in System Settings"
        settingsButton.setAccessibilityLabel("Open microphone permissions")
        settingsButton.target = self
        settingsButton.action = #selector(openMicrophoneSettings)
        settingsButton.isHidden = true
        audioRows[1].addSubview(settingsButton)
        configureAdvanced()
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    }

    func run() async -> RecordingSelection? {
        cancel()
        state = CountdownState()
        crop = nil
        audio = RecordingAudioSettings()
        systemAudioSwitch.state = .off
        microphoneSwitch.state = .off
        microphoneSwitch.isEnabled = true
        microphoneSwitch.toolTip = "Record the default microphone"
        settingsButton.isHidden = true
        chooseFolderButton.isEnabled = true
        updateFolderLabel()
        showOptions(false)
        let attached = displays()
        guard let display = attached.first else { return nil }
        layoutDisplayButtons(attached)
        placePanel(on: display)
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            restartTimer()
            panel.orderFrontRegardless()
            setHovering(glass.containsMouse)
        }
    }

    func cancel() {
        runID = UUID()
        finish(nil)
    }

    @objc private func cancelFromButton() {
        cancel()
    }

    private static func nextDisplayImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 34, height: 18), flipped: false) { bounds in
            let symbols = [("display", 13.0, 11.0), ("arrow.up.arrow.down", 9.0, 27.0)]
            for (name, pointSize, centerX) in symbols {
                let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
                guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(config) else { continue }
                symbol.draw(in: NSRect(x: centerX - symbol.size.width / 2,
                                       y: (bounds.height - symbol.size.height) / 2,
                                       width: symbol.size.width, height: symbol.size.height))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func layoutDisplayButtons(_ displays: [Display]) {
        nextDisplayButton.isHidden = displays.count < 2
        areaButton.setFrameOrigin(NSPoint(x: nextDisplayButton.isHidden ? 124 : 74, y: 146))
    }

    @objc private func selectArea() {
        guard continuation != nil, panel.isVisible, optionsView.acceptsInteraction,
              !state.isWaitingForPermission, !state.isChoosingFolder, disableVideoSwitch.state == .off,
              let display = displays().first(where: { $0.id == displayID }) else { return }
        let picker = RecordingAreaPanel(display: display, area: crop?.area, reduceMotion: reduceMotion,
                                        preview: areaPreview)
        areaPanel = picker
        timer?.cancel()
        stopTransition()
        panel.orderOut(nil)
        picker.onFinish = { [weak self, weak picker] area in
            guard let self, let picker, areaPanel === picker else { return }
            crop = area.map { (display, $0) }
            picker.orderOut(nil)
            areaPanel = nil
            // Restore the compact countdown before checking where the pointer landed.
            state = CountdownState()
            showOptions(false)
            panel.orderFrontRegardless()
            setHovering(glass.containsMouse)
            restartTimer()
        }
        picker.makeKeyAndOrderFront(nil)
    }

    @objc private func moveToNextDisplay() {
        guard continuation != nil, panel.isVisible, optionsView.acceptsInteraction,
              !state.isWaitingForPermission, !state.isChoosingFolder else { return }
        let attached = displays()
        layoutDisplayButtons(attached)
        guard attached.count > 1 else { return }
        let nextIndex = attached.firstIndex { $0.id == displayID }.map { ($0 + 1) % attached.count } ?? 0
        let display = attached[nextIndex]
        crop = nil
        placePanel(on: display)
        let buttonCenter = NSPoint(x: nextDisplayButton.bounds.midX, y: nextDisplayButton.bounds.midY)
        let point = panel.convertPoint(toScreen: nextDisplayButton.convert(buttonCenter, to: nil))
        // Core Graphics measures from the upper-left corner of the destination display.
        movePointer(display.id, NSPoint(x: point.x - display.frame.minX, y: display.frame.maxY - point.y))
        setHovering(glass.containsMouse)
    }

    @objc private func screenParametersChanged(_ notification: Notification) {
        guard continuation != nil else { return }
        let attached = displays()
        // Protect the selection both in the editor and during the normal countdown.
        if let source = areaPanel?.display ?? crop?.display {
            let display = attached.first { $0.id == source.id }
            if display?.frame != source.frame || display?.scale != source.scale { cancel(); return }
        }
        layoutDisplayButtons(attached)
        guard panel.isVisible else { return }
        guard let display = attached.first(where: { $0.id == displayID }) ?? attached.first else { return }
        placePanel(on: display)
        setHovering(glass.containsMouse)
    }

    private func placePanel(on display: Display) {
        displayID = display.id
        let frame = display.visibleFrame
        transitionCenterX = frame.midX
        transitionTop = (frame.midY + countdownView.frame.height / 2).rounded()
        panel.setFrameOrigin(NSPoint(x: (frame.midX - panel.frame.width / 2).rounded(),
                                     y: transitionTop - panel.frame.height))
    }

    private func finish(_ result: RecordingSelection?) {
        stopTransition()
        folderPanel?.cancel(nil)
        folderPanel = nil
        let pending = continuation
        continuation = nil
        timer?.cancel()
        timer = nil
        panel.orderOut(nil)
        areaPanel?.orderOut(nil)
        areaPanel = nil
        pending?.resume(returning: result)
    }

    private func setHovering(_ hovering: Bool) {
        guard continuation != nil, areaPanel == nil, !state.isComplete, hovering != state.isHovering else { return }
        state.setHovering(hovering)
        showOptions(state.isPaused)
        restartTimer()
    }

    private func restartTimer() {
        timer?.cancel()
        timer = nil
        guard continuation != nil, !state.isPaused, !state.isComplete else { return }
        updateNumber()
        timer = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                while !state.isComplete {
                    try await Task.sleep(for: .seconds(1))
                    try Task.checkCancellation()
                    state.tick()
                    if !state.isComplete { updateNumber() }
                }
                panel.orderOut(nil)
                StartupTiming.mark("countdown_hidden")
                // Let WindowServer present the removal before ScreenCaptureKit starts.
                try await Task.sleep(for: .milliseconds(150))
                try Task.checkCancellation()
                StartupTiming.mark("countdown_complete")
                finish(RecordingSelection(displayID: displayID, audio: audio,
                                          disableVideo: disableVideoSwitch.state == .on, area: crop?.area))
            } catch {
                // Hover, cancellation, and permission changes invalidate this timer.
            }
        }
    }

    private func updateNumber() {
        number.stringValue = String(state.remainingSeconds)
        for (index, step) in steps.enumerated() {
            step.layer?.backgroundColor = (index < state.remainingSeconds
                ? NSColor.systemRed : NSColor.white.withAlphaComponent(0.2)).cgColor
        }
        StartupTiming.mark("countdown_\(state.remainingSeconds)")
    }

    private func showOptions(_ visible: Bool) {
        guard visible != showingOptions || !panel.isVisible else { return }
        showingOptions = visible
        countdownView.setAccessibilityHidden(visible)
        optionsView.setAccessibilityHidden(!visible)
        if !visible { showingAdvanced = false }
        requestTransition()
    }

    private func setAdvanced(_ expanded: Bool) {
        guard continuation != nil, areaPanel == nil, showingOptions, !state.isChoosingFolder,
              expanded != showingAdvanced else { return }
        showingAdvanced = expanded
        requestTransition()
    }

    private func requestTransition() {
        if transitionTimer == nil {
            transitionCenterX = panel.frame.midX
            transitionTop = panel.frame.maxY
        }
        guard panel.isVisible, !reduceMotion() else {
            stopTransition()
            transitionProgress = showingOptions ? 1 : 0
            advancedProgress = showingAdvanced ? 1 : 0
            applyTransition(settled: true)
            return
        }

        countdownView.isHidden = false
        optionsView.isHidden = false
        guard transitionTimer == nil else { return }
        transitionTime = CACurrentMediaTime()
        let animation = Timer(timeInterval: 1.0 / 60, target: self,
                              selector: #selector(advanceTransition), userInfo: nil, repeats: true)
        transitionTimer = animation
        // Continue while a switch or button is tracking the pointer.
        RunLoop.main.add(animation, forMode: .common)
        applyTransition(settled: false)
    }

    @objc private func advanceTransition() {
        let now = CACurrentMediaTime()
        let delta = min(now - transitionTime, 0.032)
        transitionTime = now
        let target = showingOptions ? 1.0 : 0.0
        if reduceMotion() {
            transitionProgress = target
            advancedProgress = showingAdvanced ? 1 : 0
            stopTransition()
            applyTransition(settled: true)
            return
        }
        let bodySettled = advanceSpring(&transitionProgress, velocity: &transitionVelocity, target: target, delta: delta)
        let advancedSettled = advanceSpring(&advancedProgress, velocity: &advancedVelocity,
                                           target: showingAdvanced ? 1 : 0, delta: delta)
        let settled = bodySettled && advancedSettled
        if settled {
            stopTransition()
        }
        applyTransition(settled: settled)
    }

    private func stopTransition() {
        transitionTimer?.invalidate()
        transitionTimer = nil
        transitionVelocity = 0
        advancedVelocity = 0
    }

    private func advanceSpring(_ progress: inout Double, velocity: inout Double,
                               target: Double, delta: Double) -> Bool {
        // Exact critically damped spring; retarget without discarding position or velocity.
        let displacement = progress - target
        let coefficient = velocity + 19 * displacement
        let decay = exp(-19 * delta)
        progress = target + (displacement + coefficient * delta) * decay
        velocity = (velocity - 19 * coefficient * delta) * decay
        if abs(target - progress) < 0.0005 && abs(velocity) < 0.008 {
            progress = target
            velocity = 0
            return true
        }
        return false
    }

    private func applyTransition(settled: Bool) {
        let progress = min(1, max(0, transitionProgress))
        // Keep the window and its content offsets on the same whole-point grid.
        // Half-point window sizes were rounded separately from the child frames.
        func aligned(_ value: Double) -> Double { value.rounded() }
        let width = aligned(180 + 60 * progress)
        let advanced = min(1, max(0, advancedProgress))
        let height = aligned(184 + 40 * progress + 96 * advanced)
        let bodyOffset = height - 184
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(NSRect(x: aligned(transitionCenterX - width / 2), y: aligned(transitionTop) - height,
                              width: width, height: height), display: false)
        countdownView.frame = NSRect(x: (width - 180) / 2, y: bodyOffset, width: 180, height: 184)
        optionsView.frame = NSRect(x: (width - 240) / 2, y: 0, width: 240, height: height)
        optionsBody.frame = NSRect(x: 0, y: bodyOffset, width: 240, height: 184)
        countdownView.alphaValue = 1
        optionsView.alphaValue = 1
        numberMotion.alphaValue = 1 - smoothstep(0.04, 0.52, progress)
        let scale = 1 - 0.42 * progress
        var numeralTransform = CATransform3DMakeScale(scale, scale, 1)
        numeralTransform.m41 = 90 * (1 - scale) - 69 * progress
        numeralTransform.m42 = 111 * (1 - scale) + 47 * progress
        numberMotion.layer?.sublayerTransform = numeralTransform
        startingLabel.alphaValue = 1 - smoothstep(0.02, 0.40, progress)
        startingLabel.setFrameOrigin(NSPoint(x: 10 - 16 * progress, y: 40 + 10 * progress))
        hoverHint.alphaValue = 1 - smoothstep(0, 0.25, progress)
        titleMotion.alphaValue = smoothstep(0.35, 0.91, progress)
        titleMotion.layer?.sublayerTransform = CATransform3DMakeTranslation(
            69 * (1 - progress), -47 * (1 - progress), 0
        )
        for (index, row) in audioRows.enumerated() {
            row.alphaValue = smoothstep(index == 0 ? 0.44 : 0.53, index == 0 ? 0.91 : 0.98, progress)
            row.setFrameOrigin(NSPoint(x: 20, y: 107 - 36 * Double(index) - (index == 0 ? 7 : 9) * (1 - progress)))
        }
        layoutShortcutHints(progress: progress)
        let revealedHeight = bodyOffset - aligned(40 * progress)
        advancedView.frame = NSRect(x: 0, y: 0, width: 240, height: 40 + revealedHeight)
        advancedView.alphaValue = smoothstep(0.61, 1, progress)
        advancedButton.frame = NSRect(x: 44, y: 8 + revealedHeight, width: 152, height: 24)
        advancedButton.setAccessibilityValue(showingAdvanced ? "Expanded" : "Collapsed")
        for (caret, x) in [(leftSettingsCaret, 20.0), (rightSettingsCaret, 208.0)] {
            caret.frame = NSRect(x: x, y: 13 + revealedHeight, width: 12, height: 14)
            caret.alphaValue = 1 - smoothstep(0, 0.3, advanced)
            caret.isHidden = advanced == 1
        }
        folderClip.frame = NSRect(x: 0, y: 0, width: 240, height: revealedHeight)
        folderBody.frame = NSRect(x: 0, y: revealedHeight - 96, width: 240, height: 96)
        folderBody.alphaValue = smoothstep(0.25, 0.9, advanced)
        folderBody.acceptsInteraction = showingAdvanced && advanced > 0.65
        folderBody.setAccessibilityHidden(!showingAdvanced)
        applySegments(progress: progress, width: width, offset: bodyOffset)
        nextDisplayButton.alphaValue = cancelButton.alphaValue
        areaButton.alphaValue = cancelButton.alphaValue
        optionsView.acceptsInteraction = showingOptions && progress > 0.65
        if settled {
            countdownView.isHidden = showingOptions
            optionsView.isHidden = !showingOptions
            panel.invalidateShadow()
        }
        CATransaction.commit()
        panel.displayIfNeeded()
    }

    private func applySegments(progress: Double, width: Double, offset: Double) {
        let travel = smoothstep(0.04, 0.94, progress)
        let widen = smoothstep(0.28, 0.93, progress)
        let railWidth = 42 + 16 * widen
        let gap = 6 * (1 - widen)
        let segmentWidth = (railWidth - 2 * gap) / 3
        let height = 4 + 20 * widen
        let center = NSPoint(x: width / 2 + 75 * travel, y: 27 + 131 * travel)
        // The real hit target follows the red capsule as its label appears.
        cancelButton.setFrameOrigin(NSPoint(x: 166 + 75 * (travel - 1), y: center.y - 12))
        cancelButton.alphaValue = smoothstep(0.66, 0.96, progress)
        for (index, step) in steps.enumerated() {
            step.frame = NSRect(x: center.x - railWidth / 2 + Double(index) * (segmentWidth + gap),
                                y: offset + center.y - height / 2, width: segmentWidth + 0.25 * widen, height: height)
            let innerRadius = 2 * (1 - widen)
            let leftRadius = index == 0 ? 2 + 5 * widen : innerRadius
            let rightRadius = index == 2 ? 2 + 5 * widen : innerRadius
            if let mask = step.layer?.mask as? CAShapeLayer {
                mask.frame = step.bounds
                mask.path = segmentPath(size: step.bounds.size, left: leftRadius, right: rightRadius)
            }
            let glow = index < state.remainingSeconds ? 1 : smoothstep(0, 0.35, progress)
            step.layer?.backgroundColor = NSColor.systemRed.blended(
                withFraction: 1 - glow, of: NSColor.white.withAlphaComponent(0.2)
            )?.cgColor
        }
    }

    private func segmentPath(size: NSSize, left: Double, right: Double) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: left, y: 0))
        path.addLine(to: CGPoint(x: size.width - right, y: 0))
        path.addQuadCurve(to: CGPoint(x: size.width, y: right), control: CGPoint(x: size.width, y: 0))
        path.addLine(to: CGPoint(x: size.width, y: size.height - right))
        path.addQuadCurve(to: CGPoint(x: size.width - right, y: size.height), control: CGPoint(x: size.width, y: size.height))
        path.addLine(to: CGPoint(x: left, y: size.height))
        path.addQuadCurve(to: CGPoint(x: 0, y: size.height - left), control: CGPoint(x: 0, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: left))
        path.addQuadCurve(to: CGPoint(x: left, y: 0), control: .zero)
        path.closeSubpath()
        return path
    }

    private func smoothstep(_ start: Double, _ end: Double, _ value: Double) -> Double {
        let progress = min(1, max(0, (value - start) / (end - start)))
        return progress * progress * (3 - 2 * progress)
    }

    private func configureAdvanced() {
        advancedView.frame = NSRect(x: 0, y: 0, width: 240, height: 40)
        advancedView.wantsLayer = true
        advancedView.layer?.masksToBounds = true
        advancedView.identifier = NSUserInterfaceItemIdentifier("advanced-settings")
        advancedView.onHover = { [weak self] hovering in self?.setAdvanced(hovering) }
        optionsView.addSubview(advancedView)
        let divider = NSBox(frame: NSRect(x: 20, y: 39, width: 200, height: 1))
        divider.boxType = .separator
        divider.autoresizingMask = [.minYMargin]
        advancedView.addSubview(divider)
        advancedButton.title = "Settings"
        advancedButton.font = .systemFont(ofSize: 12, weight: .semibold)
        advancedButton.isBordered = false
        advancedButton.alignment = .center
        advancedButton.contentTintColor = .white.withAlphaComponent(0.8)
        advancedButton.setAccessibilityLabel("Settings")
        advancedButton.toolTip = "Hover or click to show more settings"
        advancedButton.target = self
        advancedButton.action = #selector(toggleAdvanced)
        advancedView.addSubview(advancedButton)
        for (caret, identifier) in [(leftSettingsCaret, "settings-caret-left"),
                                    (rightSettingsCaret, "settings-caret-right")] {
            caret.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
            caret.contentTintColor = .white.withAlphaComponent(0.65)
            caret.identifier = NSUserInterfaceItemIdentifier(identifier)
            caret.setAccessibilityElement(false)
            advancedView.addSubview(caret)
        }
        folderClip.wantsLayer = true
        folderClip.layer?.masksToBounds = true
        advancedView.addSubview(folderClip)
        folderBody.wantsLayer = true
        folderClip.addSubview(folderBody)
        addLabel("Save recordings to", to: folderBody,
                 frame: NSRect(x: 20, y: 66, width: 200, height: 18), size: 11)
        folderLabel.frame = NSRect(x: 20, y: 44, width: 200, height: 18)
        folderLabel.font = .systemFont(ofSize: 11)
        folderLabel.textColor = .white.withAlphaComponent(0.65)
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.maximumNumberOfLines = 1
        folderLabel.setAccessibilityLabel("Recording output folder")
        folderBody.addSubview(folderLabel)
        chooseFolderButton.frame = NSRect(x: 20, y: 10, width: 116, height: 26)
        chooseFolderButton.title = "Choose folder…"
        chooseFolderButton.font = .systemFont(ofSize: 12)
        chooseFolderButton.bezelStyle = .rounded
        chooseFolderButton.setAccessibilityLabel("Choose recordings folder")
        chooseFolderButton.target = self
        chooseFolderButton.action = #selector(chooseOutputFolder)
        folderBody.addSubview(chooseFolderButton)
        defaultFolderButton.frame = NSRect(x: 144, y: 10, width: 76, height: 26)
        defaultFolderButton.title = "Use default"
        defaultFolderButton.font = .systemFont(ofSize: 11)
        defaultFolderButton.isBordered = false
        defaultFolderButton.contentTintColor = .white.withAlphaComponent(0.75)
        defaultFolderButton.target = self
        defaultFolderButton.action = #selector(resetOutputFolder)
        defaultFolderButton.toolTip = preferences.defaultOutputDirectory.path
        folderBody.addSubview(defaultFolderButton)
        updateFolderLabel()
    }

    private func updateFolderLabel() {
        folderLabel.stringValue = (preferences.outputDirectory.path as NSString).abbreviatingWithTildeInPath
        folderLabel.toolTip = preferences.outputDirectory.path
        folderLabel.setAccessibilityValue(preferences.outputDirectory.path)
        defaultFolderButton.isEnabled = !preferences.usesDefaultOutputDirectory
    }

    @objc private func toggleAdvanced() { setAdvanced(!showingAdvanced) }

    @objc private func resetOutputFolder() {
        preferences.resetOutputDirectory()
        updateFolderLabel()
    }

    @objc private func chooseOutputFolder() {
        guard continuation != nil, !state.isChoosingFolder else { return }
        state.setChoosingFolder(true)
        chooseFolderButton.isEnabled = false
        restartTimer()
        let currentRun = runID
        Task { @MainActor [weak self] in
            guard let self else { return }
            let selected: URL?
            if let chooseDirectory {
                selected = await chooseDirectory(preferences.outputDirectory)
            } else {
                let picker = Self.makeFolderPanel(directory: preferences.outputDirectory)
                folderPanel = picker
                NSApp.activate(ignoringOtherApps: true)
                let response = await picker.begin()
                if folderPanel === picker { folderPanel = nil }
                selected = response == .OK ? picker.url : nil
            }
            guard runID == currentRun, continuation != nil else { return }
            if let selected { preferences.outputDirectory = selected }
            chooseFolderButton.isEnabled = true
            updateFolderLabel()
            state.setChoosingFolder(false)
            state.setHovering(glass.containsMouse)
            showOptions(state.isPaused)
            restartTimer()
        }
    }

    static func makeFolderPanel(directory: URL) -> NSOpenPanel {
        let picker = NSOpenPanel()
        picker.title = "Choose recordings folder"
        picker.prompt = "Choose"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = true
        picker.directoryURL = directory
        picker.level = .modalPanel
        return picker
    }

    @objc private func updateVideoOption() {
        audioRows[2].isHidden = !audio.hasAudio
        if !audio.hasAudio { disableVideoSwitch.state = .off }
        let audioOnly = disableVideoSwitch.state == .on
        areaButton.isHidden = audioOnly
        startingLabel.stringValue = audioOnly ? "Starting audio (MP3)" : "Starting recording"
        layoutShortcutHints(progress: transitionProgress)
    }

    private func layoutShortcutHints(progress: Double) {
        let audioOnly = disableVideoSwitch.state == .on
        shortcutHints[1].isHidden = audioOnly
        let y = (audio.hasAudio ? 9.0 : 21.0) - 5 * (1 - progress)
        for (index, hint) in shortcutHints.enumerated() {
            hint.alphaValue = smoothstep(0.61, 1, progress)
            let x = index == 0 ? (audioOnly ? 76.0 : 12.0) : 112.0
            hint.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    @objc private func systemAudioChanged() {
        audio.systemAudio = systemAudioSwitch.state == .on
    }

    @objc private func microphoneChanged() {
        guard microphoneSwitch.state == .on else {
            audio.microphone = false
            return
        }
        switch microphoneAuthorizationStatus() {
        case .authorized:
            audio.microphone = true
            updateMicrophoneStatus(allowed: true)
        case .notDetermined:
            state.setWaitingForPermission(true)
            showOptions(true)
            microphoneSwitch.isEnabled = false
            microphoneSwitch.toolTip = "Waiting for microphone permission…"
            restartTimer()
            let currentRun = runID
            let requestAccess = requestMicrophoneAccess
            Task { @MainActor [weak self] in
                let allowed = await requestAccess()
                guard let self, runID == currentRun, continuation != nil else { return }
                audio.microphone = allowed
                microphoneSwitch.state = allowed ? .on : .off
                microphoneSwitch.isEnabled = true
                state.setWaitingForPermission(false)
                state.setHovering(glass.containsMouse)
                updateMicrophoneStatus(allowed: allowed)
                showOptions(state.isPaused)
                restartTimer()
            }
        default:
            audio.microphone = false
            microphoneSwitch.state = .off
            updateMicrophoneStatus(allowed: false)
        }
    }

    private func updateMicrophoneStatus(allowed: Bool) {
        microphoneSwitch.toolTip = allowed ? "Record the default microphone"
            : "Microphone access is off. Allow it in System Settings."
        settingsButton.isHidden = allowed
    }

    @objc private func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    private func addLabel(_ text: String, to view: NSView, frame: NSRect,
                          size: CGFloat, centered: Bool = false, bold: Bool = false,
                          label suppliedLabel: NSTextField? = nil) {
        let label = suppliedLabel ?? NSTextField(labelWithString: text)
        label.frame = frame
        label.font = .systemFont(ofSize: size, weight: bold ? .semibold : .medium)
        label.textColor = NSColor.white.withAlphaComponent(bold ? 1 : 0.75)
        label.alignment = centered ? .center : .left
        view.addSubview(label)
    }

    private func addAudioRow(_ title: String, symbol: String, y: CGFloat,
                             control: NSSwitch, action: Selector) {
        let row = NSView(frame: NSRect(x: 20, y: y, width: 200, height: 30))
        row.wantsLayer = true
        optionsBody.addSubview(row)
        audioRows.append(row)
        let image = NSImageView(frame: NSRect(x: 0, y: 5, width: 18, height: 20))
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image.contentTintColor = NSColor.white.withAlphaComponent(0.8)
        row.addSubview(image)
        addLabel(title, to: row, frame: NSRect(x: 26, y: 5, width: 110, height: 20), size: 12)
        control.frame = NSRect(x: 164, y: 0, width: 36, height: 30)
        control.target = self
        control.action = action
        control.setAccessibilityLabel(title)
        row.addSubview(control)
    }

    private func addShortcutHint(action: GlobalShortcut.Action, width: CGFloat) {
        let group = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 20))
        let title = action == .save ? "Stop and save" : "Stop and trim"
        group.toolTip = "\(title) (\(action.label)); cancels during countdown"
        let destination = action == .save ? "Finder" : "Video Editor"
        let label = NSTextField(labelWithString: "\(action.label) → \(destination)")
        label.frame = NSRect(x: 0, y: 1, width: width, height: 18)
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.textColor = NSColor.white.withAlphaComponent(0.4)
        label.setAccessibilityLabel("\(title): Command Option Shift \(action.label.last!)")
        group.addSubview(label)
        optionsBody.addSubview(group)
        shortcutHints.append(group)
    }
}

@MainActor
private final class CountdownOptionsView: NSView {
    var acceptsInteraction = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        acceptsInteraction ? super.hitTest(point) : nil
    }
}

@MainActor
private final class AdvancedHoverView: NSView {
    var onHover: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

@MainActor
private final class CountdownHoverView: NSVisualEffectView {
    var onHover: ((Bool) -> Void)?
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    private var hoverArea: NSTrackingArea?

    var containsMouse: Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.convertPoint(fromScreen: pointerLocation()), from: nil))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    // Moving the window can queue an exit for its old location after the pointer has followed it.
    override func mouseEntered(with event: NSEvent) { onHover?(containsMouse) }
    override func mouseExited(with event: NSEvent) { onHover?(containsMouse) }
}
