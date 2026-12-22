import Foundation

public struct RGB: Codable, Hashable, Sendable {
    public var r: UInt8, g: UInt8, b: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.r = r; self.g = g; self.b = b }
    public static let green = RGB(0x44, 0xD6, 0x2C)
}

/// What the logo light does. The DeathAdder V2 Pro has a single light, under the palm.
public enum Lighting: Codable, Hashable, Sendable {
    case off
    case steady(RGB)
    case spectrum
    /// The mouse's wave effect. With one light there's nowhere for a wave to travel, so it shows as a
    /// quick run through every color. `pace` is the wait between steps: 1 is the fastest.
    case fastSpectrum(pace: UInt8)
    case breathing(RGB)
    case breathingDual(RGB, RGB)
    case breathingRandom
    case reactive(RGB, speed: UInt8)
}

public struct DPIStages: Codable, Hashable, Sendable {
    public static let range = 100...20_000
    public static let maxCount = 5

    public var values: [Int]
    /// Index into `values`.
    public var active: Int

    public init(values: [Int], active: Int) {
        let clean = values.prefix(Self.maxCount).map(Self.clamp)
        self.values = clean.isEmpty ? [800] : clean
        self.active = min(max(active, 0), self.values.count - 1)
    }

    /// The sensor moves in steps of 50.
    public static func clamp(_ dpi: Int) -> Int {
        let rounded = Int((Double(dpi) / 50).rounded()) * 50
        return min(max(rounded, range.lowerBound), range.upperBound)
    }

    /// Reads a typed number such as "1600", "1,600" or "1.600". Nil for anything else.
    public static func parse(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^([0-9]+|[0-9]{1,3}([., \u00a0\u202f][0-9]{3})+)$"#
        guard text.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return Int(text.filter(\.isNumber))
    }

    public var current: Int { values[active] }

    /// Reads `[active, count, (stage id, x, y, 0, 0) ...]`. This mouse numbers stages from 1.
    /// `word` joins two bytes, because USB and Bluetooth disagree on byte order.
    init?(table t: [UInt8], word: (UInt8, UInt8) -> UInt16) {
        guard t.count >= 2, (1...Self.maxCount).contains(Int(t[1])) else { return nil }
        var ids: [UInt8] = [], values: [Int] = []
        for i in 0..<Int(t[1]) {
            let at = 2 + i * 7
            guard at + 2 < t.count else { return nil }
            ids.append(t[at])
            values.append(Int(word(t[at + 1], t[at + 2])))
        }
        guard values.allSatisfy(Self.range.contains) else { return nil }
        self.values = values
        active = ids.firstIndex(of: t[0]) ?? 0
    }
}

/// Builders and parsers for every setting command the app uses.
public enum Command {
    static let store: UInt8 = 0x01
    /// Changes the light for now without writing to the mouse's memory.
    static let live: UInt8 = 0x00
    static let logo: UInt8 = 0x04

    // MARK: Identity and power
    public static let firmware = Report(0x00, 0x81, size: 2)
    public static let battery = Report(0x07, 0x80, size: 2)
    public static let charging = Report(0x07, 0x84, size: 2)

    /// The mouse reports charge as 0–255.
    public static func parseBattery(_ r: Report) -> Int { Int((Double(r.args[1]) * 100 / 255).rounded()) }

    public static let idleTime = Report(0x07, 0x83, size: 2)
    public static func parseIdleTime(_ r: Report) -> Int { Int(UInt16(r.args[0], r.args[1])) }
    public static func setIdleTime(seconds: Int) -> Report {
        let v = UInt16(min(max(seconds, 60), 900))
        return Report(0x07, 0x03, size: 2, [v.hi, v.lo])
    }

    // MARK: Polling rate
    public static let pollingRates = [125, 500, 1000]
    public static let pollingRate = Report(0x00, 0x85, size: 1)
    public static func parsePollingRate(_ r: Report) -> Int? { [0x01: 1000, 0x02: 500, 0x08: 125][r.args[0]] }
    public static func setPollingRate(_ hz: Int) -> Report {
        let code: UInt8 = hz == 1000 ? 0x01 : hz == 125 ? 0x08 : 0x02
        return Report(0x00, 0x05, size: 1, [code])
    }

    // MARK: DPI
    public static let dpiStages = Report(0x04, 0x86, size: 0x26, [store])
    public static func parseDPIStages(_ r: Report) -> DPIStages? {
        DPIStages(table: Array(r.args[1..<38])) { UInt16($0, $1) }
    }
    public static func setDPIStages(_ s: DPIStages) -> Report {
        var args: [UInt8] = [store, UInt8(s.active + 1), UInt8(s.values.count)]
        for (i, dpi) in s.values.enumerated() {
            let v = UInt16(dpi)
            args += [UInt8(i + 1), v.hi, v.lo, v.hi, v.lo, 0, 0]
        }
        return Report(0x04, 0x06, size: 0x26, args)
    }

    // MARK: Lighting
    public static let brightness = Report(0x0F, 0x84, size: 3, [store, logo])
    public static func parseBrightness(_ r: Report) -> Int { Int((Double(r.args[2]) * 100 / 255).rounded()) }
    public static func setBrightness(percent: Int) -> Report {
        let v = UInt8((Double(min(max(percent, 0), 100)) * 255 / 100).rounded())
        return Report(0x0F, 0x04, size: 3, [store, logo, v])
    }

    public static let lighting = Report(0x0F, 0x82, size: 0x0C, [store, logo])
    public static func parseLighting(_ r: Report) -> Lighting? { Lighting(body: Array(r.args[2..<12])) }
    public static func setLighting(_ effect: Lighting) -> Report {
        Report(0x0F, 0x02, size: UInt8(2 + effect.body.count), [store, logo] + effect.body)
    }
    static func showLighting(_ body: [UInt8]) -> Report {
        Report(0x0F, 0x02, size: UInt8(2 + body.count), [live, logo] + body)
    }
}

extension Lighting {
    /// The effect bytes. USB and Bluetooth use the same ones.
    var body: [UInt8] {
        switch self {
        case .off: [0x00, 0, 0, 0]
        case .steady(let c): [0x01, 0, 0, 1, c.r, c.g, c.b]
        case .spectrum: [0x03, 0, 0, 0]
        case .fastSpectrum(let pace): [0x04, 1, max(pace, 1), 0]
        case .breathing(let c): [0x02, 1, 0, 1, c.r, c.g, c.b]
        case .breathingDual(let a, let b): [0x02, 2, 0, 2, a.r, a.g, a.b, b.r, b.g, b.b]
        case .breathingRandom: [0x02, 0, 0, 0]
        case .reactive(let c, let speed): [0x05, 0, min(max(speed, 1), 4), 1, c.r, c.g, c.b]
        }
    }

    init?(body b: [UInt8]) {
        guard b.count >= 10 else { return nil }
        let first = RGB(b[4], b[5], b[6])
        switch b[0] {
        case 0x00: self = .off
        case 0x01: self = .steady(first)
        case 0x02: self = b[1] == 1 ? .breathing(first) : b[1] == 2 ? .breathingDual(first, RGB(b[7], b[8], b[9])) : .breathingRandom
        case 0x03: self = .spectrum
        case 0x04: self = .fastSpectrum(pace: max(b[2], 1))
        case 0x05: self = .reactive(first, speed: b[2])
        default: return nil
        }
    }
}
