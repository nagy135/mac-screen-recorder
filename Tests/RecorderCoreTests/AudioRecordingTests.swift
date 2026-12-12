import AVFoundation
import RecorderCore
import ScreenCaptureKit
import Testing
@testable import AudioRecording

@Test(arguments: [
    RecordingAudioSettings(),
    RecordingAudioSettings(systemAudio: true),
    RecordingAudioSettings(microphone: true),
    RecordingAudioSettings(systemAudio: true, microphone: true),
])
func videoIsTheDefaultAndRequiresAudioToDisable(_ audio: RecordingAudioSettings) {
    #expect(RecordingSelection(displayID: 1, audio: audio).format == .mp4)
    let selected = RecordingSelection(displayID: 1, audio: audio, disableVideo: true)
    #expect(selected.format == (audio.systemAudio || audio.microphone ? .mp3 : .mp4))
}

@Test func mp3NeverOverwritesAnExistingRecording() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let date = Date()
    let url = try RecordingFile.destination(in: directory, format: .mp3, at: date)
    #expect(url.pathExtension == "mp3")
    let writer = try MP3Writer(url: url, mixing: false)
    #expect(throws: MP3Writer.Failure.noSamples) { try writer.finish() }
    #expect(!FileManager.default.fileExists(atPath: url.path))
    try Data("existing".utf8).write(to: url)
    let second = try RecordingFile.destination(in: directory, format: .mp3, at: date)
    #expect(second.lastPathComponent.hasSuffix("-2.mp3"))
    #expect(throws: (any Error).self) {
        try writer.append(sample(tone(microphone: false), packet: 0), source: .audio)
        try writer.finish()
    }
    #expect(try String(contentsOf: url, encoding: .utf8) == "existing")
}

// Ten milliseconds in two different native formats. Each source has a distinct pitch.
private func tone(microphone: Bool) -> AVAudioPCMBuffer {
    let rate = microphone ? 44_100 : 48_000
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: microphone ? 1 : 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 100))!
    buffer.frameLength = buffer.frameCapacity
    let frequency = microphone ? 900.0 : 500.0
    for channel in 0..<Int(format.channelCount) {
        for frame in 0..<Int(buffer.frameLength) {
            buffer.floatChannelData![channel][frame] = Float(0.5 * sin(2 * .pi * frequency * Double(frame) / Double(rate)))
        }
    }
    return buffer
}

private func sample(_ buffer: AVAudioPCMBuffer, packet: Int) throws -> CMSampleBuffer {
    let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(buffer.format.sampleRate)),
                                    presentationTimeStamp: CMTime(value: Int64(packet), timescale: 100),
                                    decodeTimeStamp: .invalid)
    let sample = try CMSampleBuffer(dataBuffer: nil, formatDescription: buffer.format.formatDescription,
                                    numSamples: Int(buffer.frameLength), sampleTimings: [timing], sampleSizes: [])
    try sample.setDataBuffer(fromAudioBufferList: buffer.audioBufferList)
    return sample
}

@Test(arguments: [
    RecordingAudioSettings(systemAudio: true),
    RecordingAudioSettings(microphone: true),
    RecordingAudioSettings(systemAudio: true, microphone: true),
])
func mp3ContainsOnlySelectedTones(_ audio: RecordingAudioSettings) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try MP3Writer(url: url, mixing: audio.systemAudio && audio.microphone)
    let system = tone(microphone: false)
    let mic = tone(microphone: true)
    for packet in 0..<50 {
        if audio.microphone { try writer.append(sample(mic, packet: packet), source: .microphone) }
        if audio.systemAudio { try writer.append(sample(system, packet: packet), source: .audio) }
    }
    try writer.finish()

    let decoded = try AVAudioFile(forReading: url)
    #expect(decoded.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3)
    #expect(decoded.processingFormat.sampleRate == 48_000)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: decoded.processingFormat, frameCapacity: 30_000))
    try decoded.read(into: buffer)
    try #require(abs(Int(buffer.frameLength) - 24_000) < 1_500)
    try #require(buffer.format.channelCount == 2)
    for channel in 0..<2 {
        func amplitude(_ frequency: Double) -> Double {
            var real = 0.0, imaginary = 0.0
            for index in 4800..<19_200 {
                let phase = 2 * Double.pi * frequency * Double(index) / 48_000
                let sample = Double(buffer.floatChannelData![channel][index])
                real += sample * cos(phase)
                imaginary += sample * sin(phase)
            }
            return 2 * hypot(real, imaginary) / 14_400
        }
        let level = audio.microphone && audio.systemAudio ? 0.25 : 0.5
        #expect(abs(amplitude(500) - (audio.systemAudio ? level : 0)) < 0.08)
        #expect(abs(amplitude(900) - (audio.microphone ? level : 0)) < 0.08)
    }
}

@Test func mixedRecordingPreservesSilenceBetweenSourcesDeliveredOutOfOrder() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try MP3Writer(url: url, mixing: true)
    let system = tone(microphone: false)
    let mic = tone(microphone: true)
    for packet in 0..<10 {
        try writer.append(sample(mic, packet: packet + 20), source: .microphone)
        try writer.append(sample(system, packet: packet), source: .audio)
    }
    try writer.finish()
    let file = try AVAudioFile(forReading: url)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 18_000))
    try file.read(into: buffer)
    try #require(buffer.frameLength >= 14_000)
    func peak(_ range: Range<Int>) -> Float {
        range.map { abs(buffer.floatChannelData![0][$0]) }.max()!
    }
    #expect(peak(2000..<4000) > 0.1)
    #expect(peak(6500..<9000) < 0.01)
    #expect(peak(11_600..<13_600) > 0.1)
}
