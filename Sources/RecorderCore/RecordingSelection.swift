import CoreGraphics

public struct RecordingSelection: Sendable {
    public let displayID: CGDirectDisplayID
    public let audio: RecordingAudioSettings
    public let format: RecordingFile.Format
    public let area: RecordingArea?

    public init(displayID: CGDirectDisplayID, audio: RecordingAudioSettings, disableVideo: Bool = false,
                area: RecordingArea? = nil) {
        self.displayID = displayID
        self.audio = audio
        format = disableVideo && audio.hasAudio ? .mp3 : .mp4
        self.area = format == .mp4 ? area : nil
    }
}
