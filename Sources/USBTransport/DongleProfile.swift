import Foundation
import IOKit

/// A dongle variant GHLive can drive. The Xbox One dongle speaks GIP framing; the PS4 and PS3/Wii U
/// dongles are plain HID devices whose input reports use the same byte layout as the GIP guitar payload,
/// but need a periodic enable ("poke") output report or they report only one button at a time.
public enum DongleProfile: Equatable, Hashable, Sendable {
    case xboxOne
    case ps4
    case ps3WiiU

    public static var all: [DongleProfile] { [.xboxOne, .ps4, .ps3WiiU] }

    public var vendorID: UInt16 {
        switch self {
        case .xboxOne, .ps4: 0x1430
        case .ps3WiiU: 0x12BA
        }
    }

    public var productID: UInt16 {
        switch self {
        case .xboxOne: 0x079B
        case .ps4: 0x07BB
        case .ps3WiiU: 0x074B
        }
    }

    public var displayName: String {
        switch self {
        case .xboxOne: "Xbox One dongle"
        case .ps4: "PS4 dongle"
        case .ps3WiiU: "PS3/Wii U dongle"
        }
    }

    /// HID profiles go through IOHIDManager; the Xbox One profile uses raw USB interrupt pipes.
    public var isHID: Bool { self != .xboxOne }

    /// Report ID of the enable ("poke") output report; nil for GIP dongles.
    public var pokeReportID: UInt8? {
        switch self {
        case .ps4: 0x30
        case .ps3WiiU: 0x02
        case .xboxOne: nil
        }
    }

    /// Enable report data, excluding the report ID (what `IOHIDDeviceSetReport` takes).
    /// Sources: GHLPokeMachine and GHL_HIDEmulator, verified byte for byte.
    public var pokeData: Data? {
        switch self {
        case .ps4: Data([0x02, 0x08, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00])
        case .ps3WiiU: Data([0x02, 0x08, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00])
        case .xboxOne: nil
        }
    }

    /// How long between enable reports; without re-sending them chords stop working.
    public var pokeInterval: TimeInterval? {
        switch self {
        case .ps4: 8
        case .ps3WiiU: 10
        case .xboxOne: nil
        }
    }

    /// The full 9-byte enable report, report ID first (as `HidD_SetOutputReport` takes it).
    public func pokeBytes() -> Data? {
        guard let reportID = pokeReportID, let data = pokeData else { return nil }
        return Data([reportID]) + data
    }

    public func matchingDictionary() -> NSMutableDictionary {
        let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        matching["idVendor"] = vendorID
        matching["idProduct"] = productID
        return matching
    }

    public static func profile(forVendor vendorID: UInt16, productID: UInt16) -> DongleProfile? {
        all.first { $0.vendorID == vendorID && $0.productID == productID }
    }

    /// Profiles whose USB device is currently present (device level; the HID interface may still be
    /// unconfigured). Used by `ghlive status` diagnostics.
    public static func presentProfiles() -> [DongleProfile] {
        all.filter { profile in
            let service = IOServiceGetMatchingService(kIOMainPortDefault, profile.matchingDictionary())
            defer { if service != IO_OBJECT_NULL { IOObjectRelease(service) } }
            return service != IO_OBJECT_NULL
        }
    }
}

/// Backwards-compatible name for the Xbox One dongle identity used by earlier code.
public enum DongleIdentity {
    public static let vendorID: UInt16 = DongleProfile.xboxOne.vendorID
    public static let productID: UInt16 = DongleProfile.xboxOne.productID

    public static func matchingDictionary() -> NSMutableDictionary {
        DongleProfile.xboxOne.matchingDictionary()
    }
}
