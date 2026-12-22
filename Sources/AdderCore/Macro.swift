import Foundation

public enum MacroStep: Codable, Hashable, Sendable {
    case keyDown(UInt8)
    case keyUp(UInt8)
    /// Every mouse button held after this step, one bit each: left 1, right 2, middle 4, back 8, forward 16.
    case mouse(UInt8)
    case scroll(Int8)
    case wait(ms: Int)

    var bytes: [UInt8] {
        switch self {
        case .keyDown(let k): return [0x01, k]
        case .keyUp(let k): return [0x02, k]
        case .mouse(let mask): return [0x08, mask]
        case .scroll(let n): return [0x0A, UInt8(bitPattern: n)]
        case .wait(let ms):
            let v = UInt16(min(max(ms, 0), 65535))
            return v <= 255 ? [0x11, v.lo] : [0x12, v.hi, v.lo]
        }
    }
}

public struct Macro: Codable, Hashable, Identifiable, Sendable {
    public var id: UInt16
    public var name: String
    public var steps: [MacroStep]

    public init(id: UInt16, name: String, steps: [MacroStep] = []) {
        self.id = id; self.name = name; self.steps = steps
    }

    public enum Problem: Error, Equatable { case empty, tooLong }
    public static let maxBytes = 2048

    /// Steps plus whatever releases are missing, so a macro can never leave a key or button stuck down.
    public var safeSteps: [MacroStep] {
        var held: [UInt8] = [], mask: UInt8 = 0
        for step in steps {
            switch step {
            case .keyDown(let k): if !held.contains(k) { held.append(k) }
            case .keyUp(let k): held.removeAll { $0 == k }
            case .mouse(let m): mask = m
            default: break
            }
        }
        return steps + held.reversed().map { .keyUp($0) } + (mask == 0 ? [] : [.mouse(0)])
    }

    public func encoded() throws -> [UInt8] {
        guard !steps.isEmpty else { throw Problem.empty }
        let out = safeSteps.flatMap(\.bytes)
        guard out.count <= Self.maxBytes else { throw Problem.tooLong }
        return out
    }

    public static func decode(_ data: [UInt8]) -> [MacroStep]? {
        var steps: [MacroStep] = [], i = 0
        while i < data.count {
            let op = data[i], need = op == 0x12 ? 2 : 1
            guard i + need < data.count else { return nil }
            let v = data[i + 1]
            switch op {
            case 0x01: steps.append(.keyDown(v))
            case 0x02: steps.append(.keyUp(v))
            case 0x08: steps.append(.mouse(v))
            case 0x0A: steps.append(.scroll(Int8(bitPattern: v)))
            case 0x11: steps.append(.wait(ms: Int(v)))
            case 0x12: steps.append(.wait(ms: Int(UInt16(v, data[i + 2]))))
            default: return nil
            }
            i += need + 1
        }
        return steps
    }
}

extension Command {
    static let macroChunk = 64
    private static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    public static let macroList = Report(0x06, 0x8B, size: 0x44)
    public static func deleteMacro(_ id: UInt16) -> Report { Report(0x06, 0x03, size: 2, [id.hi, id.lo]) }
    public static func macroSize(_ id: UInt16) -> Report { Report(0x06, 0x88, size: 6, [id.hi, id.lo]) }
    public static func parseMacroSize(_ r: Report) -> Int { r.args[2..<6].reduce(0) { $0 << 8 | Int($1) } }
    public static func setMacroSize(_ id: UInt16, _ size: Int) -> Report {
        Report(0x06, 0x08, size: 6, [id.hi, id.lo] + be32(size))
    }
    public static func macroData(_ id: UInt16, offset: Int) -> Report {
        Report(0x06, 0x89, size: UInt8(7 + macroChunk), [id.hi, id.lo] + be32(offset) + [UInt8(macroChunk)])
    }
    public static func setMacroData(_ id: UInt16, offset: Int, _ chunk: [UInt8]) -> Report {
        Report(0x06, 0x09, size: UInt8(7 + chunk.count), [id.hi, id.lo] + be32(offset) + [UInt8(chunk.count)] + chunk)
    }
}
