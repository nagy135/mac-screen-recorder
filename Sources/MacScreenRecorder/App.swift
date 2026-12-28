import AppKit
import CoreGraphics
import RecorderCore

@main
struct MacScreenRecorderApp {
    @MainActor
    static func main() {
        StartupTiming.mark("process_entry")
        if CommandLine.arguments.contains("--check-permission") {
            print(CGPreflightScreenCaptureAccess() ? "Screen recording: allowed" : "Screen recording: permission required")
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = RecordingPreferences()
    private lazy var recorder = Recorder(preferences: preferences)
    private lazy var countdown = RecordingCountdown(preferences: preferences, shortcutAvailable: shortcut != nil)
    private var statusItem: NSStatusItem?
    private var shortcut: GlobalShortcut?
    private var terminationPending = false
    private var smokeTestScheduled = false
    private var destinationPanel: RecordingDestinationPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        StartupTiming.mark("application_ready")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            button.target = self
            button.action = #selector(stopRecording)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Mac Screen Recorder")
        }
        shortcut = GlobalShortcut { [weak self] in self?.stopRecording() }
        updateIndicator(.starting)

        recorder.onPhaseChange = { [weak self] phase in self?.updateIndicator(phase) }
        recorder.beforeCapture = { [weak self] in
            guard let self else { return nil }
            return await countdown.run()
        }
        recorder.onFinish = { [weak self] url in
            Task { @MainActor in await self?.finishRecording(url) }
        }
        recorder.onFailure = { [weak self] error in self?.showError(error) }
        Task { await recorder.start() }
    }

    @objc private func stopRecording() {
        if let destinationPanel {
            destinationPanel.makeKeyAndOrderFront(nil)
            return
        }
        guard !recorder.isFinished else { return }
        countdown.cancel()
        recorder.stop()
    }

    private func finishRecording(_ url: URL?) async {
        shortcut?.unregister()
        if let url {
            NSLog("Saved recording: %@", url.path)
            switch await chooseDestination() {
            case .editor:
                do {
                    try await VideoEditorLauncher.open(url)
                } catch {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    let alert = NSAlert()
                    alert.messageText = "Recording saved; could not open Video Editor"
                    alert.informativeText = "\(error.localizedDescription)\n\nYour recording is safe at \(url.path)."
                    alert.addButton(withTitle: "OK")
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            case .finder:
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .trash:
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                } catch {
                    let alert = NSAlert(error: error)
                    alert.messageText = "Could not move recording to Trash"
                    alert.informativeText = "\(error.localizedDescription)\n\n\(url.path)"
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            case nil:
                break
            }
        }
        quit()
    }

    private func chooseDestination() async -> RecordingDestinationPanel.Destination? {
        guard !terminationPending else { return .finder }
        if smokeTestScheduled {
            return CommandLine.arguments.contains("--smoke-test-trim") ? .editor : .finder
        }
        let panel = RecordingDestinationPanel()
        destinationPanel = panel
        defer { destinationPanel = nil }
        return await panel.choose()
    }

    private func updateIndicator(_ phase: Recorder.Phase) {
        let color: NSColor
        let text: String
        let stopControl = shortcut == nil ? "click the dot" : "click the dot or press \(GlobalShortcut.label)"
        switch phase {
        case .starting:
            color = .systemOrange
            text = "Starting recording — \(stopControl) to cancel"
        case .recording:
            color = .systemRed
            let status = recorder.format == .mp3 ? "Recording audio" : "Recording"
            text = "\(status) — \(stopControl) to stop and choose what to do with the recording"
            if (CommandLine.arguments.contains("--smoke-test") || CommandLine.arguments.contains("--smoke-test-trim")), !smokeTestScheduled {
                smokeTestScheduled = true
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    stopRecording()
                }
            }
        case .stopping:
            color = .systemOrange
            text = recorder.format == .mp3 ? "Saving MP3…" : "Saving MP4…"
        case .finished:
            color = .systemGreen
            text = "Recording saved"
        case .failed:
            color = .systemOrange
            text = "Recording failed"
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 4, y: rect.midY - 4, width: 8, height: 8)).fill()
            return true
        }
        image.isTemplate = false
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = text
        statusItem?.button?.setAccessibilityValue(text)
        if case .recording = phase { StartupTiming.mark("recording_indicator_updated") }
    }

    private func showError(_ error: Error) {
        NSLog("Recording error: %@", error.localizedDescription)
        let alert = NSAlert()
        alert.messageText = "Could not complete the recording"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        if let recordingError = error as? RecordingError, case .permission = recordingError {
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Quit")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else {
            alert.addButton(withTitle: "Quit")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        quit()
    }

    private func quit() {
        countdown.cancel()
        shortcut?.unregister()
        if terminationPending {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            NSApp.delegate = nil
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !recorder.isFinished else { return .terminateNow }
        terminationPending = true
        stopRecording()
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { shortcut?.unregister() }
}
