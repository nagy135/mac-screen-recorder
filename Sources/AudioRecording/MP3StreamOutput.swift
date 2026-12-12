import ScreenCaptureKit

/// Both ScreenCaptureKit callbacks and finalization run on the same queue.
public final class MP3StreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.nagy135.mac-screen-recorder.mp3", qos: .userInitiated)
    private let writer: MP3Writer
    private let onFailure: @Sendable (Error) -> Void
    private var closed = false

    public init(stream: SCStream, url: URL, systemAudio: Bool, microphone: Bool,
                onFailure: @escaping @Sendable (Error) -> Void) throws {
        self.onFailure = onFailure
        writer = try MP3Writer(url: url, mixing: systemAudio && microphone)
        super.init()
        if systemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if microphone {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !closed, type == .audio || type == .microphone, sample.isValid, sample.dataReadiness == .ready else { return }
        do {
            try writer.append(sample, source: type)
        } catch {
            closed = true
            onFailure(error)
        }
    }

    public func finish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard !closed else {
                    continuation.resume(throwing: MP3Writer.Failure.invalidAudio)
                    return
                }
                closed = true
                continuation.resume(with: Result { try writer.finish() })
            }
        }
    }
}
