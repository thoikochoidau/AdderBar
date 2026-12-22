import Foundation

public enum LinkKind: String, Sendable {
    case cable, receiver, bluetooth
    /// The mouse only takes macro contents over USB. Bluetooth has no command for them.
    public var canStoreMacros: Bool { self != .bluetooth }
    /// Over Bluetooth the mouse accepts a macro on a button but sends nothing when it's pressed
    /// (seen with firmware 2.05, however the button was set).
    public var playsMacros: Bool { self != .bluetooth }
    /// Polling rate is a USB setting; Bluetooth sets its own pace.
    public var hasPollingRate: Bool { self != .bluetooth }
}

public struct Battery: Equatable, Sendable {
    public var percent: Int
    public var charging: Bool
    public init(percent: Int, charging: Bool) { self.percent = percent; self.charging = charging }
}

/// Everything the app can ask of the mouse, whichever way it is connected.
/// Every setter reads the value back and throws `LinkError.notSaved` if it didn't stick.
public protocol MouseLink: AnyObject, Sendable {
    var kind: LinkKind { get }
    func battery() async throws -> Battery
    func stages() async throws -> DPIStages
    func set(stages: DPIStages) async throws
    /// Nil when the mouse runs an effect this app doesn't offer.
    func lighting() async throws -> Lighting?
    func set(lighting: Lighting) async throws
    /// Shows one color right away without saving it, so it can be called many times a second.
    func show(_ color: RGB) async throws
    /// Ends `show` by putting the saved effect back on.
    func showSavedLighting() async throws
    func brightness() async throws -> Int
    func set(brightness: Int) async throws
    func sleepSeconds() async throws -> Int
    func set(sleepSeconds: Int) async throws
    func pollingRate() async throws -> Int?
    func set(pollingRate: Int) async throws
    func buttons() async throws -> [Control: ButtonAction]
    func set(_ control: Control, to action: ButtonAction) async throws
    func macroIDs() async throws -> [UInt16]
    func macroData(_ id: UInt16) async throws -> [UInt8]
    func store(macro id: UInt16, data: [UInt8]) async throws
    func delete(macro id: UInt16) async throws
    func close()
}

public protocol ReportChannel: AnyObject, Sendable {
    func exchange(_ request: Report) async throws -> Report
    func close()
}

public protocol FrameChannel: AnyObject, Sendable {
    func exchange(_ key: [UInt8], _ payload: [UInt8]) async throws -> [UInt8]
    func close()
}

extension BluetoothChannel: FrameChannel {}

private func confirm(_ saved: Bool) throws { if !saved { throw LinkError.notSaved } }

// MARK: - 2.4 GHz receiver and cable

public final class USBLink: MouseLink {
    public let kind: LinkKind
    private let channel: ReportChannel
    public init(kind: LinkKind, channel: ReportChannel) { self.kind = kind; self.channel = channel }
    public func close() { channel.close() }

    public func battery() async throws -> Battery {
        let level = try await channel.exchange(Command.battery)
        let charging = try await channel.exchange(Command.charging)
        return Battery(percent: Command.parseBattery(level), charging: charging.args[1] == 1)
    }

    public func stages() async throws -> DPIStages {
        guard let s = Command.parseDPIStages(try await channel.exchange(Command.dpiStages)) else { throw LinkError.unsupported }
        return s
    }
    public func set(stages: DPIStages) async throws {
        _ = try await channel.exchange(Command.setDPIStages(stages))
        try confirm(try await self.stages() == stages)
    }

    public func lighting() async throws -> Lighting? { Command.parseLighting(try await channel.exchange(Command.lighting)) }
    public func set(lighting: Lighting) async throws {
        _ = try await channel.exchange(Command.setLighting(lighting))
        try confirm(try await self.lighting() == lighting)
    }

    public func show(_ color: RGB) async throws {
        _ = try await channel.exchange(Command.showLighting(Lighting.steady(color).body))
    }
    public func showSavedLighting() async throws {
        let saved = try await channel.exchange(Command.lighting)
        _ = try await channel.exchange(Command.showLighting(Array(saved.args[2..<12])))
    }

