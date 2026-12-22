import Foundation
@testable import AdderCore

/// A stand-in that answers the way the real DeathAdder V2 Pro did during bring-up,
/// including its quirks. The starting values are the ones read from the hardware.
final class FakeMouse: @unchecked Sendable {
    var stageTable: [UInt8] = [3, 5, 1, 1, 0x90, 1, 0x90, 0, 0, 2, 3, 0x20, 3, 0x20, 0, 0, 3, 6, 0x40, 6, 0x40, 0, 0, 4, 0x0C, 0x80, 0x0C, 0x80, 0, 0, 5, 0x19, 0, 0x19, 0, 0, 0]
    var effect: [UInt8] = [3, 1, 0x28, 1, 0, 0xFF, 0, 0, 0xFF, 0]
    /// What the light shows now, and every color sent to it without saving.
    var shown: [UInt8] = [3, 1, 0x28, 1, 0, 0xFF, 0, 0, 0xFF, 0]
    var stream: [RGB] = []
    var savedLightWrites = 0
    var refuseShow = false
    func show(_ body: [UInt8]) throws {
        if refuseShow { throw LinkError.refused }
        shown = body
        if body[0] == 1 { stream.append(RGB(body[4], body[5], body[6])) }
    }
    var brightness: UInt8 = 2
    var idle: UInt16 = 300
    var poll: UInt8 = 1
    var blocks: [UInt8: [UInt8]] = Dictionary(uniqueKeysWithValues: Control.allCases.map { ($0.rawValue, $0.factory.block) })
    var hypershift: [UInt8: [UInt8]] = [:]
    var macros: [UInt16: [UInt8]] = [:]
    var asleep = false
    var refuseWrites = false
    /// Pretends to accept writes without keeping them.
    var forgetful = false
    var log: [String] = []
}

