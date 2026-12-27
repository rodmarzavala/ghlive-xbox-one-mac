import Foundation
import Testing

@testable import USBTransport

@Suite("Dongle profiles")
struct DongleProfileTests {
    @Test("device IDs match the verified dongle table")
    func ids() {
        #expect(DongleProfile.xboxOne.vendorID == 0x1430 && DongleProfile.xboxOne.productID == 0x079B)
        #expect(DongleProfile.ps4.vendorID == 0x1430 && DongleProfile.ps4.productID == 0x07BB)
        #expect(DongleProfile.ps3WiiU.vendorID == 0x12BA && DongleProfile.ps3WiiU.productID == 0x074B)
        #expect(DongleProfile.profile(forVendor: 0x1430, productID: 0x07BB) == .ps4)
        #expect(DongleProfile.profile(forVendor: 0x12BA, productID: 0x074B) == .ps3WiiU)
        #expect(DongleProfile.profile(forVendor: 0x1430, productID: 0x079B) == .xboxOne)
        #expect(DongleProfile.profile(forVendor: 0x9999, productID: 0x9999) == nil)
    }

    @Test("only the HID profiles need enable reports")
    func hidKinds() {
        #expect(!DongleProfile.xboxOne.isHID)
        #expect(DongleProfile.ps4.isHID && DongleProfile.ps3WiiU.isHID)
        #expect(DongleProfile.xboxOne.pokeBytes() == nil)
        #expect(DongleProfile.xboxOne.pokeInterval == nil)
    }

    @Test("PS4 poke bytes are exact (GHLPokeMachine / GHL_HIDEmulator)")
    func ps4Poke() {
        #expect(DongleProfile.ps4.pokeReportID == 0x30)
        #expect(DongleProfile.ps4.pokeData == Data([0x02, 0x08, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00]))
        #expect(
            DongleProfile.ps4.pokeBytes() == Data([0x30, 0x02, 0x08, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00]))
        #expect(DongleProfile.ps4.pokeInterval == 8)
    }

    @Test("PS3/Wii U poke bytes are exact")
    func ps3Poke() {
        #expect(DongleProfile.ps3WiiU.pokeReportID == 0x02)
        #expect(DongleProfile.ps3WiiU.pokeData == Data([0x02, 0x08, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00]))
        #expect(
            DongleProfile.ps3WiiU.pokeBytes() == Data([0x02, 0x02, 0x08, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00]))
        #expect(DongleProfile.ps3WiiU.pokeInterval == 10)
    }

    @Test("each profile's matching dictionary targets its own VID/PID")
    func matchingDictionaries() {
        for profile in DongleProfile.all {
            let matching = profile.matchingDictionary()
            #expect(matching["idVendor"] as? Int == Int(profile.vendorID))
            #expect(matching["idProduct"] as? Int == Int(profile.productID))
        }
    }
}