    public func brightness() async throws -> Int { Command.parseBrightness(try await channel.exchange(Command.brightness)) }
    public func set(brightness: Int) async throws {
        _ = try await channel.exchange(Command.setBrightness(percent: brightness))
        try confirm(try await self.brightness() == brightness)
    }

    public func sleepSeconds() async throws -> Int { Command.parseIdleTime(try await channel.exchange(Command.idleTime)) }
    public func set(sleepSeconds: Int) async throws {
        _ = try await channel.exchange(Command.setIdleTime(seconds: sleepSeconds))
        try confirm(try await self.sleepSeconds() == sleepSeconds)
    }

    public func pollingRate() async throws -> Int? { Command.parsePollingRate(try await channel.exchange(Command.pollingRate)) }
    public func set(pollingRate: Int) async throws {
        _ = try await channel.exchange(Command.setPollingRate(pollingRate))
        try confirm(try await self.pollingRate() == pollingRate)
    }

    private func button(_ c: Control) async throws -> ButtonAction {
        let reply = try await channel.exchange(Command.button(c.rawValue))
        guard let action = Command.parseButton(reply, slot: c.rawValue) else { throw LinkError.noAnswer }
        return action
    }
    public func buttons() async throws -> [Control: ButtonAction] {
        var out: [Control: ButtonAction] = [:]
        for c in Control.allCases { out[c] = try await button(c) }
        return out
    }
    public func set(_ control: Control, to action: ButtonAction) async throws {
        _ = try await channel.exchange(Command.setButton(control.rawValue, action))
        try confirm(try await button(control).block == action.block)
    }

    public func macroIDs() async throws -> [UInt16] {
        // One reply holds 32 ids, which is far more than ten buttons can use.
        let a = try await channel.exchange(Command.macroList).args
        return (0..<min(Int(UInt16(a[2], a[3])), 32)).map { UInt16(a[4 + $0 * 2], a[5 + $0 * 2]) }
    }
    public func macroData(_ id: UInt16) async throws -> [UInt8] {
        let size = Command.parseMacroSize(try await channel.exchange(Command.macroSize(id)))
        guard size <= Macro.maxBytes else { throw LinkError.unsupported }
        var data: [UInt8] = []
        while data.count < size {
            let reply = try await channel.exchange(Command.macroData(id, offset: data.count))
            data += reply.args[7..<(7 + min(Command.macroChunk, size - data.count))]
        }
        return data
    }
    public func store(macro id: UInt16, data: [UInt8]) async throws {
        // Storage can't be rewritten in place, so an old version goes first. "Refused" means there wasn't one.
        do { try await delete(macro: id) } catch LinkError.refused {}
        _ = try await channel.exchange(Command.setMacroSize(id, data.count))
        for offset in stride(from: 0, to: data.count, by: Command.macroChunk) {
            let chunk = Array(data[offset..<min(offset + Command.macroChunk, data.count)])
            _ = try await channel.exchange(Command.setMacroData(id, offset: offset, chunk))
        }
        try confirm(try await macroData(id) == data)
    }
    public func delete(macro id: UInt16) async throws { _ = try await channel.exchange(Command.deleteMacro(id)) }
}

// MARK: - Bluetooth

public final class BluetoothLink: MouseLink {
    public let kind = LinkKind.bluetooth
    private let channel: FrameChannel
    private static let logo: UInt8 = 0x04
    public init(channel: FrameChannel) { self.channel = channel }
    public func close() { channel.close() }

    private func read(_ key: [UInt8], atLeast count: Int = 1) async throws -> [UInt8] {
        let data = try await channel.exchange(key, [])
        guard data.count >= count else { throw LinkError.noAnswer }
        return data
    }

    public func battery() async throws -> Battery {
        let level = try await read([0x05, 0x81, 0x00, 0x01])[0]
        let charging = try await read([0x05, 0x85, 0x00, 0x01])[0]
        return Battery(percent: Int((Double(level) * 100 / 255).rounded()), charging: charging == 1)
    }

