import AVFoundation
import AudioRecording
import CoreGraphics
import RecorderCore
import ScreenCaptureKit

@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    enum Phase {
        case starting, recording, stopping, finished, failed
    }

    var onPhaseChange: ((Phase) -> Void)?
    var onFinish: ((URL?) -> Void)?
    var onFailure: ((Error) -> Void)?
    var beforeCapture: (() async -> RecordingSelection?)?
    private(set) var phase: Phase = .starting {
        didSet { onPhaseChange?(phase) }
    }
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var audioOutput: MP3StreamOutput?
    private(set) var format: RecordingFile.Format = .mp4
    private var frameProbe: FirstFrameProbe?
    private var destination: URL?
    private var captureStarted = false
    private var stopRequested = false
    private var stopInFlight = false
    private var terminal = false
    private let preferences: RecordingPreferences

    init(preferences: RecordingPreferences = RecordingPreferences()) {
        self.preferences = preferences
        super.init()
    }

    var isFinished: Bool { terminal }

    func start() async {
        do {
            StartupTiming.mark("permission_check_begin")
            guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                throw RecordingError.permission
            }
            StartupTiming.mark("permission_granted")
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true
            )
            StartupTiming.mark("content_discovered")
            // A click/hotkey while content is loading must cancel rather than start a hidden capture.
            guard !stopRequested else {
                finishWithoutRecording()
                return
            }
            guard let initialDisplay = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                ?? content.displays.first else {
                throw RecordingError.noDisplay
            }

            let selection: RecordingSelection
            if let beforeCapture {
                guard let selected = await beforeCapture(), !stopRequested else {
                    finishWithoutRecording()
                    return
                }
                selection = selected
            } else {
                selection = RecordingSelection(displayID: initialDisplay.displayID, audio: RecordingAudioSettings())
            }

            var selectedDisplay = content.displays.first { $0.displayID == selection.displayID }
            if selectedDisplay == nil || selection.area != nil {
                // A monitor can be connected while the countdown is open.
                let updatedContent = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true
                )
                guard !stopRequested else {
                    finishWithoutRecording()
                    return
                }
                selectedDisplay = updatedContent.displays.first { $0.displayID == selection.displayID }
            }
            guard let display = selectedDisplay, CGDisplayIsActive(display.displayID) != 0 else {
                throw RecordingError.noDisplay
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            format = selection.format
            if format == .mp4 {
                let scale = CGFloat(filter.pointPixelScale)
                let dimensions: CaptureDimensions
                if let area = selection.area {
                    let bounds = CGRect(origin: .zero, size: filter.contentRect.size)
                    guard !area.rect.isEmpty, bounds.contains(area.rect) else { throw RecordingError.invalidArea }
                    config.sourceRect = area.rect
                    dimensions = area.dimensions(scale: scale)
                } else {
                    dimensions = CaptureDimensions(width: Int(filter.contentRect.width * scale),
                                                   height: Int(filter.contentRect.height * scale))
                }
                config.width = dimensions.width
                config.height = dimensions.height
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.queueDepth = 5
                config.showsCursor = true
                config.captureDynamicRange = .SDR
            } else {
                // ScreenCaptureKit requires a display filter even with only audio outputs.
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                config.showsCursor = false
            }

            let audio = selection.audio
            if audio.microphone {
                guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                    throw RecordingError.microphonePermission
                }
                guard AVCaptureDevice.default(for: .audio) != nil else {
                    throw RecordingError.noMicrophone
                }
            }
            config.capturesAudio = audio.systemAudio
            config.captureMicrophone = audio.microphone
            config.sampleRate = 48_000
            config.channelCount = 2

            let url = try RecordingFile.destination(in: preferences.outputDirectory, format: format)
            let captureStream = SCStream(filter: filter, configuration: config, delegate: self)
            if format == .mp3 {
                audioOutput = try MP3StreamOutput(stream: captureStream, url: url,
                                                  systemAudio: audio.systemAudio, microphone: audio.microphone) {
                    [weak self] error in Task { @MainActor in self?.fail(error) }
                }
            } else {
                let recordingConfig = SCRecordingOutputConfiguration()
                recordingConfig.outputURL = url
                recordingConfig.outputFileType = .mp4
                recordingConfig.videoCodecType = .h264
                guard recordingConfig.availableOutputFileTypes.contains(.mp4),
                      recordingConfig.availableVideoCodecTypes.contains(.h264) else {
                    throw RecordingError.unsupportedFormat
                }

                let recordingOutput = SCRecordingOutput(configuration: recordingConfig, delegate: self)
                if StartupTiming.enabled {
                    let probe = FirstFrameProbe()
                    try captureStream.addStreamOutput(
                        probe, type: .screen,
                        sampleHandlerQueue: DispatchQueue(label: "com.nagy135.mac-screen-recorder.startup-timing")
                    )
                    frameProbe = probe
                }
                // Attach before capture starts so the first frame reaches the file.
                try captureStream.addRecordingOutput(recordingOutput)
                output = recordingOutput
            }
            destination = url
            stream = captureStream
            StartupTiming.mark("start_capture_requested")
            try await captureStream.startCapture()
            StartupTiming.mark("start_capture_returned")
            guard !terminal else { return }
            captureStarted = true
            if audioOutput != nil, !stopRequested { phase = .recording }
            // Covers a stop arriving while startCapture was suspended.
            if stopRequested { await stopCapture() }
        } catch {
            fail(error)
        }
    }

    func stop() {
        guard !terminal, !stopRequested else { return }
        stopRequested = true
        phase = .stopping
        if captureStarted {
            Task { await stopCapture() }
        }
    }

    private func stopCapture() async {
        guard !terminal, !stopInFlight, let stream else { return }
        stopInFlight = true
        do {
            try await stream.stopCapture()
            if let audioOutput {
                try await audioOutput.finish()
                finishRecording()
            }
            // Video finishes separately when SCRecordingOutput signals that the MP4 is ready.
        } catch {
            fail(error)
        }
    }

    private func finishRecording() {
        guard !terminal else { return }
        terminal = true
        phase = .finished
        stream = nil
        output = nil
        audioOutput = nil
        onFinish?(destination)
    }

    private func finishWithoutRecording() {
        terminal = true
        phase = .finished
        onFinish?(nil)
    }

    private func fail(_ error: Error) {
        guard !terminal else { return }
        terminal = true
        phase = .failed
        // Tear down capture before displaying an error. Keep any partial file for recovery.
        let currentStream = stream
        Task {
            if let currentStream { try? await currentStream.stopCapture() }
            stream = nil
            output = nil
            audioOutput = nil
            onFailure?(error)
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let callbackTime = DispatchTime.now().uptimeNanoseconds
        let identifier = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            guard let self, let output, ObjectIdentifier(output) == identifier, !terminal else { return }
            StartupTiming.mark("recording_output_started", at: callbackTime)
            if !stopRequested { phase = .recording }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        let identifier = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            guard let self, let output, ObjectIdentifier(output) == identifier, !terminal else { return }
            finishRecording()
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor [weak self] in self?.fail(error) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in self?.fail(error) }
    }
}

enum RecordingError: LocalizedError {
    case permission, microphonePermission, noMicrophone, noDisplay, invalidArea, unsupportedFormat

    var errorDescription: String? {
        switch self {
        case .permission:
            "Allow Mac Screen Recorder in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen the app."
        case .microphonePermission:
            "Allow Mac Screen Recorder in System Settings → Privacy & Security → Microphone, then reopen the app and enable the microphone."
        case .noMicrophone:
            "No microphone is available. Connect a microphone or turn off Microphone in the countdown's audio controls."
        case .noDisplay:
            "No display is available to record. Connect a display and reopen the app."
        case .invalidArea:
            "The selected area no longer fits the display. Reopen the app and select the area again."
        case .unsupportedFormat:
            "This Mac does not report support for recording H.264 MP4 files."
        }
    }
}
