import CoreGraphics
import Testing
@testable import RecorderCore

@Test func areaFitsOnlyShrinkFromTheBottomRight() {
    let area = RecordingArea(rect: CGRect(x: 340, y: 144, width: 580, height: 320))
    let square = area.fitting(.square)
    #expect(square.rect == CGRect(x: 340, y: 144, width: 320, height: 320))
    #expect(square.fitting(.free).rect == square.rect)
    #expect(square.fitting(.free).ratio == .free)
    #expect(square.fitting(.portrait).rect == CGRect(x: 340, y: 144, width: 180, height: 320))
    #expect(square.fitting(.landscape).rect == CGRect(x: 340, y: 144, width: 320, height: 180))
    let wide = RecordingArea(rect: CGRect(x: 460, y: 164, width: 480, height: 302)).fitting(.landscape)
    #expect(wide.rect == CGRect(x: 460, y: 164, width: 480, height: 270))
    #expect(wide.dimensions(scale: 2) == CaptureDimensions(width: 960, height: 540))
}

@Test func movingAreaPreservesRatioAndStaysOnDisplay() {
    let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let square = RecordingArea(rect: CGRect(x: 920, y: 464, width: -580, height: -320)).fitting(.square)
    let moved = square.moved(by: CGSize(width: 120, height: 20), in: bounds)
    #expect(moved.ratio == .square)
    #expect(moved.rect == CGRect(x: 460, y: 164, width: 320, height: 320))
    let clipped = moved.moved(by: CGSize(width: -900, height: 1000), in: bounds)
    #expect(clipped.rect == CGRect(x: 0, y: 580, width: 320, height: 320))
}

@Test func encodedAreaRespectsRatioEvenWhenCapped() {
    let area = RecordingArea(rect: CGRect(x: 0, y: 0, width: 2027, height: 1235))
    let portrait = area.fitting(.portrait).dimensions(scale: 2)
    #expect(portrait.height <= 2160 && portrait.height > 2100)
    #expect(portrait.width * 16 == portrait.height * 9)
    #expect(portrait.width.isMultiple(of: 2))
    let wide = area.fitting(.landscape).dimensions(scale: 2)
    #expect(wide.width == 3840 && wide.height == 2160)
    #expect(area.dimensions(scale: 1) == CaptureDimensions(width: 2026, height: 1234))
}

@Test func recordingAreaIsOptionalAndVideoOnly() {
    let audio = RecordingAudioSettings(systemAudio: true)
    let area = RecordingArea(rect: CGRect(x: 14, y: 33, width: 412, height: 216))
    #expect(RecordingSelection(displayID: 1, audio: audio).area == nil)
    #expect(RecordingSelection(displayID: 1, audio: audio, area: area).area == area)
    #expect(RecordingSelection(displayID: 1, audio: audio, disableVideo: true, area: area).area == nil)
}
