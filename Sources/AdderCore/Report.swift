import Foundation

/// One 90-byte Razer feature report.
///
/// Layout: status, transaction id, remaining packets (2), protocol type, data size,
/// command class, command id, 80 argument bytes, checksum, reserved.
public struct Report: Equatable, Sendable {
    public static let length = 90
    public static let argumentCount = 80

    public enum Status: UInt8, Sendable {
        case new = 0, busy = 1, ok = 2, failed = 3, timeout = 4, unsupported = 5
    }

    public var status: UInt8 = 0
    public var transaction: UInt8
    public var size: UInt8
    public var commandClass: UInt8
    public var command: UInt8
    public var args: [UInt8]

    public init(_ commandClass: UInt8, _ command: UInt8, size: UInt8, _ args: [UInt8] = [], transaction: UInt8 = 0x3F) {
        precondition(args.count <= Self.argumentCount && size <= Self.argumentCount)
        self.transaction = transaction
        self.size = size
        self.commandClass = commandClass
        self.command = command
        self.args = args + [UInt8](repeating: 0, count: Self.argumentCount - args.count)
    }

    public init?(bytes: [UInt8]) {
        guard bytes.count == Self.length else { return nil }
        status = bytes[0]
        transaction = bytes[1]
        size = bytes[5]
        commandClass = bytes[6]
        command = bytes[7]
        args = Array(bytes[8..<88])
    }

    public var bytes: [UInt8] {
        var out = [status, transaction, 0, 0, 0, size, commandClass, command] + args + [0, 0]
        out[88] = Self.checksum(out)
        return out
    }

    /// XOR of everything between the transaction id and the checksum.
    public static func checksum(_ bytes: [UInt8]) -> UInt8 { bytes[2..<88].reduce(0, ^) }

    /// True when `self` is the mouse's answer to `request`, not a leftover from an earlier command.
    public func answers(_ request: Report) -> Bool {
        commandClass == request.commandClass && command == request.command
    }
}

extension UInt16 {
    var hi: UInt8 { UInt8(self >> 8) }
    var lo: UInt8 { UInt8(self & 0xFF) }
    init(_ hi: UInt8, _ lo: UInt8) { self = UInt16(hi) << 8 | UInt16(lo) }
}
