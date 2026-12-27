import Foundation
import Testing

@testable import GuitarInput

/// 27-byte idle HID report: frets/buttons/strum idle, whammy released, tilt at byte 19.
private let hidIdle = Data(
    [
        0x00, 0x00, 0x00, 0x00, 0x80, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x70, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]
)

private func hidPayload(overriding changes: [Int: UInt8]) -> Data {
    var bytes = [UInt8](hidIdle)
    for (offset, value) in changes { bytes[offset] = value }
    return Data(bytes)
}

@Suite("HID report parsing (PS4 / PS3-Wii U)")
struct HidReportTests {
    @Test("an idle report has nothing pressed")
    func idle() throws {
        let state = try parseHidGuitarReport(hidIdle)
        #expect(state.pressedButtons.isEmpty)
        #expect(state.dpad.isEmpty)
        #expect(state.whammy == 0)
        #expect(state.tilt == 0x70)
    }

    @Test(
        "each fret bit sets exactly one fret",
        arguments: [
            (UInt8(0x02), GuitarButton.black1), (0x04, .black2), (0x08, .black3),
            (0x01, .white1), (0x10, .white2), (0x20, .white3),
        ]
    )
    func fretBits(bit: UInt8, expected: GuitarButton) throws {
        #expect(try parseHidGuitarReport(hidPayload(overriding: [0: bit])).pressedButtons == [expected])
    }

    @Test(
        "each button bit sets exactly one button",
        arguments: [(UInt8(0x01), GuitarButton.heroPower), (0x02, .pause)]
    )
    func buttonBits(bit: UInt8, expected: GuitarButton) throws {
        #expect(try parseHidGuitarReport(hidPayload(overriding: [1: bit])).pressedButtons == [expected])
    }

    @Test("strum up, down and idle values")
    func strum() throws {
        #expect(try parseHidGuitarReport(hidPayload(overriding: [4: 0x00])).pressedButtons == [.strumUp])
        #expect(try parseHidGuitarReport(hidPayload(overriding: [4: 0xFF])).pressedButtons == [.strumDown])
        #expect(try parseHidGuitarReport(hidPayload(overriding: [4: 0x80])).pressedButtons.isEmpty)
    }

    @Test("whammy normalises from released to fully pressed")
    func whammy() throws {
        #expect(try parseHidGuitarReport(hidPayload(overriding: [6: 0x80])).whammy == 0)
        #expect(try parseHidGuitarReport(hidPayload(overriding: [6: 0xFF])).whammy == 1)
        #expect(abs(try parseHidGuitarReport(hidPayload(overriding: [6: 0xBF])).whammy - 0.5) < 0.01)
    }

    @Test("tilt is the raw byte at offset 19")
    func tilt() throws {
        #expect(try parseHidGuitarReport(hidPayload(overriding: [19: 171])).tilt == 171)
    }

    @Test("a leading report-ID byte is stripped when requested")
    func withReportID() throws {
        let prefixed = Data([0x30]) + hidPayload(overriding: [0: 0x02, 4: 0xFF])
        let state = try parseHidGuitarReport(prefixed, stripReportID: true)
        #expect(state.pressedButtons == [.black1, .strumDown])
    }

    @Test("a 100-byte buffer (GHL_HIDEmulator shape) reads the first 27 bytes")
    func paddedBuffer() throws {
        let buffer = hidPayload(overriding: [0: 0x20, 19: 171]) + Data(count: 73)
        let state = try parseHidGuitarReport(buffer)
        #expect(state.pressedButtons == [.white3])
        #expect(state.tilt == 171)
    }

    @Test("short reports are rejected", arguments: [0, 10, 26])
    func short(length: Int) {
        #expect(throws: HidReportError.invalidLength(length)) {
            try parseHidGuitarReport(Data(count: length))
        }
    }

    @Test("chords: several frets at once")
    func chord() throws {
        let state = try parseHidGuitarReport(hidPayload(overriding: [0: 0x03]))
        #expect(state.pressedButtons == [.white1, .black1])
    }
}
