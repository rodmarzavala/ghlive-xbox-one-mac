import Foundation
import IOKit
import IOKit.hid

// PS4 / PS3-Wii U dongles are HID devices: input comes as interrupt reports via IOHIDManager and the
// enable ("poke") goes out as an HID output report (`IOHIDDeviceSetReport`), exactly like GHLPokeMachine.
// Raw USB control transfers are not exposed by IOUSBHostDevice, so this path uses the HID layer instead.
// The report buffer is 100 bytes, like GHL_HIDEmulator's read buffer.
private let hidReportBufferLength = 100
private let hidDevicePollAttempts = 30
private let hidDevicePollInterval: Duration = .milliseconds(100)
private let setReportTimeoutMilliseconds: CFTimeInterval = 1000

/// An open HID dongle. Obtain one with `HidDongleConnection.open(profile:)`.
/// `incomingPackets()` yields raw HID reports with any leading report-ID byte stripped; `write(_:)`
/// sends the profile's enable output report (data without the report ID).
public final class HidDongleConnection: PacketTransport, @unchecked Sendable {
    private let manager: IOHIDManager
    private let device: IOHIDDevice
    public let profile: DongleProfile
    private let lock = NSLock()
    private var isClosed = false
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?
    private let reportState: ReportState

    private init(
        manager: IOHIDManager, device: IOHIDDevice, profile: DongleProfile, reportState: ReportState
    ) {
        self.manager = manager
        self.device = device
        self.profile = profile
        self.reportState = reportState
    }

    public static func open(profile: DongleProfile) async throws -> HidDongleConnection {
        guard profile.isHID, profile.pokeReportID != nil else { throw DongleError.notFound }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let queue = DispatchQueue(label: "ghlive.hid")
        let matching = NSMutableDictionary()
        matching[kIOHIDVendorIDKey as String] = NSNumber(value: profile.vendorID)
        matching[kIOHIDProductIDKey as String] = NSNumber(value: profile.productID)
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        IOHIDManagerSetDispatchQueue(manager, queue)
        guard IOHIDManagerOpen(manager, 0) == kIOReturnSuccess else {
            throw DongleError.ioFailure(operation: "open HID manager", code: 0)
        }
        IOHIDManagerActivate(manager)
        let device = try await waitForDevice(manager, queue)
        let reportState = ReportState(bufferLength: hidReportBufferLength)
        IOHIDDeviceRegisterInputReportCallback(
            device, reportState.buffer, hidReportBufferLength, hidInputReportCallback,
            Unmanaged.passRetained(reportState).toOpaque())
        // The callback context retains reportState; released in close().
        return HidDongleConnection(manager: manager, device: device, profile: profile, reportState: reportState)
    }

    // MARK: PacketTransport

    public func incomingPackets() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(64)) { continuation in
            self.continuation = continuation
            reportState.continuation = continuation
            continuation.onTermination = { [weak self] _ in self?.close() }
            if closing { continuation.finish() }
        }
    }

    public func write(_ data: Data) async throws {
        guard let reportID = profile.pokeReportID else { throw DongleError.noGipInterface }
        guard !data.isEmpty else { throw DongleError.noGipInterface }
        let holder = SetReportHolder()
        let status = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return IOReturn(kIOReturnBadArgument) }
            return IOHIDDeviceSetReportWithCallback(
                device, kIOHIDReportTypeOutput, Int(reportID), base,
                Int(data.count), setReportTimeoutMilliseconds, setReportCallback,
                Unmanaged.passRetained(holder).toOpaque())
        }
        guard status == kIOReturnSuccess else { throw DongleError.from(status, operation: "write") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            holder.continuation = continuation
        }
    }

    public func close() {
        let alreadyClosed = lock.withLock {
            let was = isClosed
            isClosed = true
            return was
        }
        guard !alreadyClosed else { return }
        IOHIDDeviceClose(device, 0)
        IOHIDManagerCancel(manager)
        IOHIDManagerClose(manager, 0)
        reportState.release()
        continuation?.finish()
        continuation = nil
    }

    private var closing: Bool { lock.withLock { isClosed } }

    private static func waitForDevice(_ manager: IOHIDManager, _ queue: DispatchQueue) async throws
        -> IOHIDDevice
    {
        for _ in 0..<hidDevicePollAttempts {
            if let set = IOHIDManagerCopyDevices(manager) {
                let count = CFSetGetCount(set)
                var values = [UnsafeRawPointer?](repeating: nil, count: count)
                CFSetGetValues(set, &values)
                for raw in values {
                    guard let raw else { continue }
                    let device = Unmanaged<IOHIDDevice>.fromOpaque(raw).takeUnretainedValue()
                    IOHIDDeviceSetDispatchQueue(device, queue)
                    if IOHIDDeviceOpen(device, 0) == kIOReturnSuccess {
                        return device
                    }
                }
            }
            try await Task.sleep(for: hidDevicePollInterval)
        }
        throw DongleError.notFound
    }
}

/// Owns the preallocated input-report buffer and the stream continuation. The callback context
/// retains it; `release()` frees the buffer and the retained context.
private final class ReportState: @unchecked Sendable {
    let buffer: UnsafeMutablePointer<UInt8>
    var continuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var released = false

    init(bufferLength: Int) {
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferLength)
    }

    func release() {
        guard !released else { return }
        released = true
        buffer.deallocate()
    }
}

private let hidInputReportCallback: IOHIDReportCallback = { context, result, _, _, reportID, report, length in
    guard let context else { return }
    let state = Unmanaged<ReportState>.fromOpaque(context).takeUnretainedValue()
    guard result == kIOReturnSuccess, let continuation = state.continuation else { return }
    var data = Data(bytes: report, count: Int(length))
    // IOHIDManager delivers the report-ID byte in the buffer when the device uses report IDs;
    // strip it so the parser always sees raw offsets (frets at byte 0). Only a buffer longer
    // than the 27-byte payload whose first byte equals the reported ID is treated as ID-prefixed.
    if reportID != 0, data.count > 27, data.first == UInt8(truncatingIfNeeded: reportID) {
        data.removeFirst()
    }
    continuation.yield(data)
}

private final class SetReportHolder: @unchecked Sendable {
    var continuation: CheckedContinuation<Void, Error>?
}

private let setReportCallback: IOHIDReportCallback = { context, result, _, _, _, _, _ in
    guard let context else { return }
    let holder = Unmanaged<SetReportHolder>.fromOpaque(context).takeUnretainedValue()
    guard let continuation = holder.continuation else { return }
    holder.continuation = nil
    if result == kIOReturnSuccess {
        continuation.resume()
    } else {
        continuation.resume(throwing: DongleError.from(result, operation: "write"))
    }
}
