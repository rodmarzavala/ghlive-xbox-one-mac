import Combine
import Foundation
import KeyMapping
import KeyboardOutput
import Testing
import USBTransport

@testable import GHLiveCore

/// Raw HID report: byte 0 frets, byte 1 buttons, byte 4 strum, byte 6 whammy, byte 19 tilt.
private func hidReport(overriding changes: [Int: UInt8]) -> Data {
    var bytes = [UInt8](repeating: 0, count: 27)
    bytes[4] = 0x80
    bytes[6] = 0x80
    bytes[19] = 0x70
    for (offset, value) in changes { bytes[offset] = value }
    return Data(bytes)
}

@MainActor
@Suite("HID driver (PS4 / PS3-Wii U)", .serialized)
struct HidDriverTests {
    private func makeDriver(
        profile: DongleProfile, transport: FakeTransport, monitor: FakeMonitor
    ) -> GuitarDriver {
        transport.profile = profile
        var timing = GuitarDriver.Timing()
        timing.retryDelay = .milliseconds(20)
        timing.tick = .milliseconds(10)
        let clock = FakeClock()
        return GuitarDriver(
            monitor: monitor,
            connector: FakeConnector([.success(transport)]),
            sink: KeyboardSink(keymap: .default, emitter: RecordingEmitter()),
            thresholds: Keymap.default.thresholds,
            timing: timing,
            now: { clock.now() },
            eventLog: RecordingEventLog()
        )
    }

    @Test("PS4: poke is sent immediately and reports flow to controls")
    func ps4PokeAndReports() async {
        let transport = FakeTransport()
        let monitor = FakeMonitor()
        let driver = makeDriver(profile: .ps4, transport: transport, monitor: monitor)
        driver.start()
        monitor.send(.arrived)
        #expect(await eventually { transport.written.count >= 1 })
        #expect(transport.written.first == DongleProfile.ps4.pokeData)
        transport.feed(hidReport(overriding: [0: 0x02, 4: 0xFF, 19: 171]))
        #expect(await eventually { driver.snapshot != nil })
        let snapshot = driver.snapshot!
        #expect(snapshot.state.pressedButtons == [.black1, .strumDown])
        #expect(snapshot.controls.contains(.black1) && snapshot.controls.contains(.strumDown))
        #expect(snapshot.state.tilt == 171)
        await driver.stop()
    }

    @Test("PS4: poke is re-sent after the 8-second interval")
    func ps4PokeResent() async {
        let transport = FakeTransport()
        let monitor = FakeMonitor()
        var timing = GuitarDriver.Timing()
        timing.retryDelay = .milliseconds(20)
        timing.tick = .milliseconds(10)
        let clock = FakeClock()
        let driver = GuitarDriver(
            monitor: monitor,
            connector: FakeConnector([.success(transport)]),
            sink: KeyboardSink(keymap: .default, emitter: RecordingEmitter()),
            thresholds: Keymap.default.thresholds,
            timing: timing,
            now: { clock.now() },
            eventLog: RecordingEventLog()
        )
        transport.profile = .ps4
        driver.start()
        monitor.send(.arrived)
        #expect(await eventually { transport.written.count >= 1 })
        clock.advance(by: 9)
        #expect(await eventually { transport.written.count >= 2 })
        #expect(transport.written.allSatisfy { $0 == DongleProfile.ps4.pokeData })
        await driver.stop()
    }

    @Test("PS3/Wii U: poke data and interval use the PS3 profile")
    func ps3Poke() async {
        let transport = FakeTransport()
        let monitor = FakeMonitor()
        var timing = GuitarDriver.Timing()
        timing.retryDelay = .milliseconds(20)
        timing.tick = .milliseconds(10)
        let clock = FakeClock()
        let driver = GuitarDriver(
            monitor: monitor,
            connector: FakeConnector([.success(transport)]),
            sink: KeyboardSink(keymap: .default, emitter: RecordingEmitter()),
            thresholds: Keymap.default.thresholds,
            timing: timing,
            now: { clock.now() },
            eventLog: RecordingEventLog()
        )
        transport.profile = .ps3WiiU
        driver.start()
        monitor.send(.arrived)
        #expect(await eventually { transport.written.count >= 1 })
        #expect(transport.written.first == DongleProfile.ps3WiiU.pokeData)
        transport.feed(hidReport(overriding: [1: 0x01, 6: 0xFF]))
        #expect(await eventually { driver.snapshot != nil })
        let snapshot = driver.snapshot!
        #expect(snapshot.state.pressedButtons.contains(.heroPower))
        #expect(snapshot.controls.contains(.whammy))
        await driver.stop()
    }
}
