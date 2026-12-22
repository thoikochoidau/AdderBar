import Foundation

public enum LinkError: Error, Equatable, Sendable {
    /// macOS hasn't granted Input Monitoring.
    case inputPermission
    /// macOS hasn't granted Bluetooth.
    case bluetoothPermission
    /// The mouse is off, asleep or out of range.
    case noAnswer
    case disconnected
    /// The mouse understood the command but turned it down.
    case refused
    /// This connection or mouse has no such command.
    case unsupported
    /// The value read back didn't match what was written.
    case notSaved
}
