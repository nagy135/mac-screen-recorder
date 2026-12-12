import AVFoundation
import ScreenCaptureKit
import SwiftMP3

/// Receives PCM on a single serial queue. Only the short mixing window stays in memory.
final class MP3Writer {
    enum Failure: LocalizedError {
        case noSamples, invalidAudio

        var errorDescription: String? {
            switch self {
            case .noSamples: "No audio was received. Check the selected audio sources and try again."
            case .invalidAudio: "The captured audio could not be converted to MP3."
            }
        }
    }

    private static let rate = 48_000
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate),
                                       channels: 2, interleaved: true)!
    private let mixing: Bool
    private let url: URL
    private var file: FileHandle?
    private var encoder: EncoderSession
    private var converters: [SCStreamOutputType: AVAudioConverter] = [:]
    private var nextFrame: [SCStreamOutputType: Int] = [:]
    private var startFrame = 0
    private var pending: [Float] = []

    init(url: URL, mixing: Bool) throws {
        self.url = url
        self.mixing = mixing
        encoder = try MP3Encoder(options: .init(sampleRate: Self.rate, bitrateKbps: 192)).newSession()
    }

    func append(_ sample: CMSampleBuffer, source: SCStreamOutputType) throws {
        guard sample.numSamples > 0 else { return }
        guard let description = sample.formatDescription, sample.presentationTimeStamp.isNumeric,
              let input = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description),
                                           frameCapacity: AVAudioFrameCount(sample.numSamples)) else {
            throw Failure.invalidAudio
        }
        input.frameLength = input.frameCapacity
        try sample.copyPCMData(fromRange: 0..<sample.numSamples, into: input.mutableAudioBufferList)
        let time = sample.presentationTimeStamp.convertScale(Int32(Self.rate), method: .default)
        try append(input, at: Int(time.value), source: source)
    }

    private func append(_ input: AVAudioPCMBuffer, at timestamp: Int, source: SCStreamOutputType) throws {
        let buffer = try convert(input, source: source)
        let frames = Int(buffer.frameLength)
        guard frames > 0, let data = buffer.floatChannelData else { return }
        // Keep consecutive packets contiguous despite small timestamp rounding errors.
        var position = timestamp
        if let next = nextFrame[source], abs(position - next) < Self.rate / 1000 {
            position = next
        }
        if nextFrame.isEmpty { startFrame = position }
        nextFrame[source] = position + frames
        var offset = position - startFrame
        // A second source can deliver an earlier first sample. Never rewrite encoded audio.
        if offset < 0, file == nil, offset >= -Self.rate {
            pending.insert(contentsOf: repeatElement(0, count: -2 * offset), at: 0)
            startFrame = position
            offset = 0
        }
        guard offset + frames > 0 else { return }
        // A device clock reset must not generate hours of silence from a single packet.
        guard offset <= Self.rate * 10 else { throw Failure.invalidAudio }
        let missingSamples = (offset + frames) * 2 - pending.count
        if missingSamples > 0 {
            pending.append(contentsOf: repeatElement(0, count: missingSamples))
        }
        let gain: Float = mixing ? 0.5 : 1
        for index in max(0, -offset * 2)..<(frames * 2) {
            pending[offset * 2 + index] += data[0][index] * gain
        }
        // Allow independent system and mic callbacks to arrive a quarter second apart.
        let ready = pending.count / 2 - (mixing ? Self.rate / 4 : 0)
        if ready >= 4096 { try encode(ready) }
    }

    private func convert(_ input: AVAudioPCMBuffer, source: SCStreamOutputType) throws -> AVAudioPCMBuffer {
        if input.format == format { return input }
        if converters[source]?.inputFormat != input.format {
            converters[source] = AVAudioConverter(from: input.format, to: format)
            converters[source]?.primeMethod = .none
        }
        let capacity = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate) + 32
        guard let converter = converters[source],
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else {
            throw Failure.invalidAudio
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return input
        }
        if let error { throw error }
        guard status != .error else { throw Failure.invalidAudio }
        return output
    }

    private func encode(_ frames: Int) throws {
        if file == nil {
            // Reserve a frame for the final duration and seek table.
            try Data(count: encoder.generateXingHeader().count).write(to: url, options: .withoutOverwriting)
            file = try FileHandle(forWritingTo: url)
            try file?.seekToEnd()
        }
        let bytes = encoder.encode(samples: Array(pending.prefix(frames * 2)))
        try file?.write(contentsOf: bytes)
        pending.removeFirst(frames * 2)
        startFrame += frames
    }

    func finish() throws {
        if !pending.isEmpty { try encode(pending.count / 2) }
        guard let file else { throw Failure.noSamples }
        try file.write(contentsOf: encoder.flush())
        try file.seek(toOffset: 0)
        try file.write(contentsOf: encoder.generateXingHeader())
        try file.close()
    }
}
