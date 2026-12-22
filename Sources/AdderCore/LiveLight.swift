import Foundation

/// A light effect the mouse can't do by itself. The app plays it by sending one color after another.
public struct LiveLight: Codable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case glitch, party, police, lightning, heartbeat, candle
        /// The others bring their own colors.
        public var usesColor: Bool { self == .heartbeat }
        public var flashes: Bool { [.glitch, .party, .police, .lightning].contains(self) }
    }
    public enum Speed: String, Codable, CaseIterable, Sendable {
        case slow, normal, fast
        var stretch: Double { self == .slow ? 1.8 : self == .fast ? 0.6 : 1 }
    }
    public var style: Style
    public var color: RGB
    public var speed: Speed
    public init(_ style: Style, color: RGB = .green, speed: Speed = .normal) {
        self.style = style; self.color = color; self.speed = speed
    }
}

/// An endless run of colors for one effect.
public struct LightShow {
    public struct Step: Equatable, Sendable {
        public let color: RGB
        public let milliseconds: Int
    }

    /// A change takes the mouse about 30 ms over Bluetooth, so nothing shorter is worth asking for.
    static let shortest = 35
    static let black = RGB(0, 0, 0), white = RGB(255, 255, 255)
    static let neon = [RGB(255, 0, 90), RGB(0, 255, 255), RGB(0, 255, 40), RGB(255, 230, 0), RGB(130, 0, 255), RGB(255, 0, 0), RGB(0, 40, 255), RGB(255, 80, 0), RGB(255, 0, 255)]

    private let light: LiveLight
    private let pick: (ClosedRange<Int>) -> Int
    private var upcoming: [Step] = []
    private var last = black

    /// - Parameter pick: chooses a number from a range; tests pass a repeatable one.
    public init(_ light: LiveLight, pick: @escaping (ClosedRange<Int>) -> Int = { .random(in: $0) }) {
        self.light = light
        self.pick = pick
    }

    public mutating func next() -> Step {
        while upcoming.isEmpty { compose() }
        return upcoming.removeFirst()
    }

    private mutating func add(_ color: RGB, _ milliseconds: Int) {
        upcoming.append(Step(color: color, milliseconds: max(Int(Double(milliseconds) * light.speed.stretch), Self.shortest)))
        last = color
    }
    private func neon() -> RGB {
        let choices = Self.neon.filter { $0 != last }
        return choices[pick(0...(choices.count - 1))]
    }

    private mutating func compose() {
        switch light.style {
        case .glitch: glitch()
        case .party: add(neon(), 400)
        case .police:
            for color in [RGB(255, 0, 0), RGB(0, 40, 255)] {
                add(color, 90); add(Self.black, 60); add(color, 90); add(Self.black, 130)
            }
        case .lightning:
            let sky = RGB(6, 10, 40)
            add(sky, pick(500...2600))
            for _ in 0..<pick(1...3) { add(Self.white, pick(45...90)); add(sky, pick(45...110)) }
            add(Self.white, 60); add(RGB(120, 140, 220), 70); add(RGB(50, 60, 120), 90)
        case .heartbeat:
            for (level, time) in [(1.0, 90), (0.5, 70), (0.2, 90), (0.8, 90), (0.4, 80), (0.15, 90), (0.05, 480)] {
                add(light.color.dimmed(to: level), time)
            }
        case .candle:
            let level = Double(pick(35...100)) / 100
            add(RGB(255, UInt8(pick(85...125)), 12).dimmed(to: level), pick(70...150))
        }
    }

    /// Hard cuts, stutters, dropouts and torn colors in no fixed order, with a short freeze now and
    /// then so it reads as a fault and not as a pattern.
    private mutating func glitch() {
        switch pick(1...100) {
        case ...45:
            for _ in 0..<pick(3...8) { add(neon(), pick(40...95)) }
        case ...65:
            let a = neon(); add(a, 45)
            let b = neon(); add(b, 45)
            for _ in 0..<pick(2...4) { add(a, 45); add(b, 45) }
        case ...80:
            for _ in 0..<pick(1...3) { add(Self.black, pick(40...80)); add(neon(), pick(40...70)) }
        case ...92:
            for color in [Self.white, RGB(255, 0, 0), RGB(0, 255, 0), RGB(0, 0, 255)] where color != last { add(color, 45) }
        default:
            add(neon(), pick(160...340))
        }
    }
}

extension RGB {
    func dimmed(to level: Double) -> RGB {
        func part(_ v: UInt8) -> UInt8 { UInt8((Double(v) * min(max(level, 0), 1)).rounded()) }
        return RGB(part(r), part(g), part(b))
    }
}
