import Foundation
import IOKit.hid

/// Sends feature reports to the mouse over USB, one at a time, off the main thread.
public final class HIDChannel: ReportChannel, @unchecked Sendable {
    private let device: IOHIDDevice
    private let queue = DispatchQueue(label: "adderbar.usb")
    /// The receiver relays to the mouse by radio and needs longer before it has an answer.
    private let settle: useconds_t

    public init(device: IOHIDDevice, wireless: Bool) throws {
        self.device = device
        settle = wireless ? 60_000 : 5_000
        switch IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) {
        case kIOReturnSuccess: break
        case kIOReturnNotPermitted: throw LinkError.inputPermission
        default: throw LinkError.disconnected
        }
    }

    public func close() { queue.async { IOHIDDeviceClose(self.device, 0) } }

    public func exchange(_ request: Report) async throws -> Report {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try self.transact(request) }) }
        }
    }

    private func transact(_ request: Report) throws -> Report {
        attempts: for attempt in 0..<4 {
            if attempt > 0 { usleep(100_000) }
            let bytes = request.bytes
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, bytes, bytes.count) == kIOReturnSuccess else {
                throw LinkError.disconnected
            }
            for _ in 0..<12 {
                usleep(settle)
                var buffer = [UInt8](repeating: 0, count: Report.length)
                var length = buffer.count
                guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0, &buffer, &length) == kIOReturnSuccess else {
                    throw LinkError.disconnected
                }
                guard let reply = Report(bytes: buffer), reply.answers(request) else { continue }
                switch Report.Status(rawValue: reply.status) {
                case .ok: return reply
                case .failed: throw LinkError.refused
                case .unsupported: throw LinkError.unsupported
                case .timeout: continue attempts
                case .new, .busy, nil: continue
                }
            }
        }
        throw LinkError.noAnswer
    }
}
