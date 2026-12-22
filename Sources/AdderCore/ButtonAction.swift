import Foundation

/// Keyboard modifiers in USB HID bit order.
public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let control = Modifiers(rawValue: 0x01)
    public static let shift = Modifiers(rawValue: 0x02)
    public static let option = Modifiers(rawValue: 0x04)
    public static let command = Modifiers(rawValue: 0x08)
}

public enum MouseButton: UInt8, Codable, CaseIterable, Sendable {
    case left = 0x01, right = 0x02, middle = 0x03, back = 0x04, forward = 0x05
    case scrollUp = 0x09, scrollDown = 0x0A
}

public enum DPIAction: Codable, Hashable, Sendable {
    case next, previous, cycleUp, cycleDown
    /// 1-based stage number, as the mouse counts them here.
    case stage(Int)
    /// Use this DPI only while the button is held.
    case hold(Int)
}

public enum MacroMode: Codable, Hashable, Sendable {
    case times(Int)
    case whileHeld
    case toggle
}

/// What one physical button does. Encodes to the 7-byte block the mouse stores.
public enum ButtonAction: Codable, Hashable, Sendable {
    case disabled
    case mouse(MouseButton)
    case doubleClick(MouseButton)
    case key(Modifiers, UInt8)
    case media(UInt16)
    case dpi(DPIAction)
    case macro(id: UInt16, MacroMode)
    /// Steps through the profiles stored on the mouse; the factory job of the button underneath.
    case nextProfile
    /// Anything we don't model. Kept byte for byte so it can be written back untouched.
    case raw([UInt8])

    public static let blockLength = 7

    public var block: [UInt8] {
        func make(_ cls: UInt8, _ data: [UInt8]) -> [UInt8] {
            [cls, UInt8(data.count)] + data + [UInt8](repeating: 0, count: 5 - data.count)
        }
        switch self {
        case .disabled: return make(0x00, [])
        case .mouse(let b): return make(0x01, [b.rawValue])
        case .doubleClick(let b): return make(0x0B, [b.rawValue])
        case .key(let m, let k): return make(0x02, [m.rawValue, k])
        case .media(let u): return make(0x0A, [u.hi, u.lo])
        case .dpi(let a):
            switch a {
            case .next: return make(0x06, [0x01])
            case .previous: return make(0x06, [0x02])
            case .cycleUp: return make(0x06, [0x06])
            case .cycleDown: return make(0x06, [0x07])
            case .stage(let n): return make(0x06, [0x03, UInt8(min(max(n, 1), DPIStages.maxCount))])
            case .hold(let dpi):
                let v = UInt16(DPIStages.clamp(dpi))
                return make(0x06, [0x05, v.hi, v.lo, v.hi, v.lo])
            }
        case .macro(let id, let mode):
            switch mode {
            case .times(let n): return make(0x03, [id.hi, id.lo, UInt8(min(max(n, 1), 255))])
            case .whileHeld: return make(0x04, [id.hi, id.lo])
            case .toggle: return make(0x05, [id.hi, id.lo])
            }
        case .nextProfile: return make(0x07, [0x04])
        case .raw(let b): return Array((b + [UInt8](repeating: 0, count: 7)).prefix(7))
        }
    }

    public init(block b: [UInt8]) {
        precondition(b.count == Self.blockLength)
        let data = Array(b[2..<(2 + min(Int(b[1]), 5))])
        self = Self.decode(b[0], data) ?? .raw(b)
        // Never let a lossy decode silently change what gets written back.
        if block != b { self = .raw(b) }
    }

    private static func decode(_ cls: UInt8, _ d: [UInt8]) -> ButtonAction? {
        func button(_ i: Int) -> MouseButton? { d.indices.contains(i) ? MouseButton(rawValue: d[i]) : nil }
        switch (cls, d.count) {
        case (0x00, 0): return .disabled
        case (0x01, 1): return button(0).map { .mouse($0) }
        case (0x0B, 1): return button(0).map { .doubleClick($0) }
        case (0x02, 2): return .key(Modifiers(rawValue: d[0]), d[1])
        case (0x0A, 2): return .media(UInt16(d[0], d[1]))
        case (0x06, 1): return [0x01: .dpi(.next), 0x02: .dpi(.previous), 0x06: .dpi(.cycleUp), 0x07: .dpi(.cycleDown)][d[0]]
        case (0x06, 2) where d[0] == 0x03: return .dpi(.stage(Int(d[1])))
        case (0x06, 5) where d[0] == 0x05: return .dpi(.hold(Int(UInt16(d[1], d[2]))))
        case (0x03, 3): return .macro(id: UInt16(d[0], d[1]), .times(Int(d[2])))
        case (0x04, 2): return .macro(id: UInt16(d[0], d[1]), .whileHeld)
        case (0x05, 2): return .macro(id: UInt16(d[0], d[1]), .toggle)
        case (0x07, 1) where d[0] == 0x04: return .nextProfile
        default: return nil
        }
    }

    public var macroID: UInt16? { if case .macro(let id, _) = self { id } else { nil } }
}

extension Command {
    /// The third byte picks the normal (0) or Hypershift (1) layer. Only the request's value counts:
    /// in replies the mouse leaves whatever it last stored there.
    public static func button(_ slot: UInt8) -> Report { Report(0x02, 0x8C, size: 10, [store, slot, 0]) }
    /// Takes effect at once and is kept in the mouse's memory.
    public static func setButton(_ slot: UInt8, _ action: ButtonAction) -> Report {
        Report(0x02, 0x0C, size: 10, [store, slot, 0] + action.block)
    }
    /// Nil if the reply is about some other button.
    public static func parseButton(_ r: Report, slot: UInt8) -> ButtonAction? {
        guard r.args[0] == store, r.args[1] == slot else { return nil }
        return ButtonAction(block: Array(r.args[3..<10]))
    }
}

/// The ten controls the mouse says can be remapped.
public enum Control: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case left = 0x01, right = 0x02, wheel = 0x03, back = 0x04, forward = 0x05
    case dpiUp = 0x0B, dpiDown = 0x0C, underneath = 0x0E
    case scrollUp = 0x09, scrollDown = 0x0A

    public var id: UInt8 { rawValue }

    /// Read from a DeathAdder V2 Pro in its factory state.
    public var factory: ButtonAction {
        switch self {
        case .left: .mouse(.left)
        case .right: .mouse(.right)
        case .wheel: .mouse(.middle)
        case .back: .mouse(.back)
        case .forward: .mouse(.forward)
        case .dpiUp: .dpi(.next)
        case .dpiDown: .dpi(.previous)
        case .underneath: .nextProfile
        case .scrollUp: .mouse(.scrollUp)
        case .scrollDown: .mouse(.scrollDown)
        }
    }
}
