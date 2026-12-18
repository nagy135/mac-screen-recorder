import AppKit
import RecorderCore
import ScreenCaptureKit

/// Exercises the real HUD and its tracking-event handlers without recording the desktop.
@main
struct CountdownCheck {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Keep the live pointer from competing with the app-local tracking events below.
        let trackingMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseEntered, .mouseExited]) { _ in nil }
        Task { @MainActor in
            do {
                if CommandLine.arguments.contains("--area-only") {
                    try await checkArea(event: NSEvent())
                    print("Recording area HUD passed")
                    app.terminate(nil)
                    return
                }
                if CommandLine.arguments.contains("--settings-only") {
                    let event = NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
                                                  modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                  context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                    try await checkAdvanced(event: event)
                    print("Settings HUD passed: stable expansion, carets, native folder dialog, saved folder, cancellation and reset")
                    app.terminate(nil)
                    return
                }
                let pointer = TestPointer()
                let countdown = RecordingCountdown(microphoneAuthorizationStatus: { .authorized },
                                                   pointerLocation: { pointer.location })
                let result = Task { await countdown.run() }
                try await Task.sleep(for: .milliseconds(100))
                let panel = app.windows.first { $0.isVisible && $0 is NSPanel }!
                let content = panel.contentView!
                let event = NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
                                              modifierFlags: [], timestamp: 0,
                                              windowNumber: panel.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 0, pressure: 0)!
                pointer.exit(content, event: event)
                try await Task.sleep(for: .milliseconds(2_100))
                let number = descendants(content).compactMap { $0 as? NSTextField }
                    .first { $0.accessibilityLabel() == "Recording countdown" }!
                precondition(number.stringValue == "1", "Countdown must run 3, 2, 1; received \(number.stringValue)")
                let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
                let top = panel.frame.maxY
                pointer.enter(content, event: event)
                try await Task.sleep(for: .milliseconds(100))
                precondition(panel.frame.width > 180 && panel.frame.width < 240,
                             "Morph must animate the shell between its endpoints")
                let countdownView = descendants(content).first { $0.identifier?.rawValue == "countdown-content" }!
                let segments = descendants(content).filter { $0.identifier?.rawValue.hasPrefix("countdown-segment-") == true }
                    .sorted { $0.identifier!.rawValue < $1.identifier!.rawValue }
                precondition(segments.count == 3 && segments[0].frame.midY > 27 && segments[0].frame.midY < 158,
                             "Red countdown segments must travel upward toward Cancel")
                precondition(segments[0].frame.height > 4 && segments[0].frame.height < 24,
                             "The moving segments must grow into the button capsule")
                saveSnapshot(content, to: "dist/countdown-morph-transition.png")
                try await saveWindowSnapshot(panel, to: "dist/countdown-morph-window.png")
                try await Task.sleep(for: .milliseconds(650))
                precondition(panel.frame.width == 240, "Hover must expand the HUD")
                precondition(descendants(content).compactMap { $0 as? NSTextField }.contains {
                    $0.stringValue == "⌘⌥⇧D to stop or cancel" && !$0.isHiddenOrHasHiddenAncestor
                })
                precondition(abs(panel.frame.midX - center.x) < 1 && abs(panel.frame.maxY - top) < 1,
                             "Morph must keep the HUD's horizontal center and top edge fixed")
                precondition(countdownView.isHidden, "Settling must hide outgoing countdown content")
                let cancel = descendants(content).compactMap { $0 as? NSButton }
                    .first { $0.accessibilityLabel() == "Cancel recording" }!
                let capsule = segments.reduce(NSRect.null) { $0.union($1.frame) }
                let cancelFrame = content.convert(cancel.bounds, from: cancel)
                precondition(abs(capsule.minX - cancelFrame.minX) < 0.5 &&
                             abs(capsule.maxX - cancelFrame.maxX) < 0.5 &&
                             capsule.minY == cancelFrame.minY && capsule.height == cancelFrame.height,
                             "The red segments must join into the actual Cancel button background")
                let switches = descendants(content).compactMap { $0 as? NSSwitch }
                let systemAudio = switches.first { $0.accessibilityLabel() == "Mac audio" }!
                let microphone = switches.first { $0.accessibilityLabel() == "Microphone" }!
                let disableVideo = switches.first { $0.accessibilityLabel() == "Disable video" }!
                precondition(systemAudio.state == .off && microphone.state == .off)
                precondition(disableVideo.isHiddenOrHasHiddenAncestor && disableVideo.state == .off)
                systemAudio.state = .on
                systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
                precondition(!disableVideo.isHiddenOrHasHiddenAncestor && disableVideo.state == .off)
                disableVideo.state = .on
                disableVideo.sendAction(disableVideo.action, to: disableVideo.target)
                systemAudio.state = .off
                systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
                precondition(disableVideo.isHiddenOrHasHiddenAncestor && disableVideo.state == .off)
                microphone.state = .on
                microphone.sendAction(microphone.action, to: microphone.target)
                precondition(!disableVideo.isHiddenOrHasHiddenAncestor && disableVideo.state == .off)
                let micFrame = content.convert(microphone.bounds, from: microphone)
                let videoFrame = content.convert(disableVideo.bounds, from: disableVideo)
                precondition(videoFrame.maxY < micFrame.minY && videoFrame.minX == micFrame.minX)
                precondition(content.hitTest(NSPoint(x: videoFrame.midX, y: videoFrame.midY)) === disableVideo)
                disableVideo.state = .on
                disableVideo.sendAction(disableVideo.action, to: disableVideo.target)
                precondition(microphone.state == .on, "Audio choices must be independent")
                systemAudio.state = .on
                systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
                precondition(disableVideo.state == .on)
                microphone.state = .off
                microphone.sendAction(microphone.action, to: microphone.target)
                precondition(disableVideo.state == .on && !disableVideo.isHiddenOrHasHiddenAncestor)
                microphone.state = .on
                microphone.sendAction(microphone.action, to: microphone.target)
                saveSnapshot(content, to: "dist/countdown-audio-options.png")
                try await saveWindowSnapshot(panel, to: "dist/countdown-audio-window.png")
                try await Task.sleep(for: .milliseconds(3_200))
                precondition(panel.isVisible, "Hover must pause longer than the original countdown")
                pointer.exit(content, event: event)
                try await Task.sleep(for: .milliseconds(750))
                precondition(panel.frame.width == 180)
                precondition(number.superview?.layer?.sublayerTransform.m11 == 1 &&
                             segments[0].frame == NSRect(x: 69, y: 25, width: 10, height: 4),
                             "Returning must restore the original numeral scale and red segments")
                precondition(number.stringValue == "3", "Leaving must restart from three")
                saveSnapshot(content, to: "dist/countdown-restarted.png")
                try await Task.sleep(for: .milliseconds(350))
                precondition(number.stringValue == "2")
                try await saveWindowSnapshot(panel, to: "dist/countdown-rounded-window.png")
                pointer.enter(content, event: event)
                try await Task.sleep(for: .milliseconds(30))
                let reversingWidth = panel.frame.width
                pointer.exit(content, event: event)
                precondition(panel.frame.width == reversingWidth, "Reversing must not jump to an endpoint")
                try await Task.sleep(for: .milliseconds(30))
                pointer.enter(content, event: event)
                try await Task.sleep(for: .milliseconds(750))
                precondition(panel.frame.width == 240, "Rapid hover reversals must finish expanded")
                precondition(countdownView.isHidden, "An old transition must not hide the incoming settings")
                precondition(systemAudio.state == .on, "Re-entering must retain choices")
                pointer.exit(content, event: event)
                let restarted = ContinuousClock.now
                let selected = await result.value
                precondition(restarted.duration(to: .now) >= .seconds(3))
                precondition(selected?.audio == RecordingAudioSettings(systemAudio: true, microphone: true))
                precondition(selected?.format == .mp3)
                precondition(!panel.isVisible, "HUD must be hidden before capture")

                let cancelled = Task { await countdown.run() }
                try await Task.sleep(for: .milliseconds(100))
                pointer.enter(content, event: event)
                precondition(systemAudio.state == .off, "Each recording starts with audio off")
                precondition(disableVideo.state == .off && disableVideo.isHiddenOrHasHiddenAncestor)
                let cancelButton = descendants(content).compactMap { $0 as? NSButton }
                    .first { $0.accessibilityLabel() == "Cancel recording" }!
                cancelButton.performClick(nil)
                precondition(!panel.isVisible, "The cancel button must close the HUD")
                countdown.cancel()
                let cancelledResult = await cancelled.value
                precondition(cancelledResult == nil, "Cancellation must return no settings")
                precondition(!panel.isVisible)

                let hiding = Task { await countdown.run() }
                try await Task.sleep(for: .milliseconds(100))
                pointer.exit(content, event: event)
                for _ in 0..<400 {
                    if !panel.isVisible { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                precondition(!panel.isVisible, "Countdown must hide before capture")
                countdown.cancel()
                let hidingResult = await hiding.value
                precondition(hidingResult == nil, "Cancellation during hide delay must prevent capture")
                try await checkPermission(allowed: true, event: event)
                try await checkPermission(allowed: false, event: event)
                try await checkCancelledPermission(event: event)
                try await checkReducedMotion(event: event)
                try await checkAdvanced(event: event)
                try await checkDisplayCycling(event: event)
                try await checkArea(event: event)
                print("Countdown HUD passed: red-segment morph, stable Settings hover/reversal, folded carets, folder selection/cancel/reset, paused and cancelled dialogs, reduced motion, audio selection and MP3 mode, countdown reset, cancellation, permission prompts, display cycling with pointer handoff, and recording area selection")
                app.terminate(nil)
            } catch {
                fatalError("Countdown HUD check failed: \(error)")
            }
        }
        app.run()
        if let trackingMonitor { NSEvent.removeMonitor(trackingMonitor) }
    }

    @MainActor
    private static func checkReducedMotion(event: NSEvent) async throws {
        var reduced = false
        let pointer = TestPointer()
        let countdown = RecordingCountdown(shortcutAvailable: false, reduceMotion: { reduced },
                                           pointerLocation: { pointer.location })
        let result = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let content = panel.contentView!
        pointer.exit(content, event: event)
        pointer.enter(content, event: event)
        try await Task.sleep(for: .milliseconds(60))
        reduced = true
        try await Task.sleep(for: .milliseconds(50))
        precondition(panel.frame.width == 240, "Enabling Reduce Motion during a transition must snap to settings")
        precondition(descendants(content).allSatisfy { $0.contentFilters.isEmpty },
                     "Reduced motion must leave no content blur filters")
        pointer.exit(content, event: event)
        precondition(panel.frame.width == 180, "Reduce Motion must return to countdown immediately")
        let labels = descendants(content).compactMap { $0 as? NSTextField }
        precondition(labels.contains { $0.stringValue == "Stop with the menu bar dot" && !$0.isHiddenOrHasHiddenAncestor })
        pointer.enter(content, event: event)
        precondition(panel.frame.width == 240, "Reduce Motion must open settings immediately")
        precondition(labels.contains { $0.stringValue == "Click the menu bar dot to stop or cancel" && !$0.isHiddenOrHasHiddenAncestor })
        precondition(!labels.contains { $0.stringValue.contains(GlobalShortcut.label) })
        let advanced = descendants(content).first { $0.identifier?.rawValue == "advanced-settings" }!
        advanced.mouseEntered(with: event)
        precondition(panel.frame.height == 320, "Reduce Motion must expand Advanced immediately")
        advanced.mouseExited(with: event)
        precondition(panel.frame.height == 224, "Reduce Motion must collapse Advanced immediately")
        countdown.cancel()
        let selected = await result.value
        precondition(selected == nil)
    }

    @MainActor
    private static func checkAdvanced(event: NSEvent) async throws {
        let suite = "com.nagy135.mac-screen-recorder.hud-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaultFolder = root.appendingPathComponent("Default", isDirectory: true)
        let chosenFolder = root.appendingPathComponent("Chosen folder", isDirectory: true)
        try FileManager.default.createDirectory(at: defaultFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let preferences = RecordingPreferences(defaults: defaults, defaultOutputDirectory: defaultFolder)
        var resolveFolder: CheckedContinuation<URL?, Never>?
        var pickerDirectory: URL?
        let pointer = TestPointer()
        let countdown = RecordingCountdown(preferences: preferences, chooseDirectory: { directory in
            pickerDirectory = directory
            return await withCheckedContinuation { resolveFolder = $0 }
        }, pointerLocation: { pointer.location })
        let result = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let content = panel.contentView!
        pointer.enter(content, event: event)
        try await Task.sleep(for: .milliseconds(750))
        precondition(panel.frame.height == 224)
        let advanced = descendants(content).first { $0.identifier?.rawValue == "advanced-settings" }!
        let buttons = descendants(content).compactMap { $0 as? NSButton }
        let header = buttons.first { $0.accessibilityLabel() == "Settings" }!
        let choose = buttons.first { $0.accessibilityLabel() == "Choose recordings folder" }!
        let reset = buttons.first { $0.title == "Use default" }!
        let label = descendants(content).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityLabel() == "Recording output folder" }!
        let top = panel.frame.maxY
        let headerY = panel.convertToScreen(content.convert(header.bounds, from: header)).midY
        let carets = descendants(content).filter { $0.identifier?.rawValue.hasPrefix("settings-caret-") == true }
        precondition(header.title == "Settings" && header.image == nil && carets.count == 2)
        precondition(carets.allSatisfy { !$0.isHidden && $0.alphaValue == 1 }, "Both down carets must be visible when folded")
        let pinnedViews: [NSView] = [header] + descendants(content).filter {
            $0 is NSSwitch || ($0 as? NSTextField)?.stringValue == "Audio" ||
            ($0 as? NSButton)?.accessibilityLabel() == "Cancel recording" ||
            ($0 as? NSTextField)?.stringValue.contains("→") == true
        }
        let pinnedFrames = pinnedViews.map { panel.convertToScreen(content.convert($0.bounds, from: $0)) }
        saveSnapshot(content, to: "dist/countdown-settings-folded.png")
        try await saveWindowSnapshot(panel, to: "dist/countdown-settings-folded-window.png")
        advanced.mouseEntered(with: event)
        var maxDrift = 0.0
        var maxFractionalPixel = 0.0
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(13))
            for (view, original) in zip(pinnedViews, pinnedFrames) {
                let frame = panel.convertToScreen(content.convert(view.bounds, from: view))
                maxDrift = max(maxDrift, abs(frame.minX - original.minX), abs(frame.minY - original.minY))
                let pixelY = frame.minY * panel.backingScaleFactor
                maxFractionalPixel = max(maxFractionalPixel, abs(pixelY - pixelY.rounded()))
            }
        }
        precondition(maxDrift < 0.001, "Settings expansion moved upper content by \(maxDrift) points")
        precondition(maxFractionalPixel < 0.001, "Settings content landed between backing pixels by \(maxFractionalPixel)")
        precondition(carets.allSatisfy { $0.isHidden }, "The carets must disappear when expanded")
        precondition(panel.frame.height == 320)
        precondition(abs(panel.frame.maxY - top) < 1 &&
                     abs(panel.convertToScreen(content.convert(header.bounds, from: header)).midY - headerY) < 1,
                     "Advanced must expand downward without moving its hover target")
        precondition(label.toolTip == defaultFolder.path && !reset.isEnabled)
        saveSnapshot(content, to: "dist/countdown-settings-expanded.png")
        try await saveWindowSnapshot(panel, to: "dist/countdown-settings-expanded-window.png")
        advanced.mouseExited(with: event)
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(13))
            for (view, original) in zip(pinnedViews, pinnedFrames) {
                let frame = panel.convertToScreen(content.convert(view.bounds, from: view))
                precondition(abs(frame.minX - original.minX) < 0.001 && abs(frame.minY - original.minY) < 0.001,
                             "Settings collapse must keep upper content stationary")
            }
        }
        precondition(panel.frame.height == 224 && carets.allSatisfy { !$0.isHidden && $0.alphaValue == 1 },
                     "Both down carets must return when folded")
        advanced.mouseEntered(with: event)
        try await Task.sleep(for: .milliseconds(30))
        advanced.mouseExited(with: event)
        try await Task.sleep(for: .milliseconds(30))
        advanced.mouseEntered(with: event)
        try await Task.sleep(for: .milliseconds(750))
        precondition(panel.frame.height == 320, "Advanced hover reversal must finish expanded")

        let picker = RecordingCountdown.makeFolderPanel(directory: defaultFolder)
        precondition(picker.canChooseDirectories && !picker.canChooseFiles &&
                     !picker.allowsMultipleSelection && picker.canCreateDirectories,
                     "Use the native, single-folder picker")
        choose.performClick(nil)
        try await Task.sleep(for: .milliseconds(50))
        precondition(pickerDirectory == defaultFolder && !choose.isEnabled)
        pointer.exit(content, event: event)
        advanced.mouseExited(with: event)
        try await Task.sleep(for: .milliseconds(3_200))
        precondition(panel.isVisible && panel.frame.height == 320, "Folder selection must hold the HUD open and pause capture")
        resolveFolder!.resume(returning: chosenFolder)
        try await Task.sleep(for: .milliseconds(50))
        precondition(preferences.outputDirectory.standardizedFileURL == chosenFolder.standardizedFileURL)
        pointer.enter(content, event: event)
        advanced.mouseEntered(with: event)
        try await Task.sleep(for: .milliseconds(750))
        precondition(label.toolTip == chosenFolder.path && reset.isEnabled)

        choose.performClick(nil)
        try await Task.sleep(for: .milliseconds(50))
        resolveFolder!.resume(returning: nil)
        try await Task.sleep(for: .milliseconds(50))
        precondition(preferences.outputDirectory.standardizedFileURL == chosenFolder.standardizedFileURL,
                     "Cancelling the folder dialog must preserve the chosen directory")
        pointer.enter(content, event: event)
        advanced.mouseEntered(with: event)
        try await Task.sleep(for: .milliseconds(750))
        reset.performClick(nil)
        precondition(preferences.usesDefaultOutputDirectory && label.toolTip == defaultFolder.path)

        choose.performClick(nil)
        try await Task.sleep(for: .milliseconds(50))
        countdown.cancel()
        let selected = await result.value
        precondition(selected == nil)
        let next = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        resolveFolder!.resume(returning: chosenFolder)
        try await Task.sleep(for: .milliseconds(50))
        precondition(preferences.usesDefaultOutputDirectory,
                     "A cancelled run's folder dialog must not change the next recording's preferences")
        countdown.cancel()
        let nextResult = await next.value
        precondition(nextResult == nil)

        // Exercise the real NSOpenPanel callback as well as the simulated selection cases.
        let native = RecordingCountdown(preferences: preferences, reduceMotion: { true },
                                        pointerLocation: { pointer.location })
        let nativeResult = Task { await native.run() }
        try await Task.sleep(for: .milliseconds(100))
        let nativeHUD = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let nativeContent = nativeHUD.contentView!
        pointer.enter(nativeContent, event: event)
        let nativeAdvanced = descendants(nativeContent).first { $0.identifier?.rawValue == "advanced-settings" }!
        nativeAdvanced.mouseEntered(with: event)
        let nativeChoose = descendants(nativeContent).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "Choose recordings folder" }!
        nativeChoose.performClick(nil)
        var openPanel: NSOpenPanel?
        for _ in 0..<100 {
            openPanel = NSApp.windows.compactMap { $0 as? NSOpenPanel }.first { $0.isVisible }
            if openPanel != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(openPanel != nil, "Choose folder must display the real macOS folder dialog")
        openPanel!.cancel(nil)
        try await Task.sleep(for: .milliseconds(100))
        precondition(preferences.usesDefaultOutputDirectory, "Cancelling the native dialog must leave preferences unchanged")
        native.cancel()
        let cancelledNative = await nativeResult.value
        precondition(cancelledNative == nil)
    }

    @MainActor
    private static func checkPermission(allowed: Bool, event: NSEvent) async throws {
        var resolvePermission: CheckedContinuation<Bool, Never>?
        let pointer = TestPointer()
        let countdown = RecordingCountdown(microphoneAuthorizationStatus: { .notDetermined },
                                           requestMicrophoneAccess: {
            await withCheckedContinuation { resolvePermission = $0 }
        }, pointerLocation: { pointer.location })
        let result = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let content = panel.contentView!
        pointer.enter(content, event: event)
        let microphone = descendants(content).compactMap { $0 as? NSSwitch }
            .first { $0.accessibilityLabel() == "Microphone" }!
        microphone.state = .on
        microphone.sendAction(microphone.action, to: microphone.target)
        pointer.exit(content, event: event)
        try await Task.sleep(for: .milliseconds(3_200))
        precondition(panel.isVisible && panel.frame.width == 240, "Permission prompt must hold the controls open")
        precondition(!microphone.isEnabled)
        resolvePermission!.resume(returning: allowed)
        try await Task.sleep(for: .milliseconds(50))
        precondition(microphone.isEnabled)
        precondition(microphone.state == (allowed ? .on : .off))
        let video = descendants(content).compactMap { $0 as? NSSwitch }
            .first { $0.accessibilityLabel() == "Disable video" }!
        precondition(video.superview?.isHidden == !allowed && video.state == .off)
        pointer.exit(content, event: event)
        let selected = await result.value
        precondition(selected?.audio == RecordingAudioSettings(microphone: allowed))
        precondition(selected?.format == .mp4)
    }

    @MainActor
    private static func checkCancelledPermission(event: NSEvent) async throws {
        var resolvePermission: CheckedContinuation<Bool, Never>?
        let pointer = TestPointer()
        let countdown = RecordingCountdown(microphoneAuthorizationStatus: { .notDetermined },
                                           requestMicrophoneAccess: {
            await withCheckedContinuation { resolvePermission = $0 }
        }, pointerLocation: { pointer.location })
        let cancelled = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let content = panel.contentView!
        pointer.enter(content, event: event)
        let microphone = descendants(content).compactMap { $0 as? NSSwitch }
            .first { $0.accessibilityLabel() == "Microphone" }!
        microphone.state = .on
        microphone.sendAction(microphone.action, to: microphone.target)
        try await Task.sleep(for: .milliseconds(50))
        countdown.cancel()
        let cancelledResult = await cancelled.value
        precondition(cancelledResult == nil)
        let next = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        resolvePermission!.resume(returning: true)
        try await Task.sleep(for: .milliseconds(50))
        precondition(microphone.state == .off, "A cancelled permission request must not change the next run")
        countdown.cancel()
        let nextResult = await next.value
        precondition(nextResult == nil)
    }

    private final class TrackpadEvent: NSEvent {
        var anchor = CGPoint.zero
        var amount: CGFloat = 0
        var pan = CGPoint.zero
        override var magnification: CGFloat { amount }
        override var locationInWindow: NSPoint { anchor }
        override var scrollingDeltaX: CGFloat { pan.x }
        override var scrollingDeltaY: CGFloat { pan.y }
        override var hasPreciseScrollingDeltas: Bool { true }
    }

    @MainActor
    private static func checkArea(event: NSEvent) async throws {
        let pointer = TestPointer()
        let display = RecordingCountdown.Display(id: 42, frame: NSRect(x: 80, y: 90, width: 800, height: 580),
                                                 visibleFrame: NSRect(x: 80, y: 90, width: 800, height: 580), scale: 2)
        var attached = [display]
        var reduced = false
        let countdown = RecordingCountdown(microphoneAuthorizationStatus: { .authorized },
                                           reduceMotion: { reduced }, displays: { attached }, areaPreview: { screen in
            precondition(screen.id == display.id)
            return NSImage(size: screen.frame.size, flipped: true) { bounds in
                NSColor.systemTeal.setFill()
                bounds.fill()
                NSColor.systemOrange.setFill()
                CGRect(x: 220, y: 140, width: 480, height: 270).fill()
                return true
            }
        }, pointerLocation: { pointer.location })
        let task = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let content = panel.contentView!
        pointer.enter(content, event: event)
        try await Task.sleep(for: .milliseconds(650))
        let button = descendants(content).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "Select area" }!
        let switches = descendants(content).compactMap { $0 as? NSSwitch }
        let audio = switches.first { $0.accessibilityLabel() == "Mac audio" }!
        let disable = switches.first { $0.accessibilityLabel() == "Disable video" }!
        audio.state = .on
        audio.sendAction(audio.action, to: audio.target)
        disable.state = .on
        disable.sendAction(disable.action, to: disable.target)
        precondition(button.isHidden)
        disable.state = .off
        disable.sendAction(disable.action, to: disable.target)
        precondition(!button.isHidden && button.image != nil)
        button.performClick(nil)
        pointer.exit(content, event: event)
        func editor() -> RecordingAreaPanel {
            NSApp.windows.compactMap { $0 as? RecordingAreaPanel }.first { $0.isVisible }!
        }
        var picker = editor()
        var view: NSView { picker.contentView! }
        precondition(!panel.isVisible && picker.frame == display.frame)
        let buttons = descendants(view).compactMap { $0 as? NSButton }
        let popup = buttons.compactMap { $0 as? NSPopUpButton }.first!
        var apply: NSButton { descendants(view).compactMap { $0 as? NSButton }.first { $0.title == "Apply" }! }
        let neutral = button.layer!.backgroundColor!
        let gesture = TrackpadEvent()
        func pinch(_ amount: CGFloat, at point: CGPoint) {
            gesture.anchor = view.convert(point, to: nil)
            gesture.amount = amount
            view.magnify(with: gesture)
        }
        func drag(_ x: CGFloat, _ y: CGFloat, to endX: CGFloat, _ endY: CGFloat) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                let p = type == .leftMouseDown ? CGPoint(x: x, y: y) : CGPoint(x: endX, y: endY)
                let mouse = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [],
                                              timestamp: 0, windowNumber: picker.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 1, pressure: 1)!
                picker.sendEvent(mouse)
            }
        }
        func fit(_ ratio: RecordingArea.Ratio) {
            popup.selectItem(withTitle: ratio.rawValue)
            popup.sendAction(popup.action, to: popup.target)
        }
        precondition(apply.isHiddenOrHasHiddenAncestor)
        drag(130, 100, to: 134, 101)
        precondition(picker.area == nil)
        drag(100, 120, to: 680, 440)
        drag(100, 280, to: -10, 290)
        precondition(picker.area?.rect == CGRect(x: 0, y: 120, width: 680, height: 320))
        drag(340, 120, to: 335, -10)
        precondition(picker.area?.rect == CGRect(x: 0, y: 0, width: 680, height: 440))
        drag(50, 50, to: 850, 610)
        precondition(picker.area?.rect == CGRect(x: 120, y: 140, width: 680, height: 440))
        drag(50, 50, to: 52, 52)
        drag(680, 440, to: 100, 120)
        precondition(picker.area?.rect == CGRect(x: 100, y: 120, width: 580, height: 320))
        precondition(!apply.isHiddenOrHasHiddenAncestor)
        fit(.square)
        try await Task.sleep(for: .milliseconds(450))
        precondition(picker.area?.rect == CGRect(x: 100, y: 120, width: 320, height: 320))
        reduced = true
        drag(230, 250, to: 350, 270)
        precondition(picker.area?.rect == CGRect(x: 220, y: 140, width: 320, height: 320))
        precondition(picker.area?.ratio == .square)
        drag(540, 460, to: 700, 442)
        precondition(picker.area?.ratio == .free && popup.titleOfSelectedItem == "Free")
        fit(.landscape)
        let expected = CGRect(x: 220, y: 140, width: 480, height: 270)
        precondition(picker.area?.rect == expected)
        saveSnapshot(view, to: "dist/countdown-area.png")
        apply.performClick(nil)
        precondition(!picker.isVisible && panel.isVisible && panel.frame.width == 180)
        let number = descendants(content).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityLabel() == "Recording countdown" }!
        precondition(number.stringValue == "3")
        pointer.enter(content, event: event)
        precondition(button.layer?.backgroundColor == NSColor.systemYellow.cgColor)
        precondition(audio.state == .on)
        let mic = switches.first { $0.accessibilityLabel() == "Microphone" }!
        mic.state = .on
        mic.sendAction(mic.action, to: mic.target)
        disable.state = .on
        disable.sendAction(disable.action, to: disable.target)
        precondition(button.isHidden)
        disable.state = .off
        disable.sendAction(disable.action, to: disable.target)
        precondition(!button.isHidden && button.layer?.backgroundColor != neutral)
        saveSnapshot(content, to: "dist/countdown-cropped.png")
        try await Task.sleep(for: .milliseconds(3200))
        precondition(panel.isVisible, "Hover must pause the normal countdown with a crop")
        button.performClick(nil)
        picker = editor()
        precondition(picker.area?.rect == expected && picker.area?.ratio == .landscape)
        pinch(1, at: expected.origin)
        try await Task.sleep(for: .milliseconds(100))
        precondition(picker.area?.rect == expected, "Pinching must leave the capture rect unchanged")
        saveSnapshot(view, to: "dist/countdown-zoom.png")
        drag(220, 140, to: 221, 141)
        precondition(picker.area?.rect == CGRect(x: 220.5, y: 140.5, width: 479.5, height: 269.5),
                     "A one-point drag at 2× zoom should move the corner one Retina pixel")
        gesture.pan = CGPoint(x: -2000, y: -2000)
        view.scrollWheel(with: gesture)
        drag(600, 240, to: 603, 243)
        let edited = CGRect(x: 220.5, y: 140.5, width: 481, height: 271)
        precondition(picker.area?.rect == edited, "Panning must stop at the display edges")
        apply.performClick(nil)
        precondition(panel.isVisible && panel.frame.width == 240, "Returning under the pointer must stay paused")
        pointer.exit(content, event: event)
        let selected = await task.value
        precondition(selected?.area?.rect == edited && selected?.displayID == 42)
        precondition(selected?.audio == RecordingAudioSettings(systemAudio: true, microphone: true))
        precondition(selected?.format == .mp4 && !picker.isVisible)

        let cleared = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        pointer.enter(content, event: event)
        precondition(button.layer?.backgroundColor == neutral)
        audio.state = .on
        audio.sendAction(audio.action, to: audio.target)
        button.performClick(nil)
        picker = editor()
        precondition(picker.area == nil)
        pinch(1, at: .zero)
        try await Task.sleep(for: .milliseconds(100))
        drag(200, 200, to: 224, 224)
        precondition(picker.area == nil, "Minimum size must be evaluated in display points")
        drag(200, 200, to: 600, 400)
        pinch(-0.75, at: .zero)
        drag(300, 200, to: 310, 210)
        precondition(picker.area?.rect == CGRect(x: 100, y: 100, width: 210, height: 110))
        apply.performClick(nil)
        button.performClick(nil)
        picker = editor()
        let clear = descendants(view).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "Clear recording area" }!
        clear.performClick(nil)
        precondition(!picker.isVisible && panel.isVisible && button.layer?.backgroundColor == neutral)
        button.performClick(nil)
        picker = editor()
        precondition(picker.area == nil)
        picker.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                        timestamp: 0, windowNumber: picker.windowNumber, context: nil,
                                        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                        isARepeat: false, keyCode: 53)!)
        precondition(panel.isVisible && audio.state == .on)
        pointer.exit(content, event: event)
        let full = await cleared.value
        precondition(full?.displayID == 42 && full?.area == nil && full?.audio.systemAudio == true)

        let interrupted = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        pointer.enter(content, event: event)
        button.performClick(nil)
        attached = []
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        let interruptedResult = await interrupted.value
        precondition(interruptedResult == nil, "Removing a display must cancel its open editor")

        attached = [display]
        let disconnected = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        pointer.enter(content, event: event)
        button.performClick(nil)
        picker = editor()
        drag(100, 120, to: 680, 440)
        apply.performClick(nil)
        attached = []
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        let result = await disconnected.value
        precondition(result == nil, "Removing a display must cancel its area recording")
    }

    @MainActor
    private static func checkDisplayCycling(event: NSEvent) async throws {
        let frame = NSScreen.screens[0].visibleFrame
        let width = frame.width / 3
        let screens = (0..<3).map { index in
            let bounds = NSRect(x: frame.minX + CGFloat(index) * width, y: frame.minY + CGFloat(index) * 18,
                                width: width, height: frame.height - 36)
            return RecordingCountdown.Display(id: CGDirectDisplayID(index + 1), frame: bounds,
                                               visibleFrame: bounds.insetBy(dx: 10, dy: 16))
        }
        var attached = [screens[0]]
        let pointer = TestPointer()
        var warpedDisplay: CGDirectDisplayID?
        let countdown = RecordingCountdown(reduceMotion: { true }, displays: { attached },
                                           pointerLocation: { pointer.location }, movePointer: { id, point in
            let frame = screens.first { $0.id == id }!.frame
            warpedDisplay = id
            pointer.location = NSPoint(x: frame.minX + point.x, y: frame.maxY - point.y)
        })
        let result = Task { await countdown.run() }
        try await Task.sleep(for: .milliseconds(100))
        let panel = NSApp.windows.first { $0.isVisible && $0 is NSPanel }!
        let content = panel.contentView!
        let button = descendants(content).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "Move to next display" }!
        pointer.enter(content, event: event)
        precondition(button.isHidden, "A single display must have no cycle button")
        attached = screens
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        precondition(!button.isHidden && button.image != nil)
        saveSnapshot(content, to: "dist/countdown-display-options.png")
        let audio = descendants(content).compactMap { $0 as? NSSwitch }
            .first { $0.accessibilityLabel() == "Mac audio" }!
        audio.state = .on
        audio.sendAction(audio.action, to: audio.target)

        for screen in [screens[1], screens[2], screens[0], screens[1]] {
            button.performClick(nil)
            precondition(warpedDisplay == screen.id && abs(panel.frame.midX - screen.visibleFrame.midX) < 1)
            let buttonFrame = panel.convertToScreen(button.convert(button.bounds, to: nil))
            precondition(buttonFrame.contains(pointer.location), "The pointer must land on the cycle button")
            content.mouseExited(with: event)
            precondition(panel.frame.width == 240, "An exit from the old location must leave the HUD paused")
        }

        attached = [screens[0], screens[2]]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        precondition(abs(panel.frame.midX - screens[0].visibleFrame.midX) < 1 && warpedDisplay == screens[1].id,
                     "Disconnecting the selected display must return the HUD without moving the pointer")
        pointer.enter(content, event: event)
        button.performClick(nil)
        precondition(warpedDisplay == screens[2].id)
        pointer.exit(content, event: event)
        let selected = await result.value
        precondition(selected?.displayID == screens[2].id && selected?.audio.systemAudio == true,
                     "The countdown must return the chosen display and preserve audio options")
    }

    @MainActor
    private final class TestPointer {
        var location = NSPoint(x: -100_000, y: -100_000)

        func enter(_ view: NSView, event: NSEvent) {
            let frame = view.window!.frame
            location = NSPoint(x: frame.midX, y: frame.midY)
            view.mouseEntered(with: event)
        }

        func exit(_ view: NSView, event: NSEvent) {
            let frame = view.window!.frame
            location = NSPoint(x: frame.minX - 40, y: frame.midY)
            view.mouseExited(with: event)
        }
    }

    @MainActor
    private static func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    @MainActor
    private static func saveSnapshot(_ view: NSView, to path: String) {
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }

    @MainActor
    private static func saveWindowSnapshot(_ panel: NSWindow, to path: String) async throws {
        guard CommandLine.arguments.contains("--capture-window") else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let window = content.windows.first { $0.windowID == CGWindowID(panel.windowNumber) }!
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        configuration.shouldBeOpaque = false
        configuration.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let bitmap = NSBitmapImageRep(cgImage: image)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        precondition(bitmap.colorAt(x: 0, y: 0)!.alphaComponent == 0,
                     "The composited window's corners must be transparent")
    }
}
