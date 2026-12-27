import Foundation

/// The PS4 / PS3-Wii U dongles send fixed-format HID interrupt reports with the same byte layout as the
/// GIP guitar payload (GHL_HIDEmulator): frets at byte 0, buttons at byte 1, strum at byte 4, whammy
/// at byte 6 and tilt at byte 19. No GIP framing, no d-pad and no GHTV button.
public enum HidReportError: Error, Equatable, Sendable {
    case invalidLength(Int)
}

/// Parses one raw HID report. `stripReportID` drops a leading report-ID byte first, for transports
/// (such as IOHIDManager) that deliver reports with the ID included; raw USB interrupt reads need no
/// stripping. Buffers longer than the 27-byte payload (for example the 100-byte read buffer used by
/// GHL_HIDEmulator) are accepted; only the first 27 bytes are read.
public func parseHidGuitarReport(_ data: Data, stripReportID: Bool = false) throws -> GuitarState {
    var bytes = [UInt8](data)
    if stripReportID {
        guard bytes.count >= 2 else { throw HidReportError.invalidLength(bytes.count) }
        bytes.removeFirst()
    }
    guard bytes.count >= GuitarReport.length else { throw HidReportError.invalidLength(bytes.count) }
    var pressed = Set<GuitarButton>()
    for (mask, button) in GuitarReport.fretBits where bytes[GuitarReport.fretOffset] & mask != 0 {
        pressed.insert(button)
    }
    // HID buttons: bit0 Hero Power, bit1 Pause/Start only.
    if bytes[GuitarReport.buttonOffset] & 0x01 != 0 { pressed.insert(.heroPower) }
    if bytes[GuitarReport.buttonOffset] & 0x02 != 0 { pressed.insert(.pause) }
    switch bytes[GuitarReport.strumOffset] {
    case GuitarReport.strumUpValue: pressed.insert(.strumUp)
    case GuitarReport.strumDownValue: pressed.insert(.strumDown)
    default: break
    }
    return GuitarState(
        pressedButtons: pressed,
        dpad: [],
        whammy: normalisedWhammy(bytes[GuitarReport.whammyOffset]),
        tilt: bytes[GuitarReport.tiltOffset]
    )
}
