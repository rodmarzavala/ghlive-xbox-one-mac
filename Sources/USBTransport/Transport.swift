import Foundation
import IOKit

/// A byte pipe to the dongle: one GIP message bundle per USB transfer in, raw bytes out.
/// For HID profiles `write(_:)` sends the enable ("poke") output report (data without the report ID)
/// and `incomingPackets()` yields raw HID reports (report-ID byte already stripped, if present).
public protocol PacketTransport: Sendable {
    /// Which dongle variant this connection serves; the driver branches on it.
    var profile: DongleProfile { get }
    /// Finishes normally after `close()`; throws `DongleError.disconnected` when the dongle goes away.
    func incomingPackets() -> AsyncThrowingStream<Data, Error>
    func write(_ data: Data) async throws
    /// Aborts pending I/O and releases the device. Safe to call more than once.
    func close()
}

extension PacketTransport {
    /// Default for transports that do not declare a profile (e.g. test fakes): the Xbox One dongle.
    public var profile: DongleProfile { .xboxOne }
}

/// Opens a transport to the dongle, ready for the GIP handshake.
public protocol DongleConnecting: Sendable {
    func connect() async throws -> any PacketTransport
}

public enum DongleEvent: Equatable, Sendable {
    case arrived
    case removed
}

/// Reports the dongle being plugged in or pulled out. A dongle that is already plugged in when the
/// stream is created is reported as `arrived`.
public protocol DongleEventSource: Sendable {
    func events() -> AsyncStream<DongleEvent>
}

public enum DongleError: Error, Hashable, LocalizedError, Sendable {
    case notFound
    case exclusiveAccess
    case noGipInterface
    case disconnected
    case ioFailure(operation: String, code: Int32)

    public var errorDescription: String? {
        switch self {
        case .notFound:
            "The dongle was not found. Is it plugged in?"
        case .exclusiveAccess:
            "Another program has the dongle open. Quit Steam (or any other app that reads Xbox controllers) and try again."
        case .noGipInterface:
            "The dongle does not expose the expected GIP interface."
        case .disconnected:
            "The dongle was disconnected."
        case .ioFailure(let operation, let code):
            "USB \(operation) failed (IOReturn 0x\(String(UInt32(bitPattern: code), radix: 16)))."
        }
    }
}
