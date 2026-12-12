import AppKit
import RecorderCore

/// Records a short clip through the production Recorder without opening Finder.
/// Microphone modes require an existing macOS permission grant.
@main
struct AudioRecordingCheck {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let preferences: RecordingPreferences
        if let directory = ProcessInfo.processInfo.environment["TEST_OUTPUT_DIRECTORY"] {
            let suite = "com.nagy135.mac-screen-recorder.test.\(UUID().uuidString)"
            preferences = RecordingPreferences(defaults: UserDefaults(suiteName: suite)!,
                                                defaultOutputDirectory: URL(fileURLWithPath: directory))
        } else {
            preferences = RecordingPreferences()
        }
        let recorder = Recorder(preferences: preferences)
        let audio = RecordingAudioSettings(
            systemAudio: CommandLine.arguments.contains("--system-audio"),
            microphone: CommandLine.arguments.contains("--microphone")
        )
        let audioOnly = CommandLine.arguments.contains("--disable-video")
        guard !audioOnly || audio.hasAudio else {
            FileHandle.standardError.write(Data("Select --system-audio or --microphone for MP3.\n".utf8))
            exit(2)
        }
        recorder.beforeCapture = {
            RecordingSelection(displayID: CGMainDisplayID(), audio: audio, disableVideo: audioOnly)
        }
        recorder.onPhaseChange = { phase in
            if case .recording = phase {
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    recorder.stop()
                }
            }
        }
        recorder.onFinish = { url in
            guard let url else { fatalError("Recording was cancelled") }
            print(url.path)
            app.terminate(nil)
        }
        recorder.onFailure = { error in
            FileHandle.standardError.write(Data("Audio recording check failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        Task { await recorder.start() }
        withExtendedLifetime(recorder) { app.run() }
    }
}
