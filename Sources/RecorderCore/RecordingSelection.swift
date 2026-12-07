import CoreGraphics

public struct RecordingSelection: Sendable {
    public let displayID: CGDirectDisplayID
    public let audio: RecordingAudioSettings

    public init(displayID: CGDirectDisplayID, audio: RecordingAudioSettings) {
        self.displayID = displayID
        self.audio = audio
    }
}