    public func stages() async throws -> DPIStages {
        let table = try await read([0x0B, 0x84, 0x01, 0x00], atLeast: 2)
        guard let s = DPIStages(table: table, word: { UInt16($1, $0) }) else { throw LinkError.unsupported }
        return s
    }
    public func set(stages: DPIStages) async throws {
        var payload: [UInt8] = [UInt8(stages.active + 1), UInt8(stages.values.count)]
        // Always five rows; the count says how many are in use.
        for i in 0..<DPIStages.maxCount {
            let v = UInt16(i < stages.values.count ? stages.values[i] : stages.values.last!)
            payload += [UInt8(i + 1), v.lo, v.hi, v.lo, v.hi, 0, 0]
        }
        _ = try await channel.exchange([0x0B, 0x04, 0x01, 0x00], payload + [0])
        try confirm(try await self.stages() == stages)
    }

    // Target 1 is the saved effect, which survives a restart. Target 0 is what the light shows now.
    public func lighting() async throws -> Lighting? { Lighting(body: try await read([0x10, 0x83, 0x01, Self.logo], atLeast: 10)) }
    private static func padded(_ body: [UInt8]) -> [UInt8] { body + [UInt8](repeating: 0, count: 10 - body.count) }
    public func set(lighting: Lighting) async throws {
        _ = try await channel.exchange([0x10, 0x03, 0x01, Self.logo], Self.padded(lighting.body))
        try confirm(try await self.lighting() == lighting)
    }
    public func show(_ color: RGB) async throws {
        _ = try await channel.exchange([0x10, 0x03, 0x00, Self.logo], Self.padded(Lighting.steady(color).body))
    }
    public func showSavedLighting() async throws {
        let saved = try await read([0x10, 0x83, 0x01, Self.logo], atLeast: 10)
        _ = try await channel.exchange([0x10, 0x03, 0x00, Self.logo], Array(saved.prefix(10)))
    }

    public func brightness() async throws -> Int {
        Int((Double(try await read([0x10, 0x85, 0x01, Self.logo])[0]) * 100 / 255).rounded())
    }
    public func set(brightness: Int) async throws {
        _ = try await channel.exchange([0x10, 0x05, 0x01, Self.logo], [Command.setBrightness(percent: brightness).args[2]])
        try confirm(try await self.brightness() == brightness)
    }

    public func sleepSeconds() async throws -> Int {
        let b = try await read([0x05, 0x84, 0x00, 0x00], atLeast: 2)
        return Int(UInt16(b[1], b[0]))
    }
    public func set(sleepSeconds: Int) async throws {
        let v = UInt16(min(max(sleepSeconds, 60), 900))
        _ = try await channel.exchange([0x05, 0x04, 0x00, 0x00], [v.lo, v.hi])
        try confirm(try await self.sleepSeconds() == sleepSeconds)
    }

    public func pollingRate() async throws -> Int? { nil }
    public func set(pollingRate: Int) async throws { throw LinkError.unsupported }

    /// 16 bytes per button: slot, a leftover flag, then seven pairs of (current, factory).
    static func parseButtons(_ data: [UInt8]) -> [Control: ButtonAction] {
        var out: [Control: ButtonAction] = [:]
        for at in stride(from: 0, through: data.count - 16, by: 16) {
            guard let c = Control(rawValue: data[at]) else { continue }
            out[c] = ButtonAction(block: (0..<7).map { data[at + 2 + $0 * 2] })
        }
        return out
    }
    public func buttons() async throws -> [Control: ButtonAction] {
        Self.parseButtons(try await read([0x08, 0x83, 0x01, 0x00], atLeast: 16))
    }
    public func set(_ control: Control, to action: ButtonAction) async throws {
        _ = try await channel.exchange([0x08, 0x04, 0x01, control.rawValue], [0x01, control.rawValue, 0x00] + action.block)
        let saved = Self.parseButtons(try await read([0x08, 0x84, 0x01, control.rawValue], atLeast: 16))
        try confirm(saved[control]?.block == action.block)
    }

    public func macroIDs() async throws -> [UInt16] { throw LinkError.unsupported }
    public func macroData(_ id: UInt16) async throws -> [UInt8] { throw LinkError.unsupported }
    public func store(macro id: UInt16, data: [UInt8]) async throws { throw LinkError.unsupported }
    public func delete(macro id: UInt16) async throws { throw LinkError.unsupported }
}