final class FakeReports: ReportChannel, @unchecked Sendable {
    let m: FakeMouse
    init(_ m: FakeMouse) { self.m = m }
    func close() {}
    func exchange(_ q: Report) async throws -> Report {
        await Task.yield()
        if m.asleep { throw LinkError.noAnswer }
        let isWrite = q.command & 0x80 == 0
        m.log.append(String(format: "%02x:%02x", q.commandClass, q.command))
        if isWrite, m.refuseWrites { throw LinkError.refused }
        if isWrite, m.forgetful { return q }
        var r = q; r.status = 2
        let id = UInt16(q.args[0], q.args[1])
        func put(_ b: [UInt8], at: Int = 0) { for (i, x) in b.enumerated() { r.args[at + i] = x } }
        switch (q.commandClass, q.command) {
        case (7, 0x80): put([0, 0xD7])
        case (7, 0x84): put([0, 0])
        case (7, 0x83): put([UInt8(m.idle >> 8), UInt8(m.idle & 0xFF)])
        case (7, 0x03): m.idle = id
        case (0, 0x85): put([m.poll])
        case (0, 0x05): m.poll = q.args[0]
        case (4, 0x86): put(m.stageTable, at: 1)
        case (4, 0x06): m.stageTable = Array(q.args[1..<38])
        case (0x0F, 0x84):
            guard q.args[1] == 4 else { throw LinkError.refused }
            put([m.brightness], at: 2)
        case (0x0F, 0x04): m.brightness = q.args[2]
        case (0x0F, 0x82): put([0, 4] + m.effect)
        case (0x0F, 0x02):
            let body = Array(q.args[2..<Int(q.size)]) + [UInt8](repeating: 0, count: 12 - Int(q.size))
            if q.args[0] == 0 { try m.show(body) } else { m.effect = body; m.savedLightWrites += 1 }
        case (2, 0x8C):
            guard let block = q.args[2] == 0 ? m.blocks[q.args[1]] : m.hypershift[q.args[1]] else { throw LinkError.refused }
            put([1] + block, at: 2) // the flag comes back as leftover noise
        case (2, 0x0C):
            guard m.blocks[q.args[1]] != nil else { throw LinkError.refused }
            if q.args[2] == 0 { m.blocks[q.args[1]] = Array(q.args[3..<10]) } else { m.hypershift[q.args[1]] = Array(q.args[3..<10]) }
        case (6, 0x8B): put([0, 0, 0, UInt8(m.macros.count)] + m.macros.keys.sorted().flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
        case (6, 0x88): guard let d = m.macros[id] else { throw LinkError.refused }; put([0, 0, UInt8(d.count >> 8), UInt8(d.count & 0xFF)], at: 2)
        // The real mouse refuses ids with the top bit set.
        case (6, 0x08): guard id < 0x8000, m.macros[id] == nil else { throw LinkError.refused }; m.macros[id] = [UInt8](repeating: 0xFF, count: Command.parseMacroSize(q))
        case (6, 0x89):
            guard let d = m.macros[id] else { throw LinkError.refused }
            let at = Command.parseMacroSize(q); put(Array(d[at..<min(at + 64, d.count)]), at: 7)
        case (6, 0x09):
            guard m.macros[id] != nil else { throw LinkError.refused }
            let at = Command.parseMacroSize(q), n = Int(q.args[6]); m.macros[id]!.replaceSubrange(at..<(at + n), with: q.args[7..<(7 + n)])
        case (6, 0x03): m.macros[id] = nil // also fine with the real mouse when there's nothing to delete
        default: throw LinkError.unsupported
        }
        return r
    }
}

final class FakeFrames: FrameChannel, @unchecked Sendable {
    let m: FakeMouse
    init(_ m: FakeMouse) { self.m = m }
    func close() {}
    /// Swaps the byte order of each stage's DPI, which is all that differs from USB.
    private func swapped(_ t: [UInt8]) -> [UInt8] {
        var t = t
        for i in 0..<5 { let a = 2 + i * 7; if a + 4 < t.count { t.swapAt(a + 1, a + 2); t.swapAt(a + 3, a + 4) } }
        return t
    }
    private func pairs(_ slot: UInt8) -> [UInt8] {
        [slot, 1] + zip(m.blocks[slot]!, Control(rawValue: slot)!.factory.block).flatMap { [$0, $1] }
    }
    func exchange(_ key: [UInt8], _ p: [UInt8]) async throws -> [UInt8] {
        await Task.yield()
        if m.asleep { throw LinkError.noAnswer }
        let isWrite = key[1] & 0x80 == 0
        if isWrite, m.refuseWrites { throw LinkError.refused }
        if isWrite, m.forgetful { return [] }
        switch (key[0], key[1], key[2], key[3]) {
        case (0x05, 0x81, 0, 1): return [0xD7]
        case (0x05, 0x85, 0, 1): return [0]
        case (0x05, 0x84, 0, 0): return [UInt8(m.idle & 0xFF), UInt8(m.idle >> 8)]
        case (0x05, 0x04, 0, 0): m.idle = UInt16(p[1]) << 8 | UInt16(p[0]); return []
        case (0x0B, 0x84, 1, 0): return Array(swapped(m.stageTable).prefix(1 + Int(m.stageTable[1]) * 7)) // one byte short, like the hardware
        case (0x0B, 0x04, 1, 0):
            guard p.count == 38 else { throw LinkError.refused }
            m.stageTable = Array(swapped(Array(p.prefix(37)))); return []
        case (0x10, 0x85, 1, 4): return [m.brightness]
        case (0x10, 0x05, 1, 4): m.brightness = p[0]; return []
        case (0x10, 0x83, 1, 4): return m.effect
        case (0x10, 0x03, 1, 4): guard p.count == 10 else { throw LinkError.refused }; m.effect = p; m.savedLightWrites += 1; return []
        case (0x10, 0x03, 0, 4): guard p.count == 10 else { throw LinkError.refused }; try m.show(p); return []
        case (0x08, 0x83, 1, 0): return [1, 2, 3, 4, 5, 0x0B, 0x0C, 0x0E, 9, 0x0A].flatMap(pairs)
        case (0x08, 0x84, 1, let s): guard m.blocks[s] != nil else { throw LinkError.refused }; return pairs(s)
        case (0x08, 0x04, 1, let s):
            guard p.count == 10, p[0] == 1, p[1] == s, p[2] == 0 else { throw LinkError.refused }
            m.blocks[s] = Array(p[3...]); return []
        default: throw LinkError.refused
        }
    }
}

func makeLink(_ kind: LinkKind, _ m: FakeMouse) -> any MouseLink {
    kind == .bluetooth ? BluetoothLink(channel: FakeFrames(m)) : USBLink(kind: kind, channel: FakeReports(m))
}
