import CoreGraphics

public struct RecordingSelection: Sendable {
    public let displayID: CGDirectDisplayID
    public let audio: RecordingAudioSettings
    public let format: RecordingFile.Format

    public init(displayID: CGDirectDisplayID, audio: RecordingAudioSettings, disableVideo: Bool = false) {
        self.displayID = displayID
        self.audio = audio
        format = disableVideo && audio.hasAudio ? .mp3 : .mp4
    }
}
