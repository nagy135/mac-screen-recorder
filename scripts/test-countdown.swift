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
                precondition(abs(panel.frame.midX - center.x) < 1 && abs(panel.frame.midY - center.y) < 1,
                             "Morph must keep the HUD centered")
                precondition(countdownView.isHidden, "Settling must hide outgoing countdown content")
                let cancel = descendants(content).compactMap { $0 as? NSButton }
                    .first { $0.accessibilityLabel() == "Cancel recording" }!
                let capsule = segments.reduce(NSRect.null) { $0.union($1.frame) }
                precondition(abs(capsule.minX - cancel.frame.minX) < 0.5 &&
                             abs(capsule.maxX - cancel.frame.maxX) < 0.5 &&
                             capsule.minY == cancel.frame.minY && capsule.height == cancel.frame.height,
                             "The red segments must join into the actual Cancel button background")
                let switches = descendants(content).compactMap { $0 as? NSSwitch }
                let systemAudio = switches.first { $0.accessibilityLabel() == "Mac audio" }!
                let microphone = switches.first { $0.accessibilityLabel() == "Microphone" }!
                precondition(systemAudio.state == .off && microphone.state == .off)
                systemAudio.state = .on
                systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
                microphone.state = .on
                microphone.sendAction(microphone.action, to: microphone.target)
                systemAudio.state = .off
                systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
                precondition(microphone.state == .on, "Audio choices must be independent")
                systemAudio.state = .on
                systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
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
                precondition(!panel.isVisible, "HUD must be hidden before capture")

                let cancelled = Task { await countdown.run() }
                try await Task.sleep(for: .milliseconds(100))
                pointer.enter(content, event: event)
                precondition(systemAudio.state == .off, "Each recording starts with audio off")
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
                try await checkDisplayCycling(event: event)
                print("Countdown HUD passed: reversible red-segment morph, Cancel capsule alignment, reduced motion, hover/pause, repeated restart, independent audio selection, reset, cancellation, hide delay, granted/denied/cancelled permission prompts, and display cycling with pointer handoff")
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
        let countdown = RecordingCountdown(reduceMotion: { reduced }, pointerLocation: { pointer.location })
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
        pointer.enter(content, event: event)
        precondition(panel.frame.width == 240, "Reduce Motion must open settings immediately")
        countdown.cancel()
        let selected = await result.value
        precondition(selected == nil)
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
        pointer.exit(content, event: event)
        let selected = await result.value
        precondition(selected?.audio == RecordingAudioSettings(microphone: allowed))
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
