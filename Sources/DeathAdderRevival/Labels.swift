import AdderCore
import SwiftUI

extension LinkKind {
    var title: String {
        switch self {
        case .cable: "USB cable"
        case .receiver: "2.4 GHz"
        case .bluetooth: "Bluetooth"
        }
    }
    var symbol: String {
        switch self {
        case .cable: "cable.connector"
        case .receiver: "antenna.radiowaves.left.and.right"
        case .bluetooth: "dot.radiowaves.left.and.right"
        }
    }
}

extension Battery {
    var symbol: String {
        if charging { return "battery.100percent.bolt" }
        return switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

extension Control {
    var title: String {
        switch self {
        case .left: "Left button"
        case .right: "Right button"
        case .wheel: "Wheel press"
        case .back: "Side button, rear"
        case .forward: "Side button, front"
        case .dpiUp: "DPI up"
        case .dpiDown: "DPI down"
        case .underneath: "Button underneath"
        case .scrollUp: "Scroll up"
        case .scrollDown: "Scroll down"
        }
    }
}

extension MouseButton {
    var title: String {
        switch self {
        case .left: "Left Click"
        case .right: "Right Click"
        case .middle: "Middle Click"
        case .back: "Back"
        case .forward: "Forward"
        case .scrollUp: "Scroll Up"
        case .scrollDown: "Scroll Down"
        }
    }
}

enum Media {
    static let all: [(String, UInt16)] = [
        ("Play / Pause", 0xCD), ("Next Track", 0xB5), ("Previous Track", 0xB6),
        ("Volume Up", 0xE9), ("Volume Down", 0xEA), ("Mute", 0xE2),
    ]
}

enum CommonShortcut {
    static let all: [(String, Modifiers, UInt8)] = [
        ("Copy", .command, 0x06), ("Paste", .command, 0x19), ("Cut", .command, 0x1B), ("Undo", .command, 0x1D),
        ("Close Window", .command, 0x1A), ("Mission Control", .control, 0x52),
        ("Space on the Left", .control, 0x50), ("Space on the Right", .control, 0x4F),
        ("Screenshot Selection", [.command, .shift], 0x21),
    ]
}

extension ButtonAction {
    func title(_ macros: [StoredMacro]) -> String {
        switch self {
        case .disabled: "Do Nothing"
        case .mouse(let b): b.title
        case .doubleClick: "Double-Click"
        case .key(let m, let k): Keys.name(m, k)
        case .media(let u): Media.all.first { $0.1 == u }?.0 ?? "Media Key"
        case .dpi(.next): "Next DPI Stage"
        case .dpi(.previous): "Previous DPI Stage"
        case .dpi(.cycleUp): "Cycle DPI Up"
        case .dpi(.cycleDown): "Cycle DPI Down"
        case .dpi(.stage(let n)): "DPI Stage \(n)"
        case .dpi(.hold(let d)): "\(d) DPI While Held"
        case .macro(let id, let mode):
            (macros.first { $0.id == id }?.macro.name ?? "Unknown Macro") + {
                switch mode {
                case .times(1): ""
                case .times(let n): " ×\(n)"
                case .whileHeld: " (while held)"
                case .toggle: " (on / off)"
                }
            }()
        case .nextProfile: "Next Onboard Profile"
        case .raw: "Set by Other Software"
        }
    }
}

/// The lighting choices, without their colours.
enum Effect: String, CaseIterable, Identifiable {
    case off = "Off", steady = "Solid", breathing = "Breathing", breathingDual = "Breathing, Two Colors"
    case breathingRandom = "Breathing, Random", spectrum = "Spectrum", fastSpectrum = "Spectrum, Ultrafast", reactive = "Flash on Click"
    var id: Self { self }

    init(_ l: Lighting) {
        self = switch l {
        case .off: .off
        case .steady: .steady
        case .spectrum: .spectrum
        case .fastSpectrum: .fastSpectrum
        case .breathing: .breathing
        case .breathingDual: .breathingDual
        case .breathingRandom: .breathingRandom
        case .reactive: .reactive
        }
    }
    var colors: Int { self == .breathingDual ? 2 : [.steady, .breathing, .reactive].contains(self) ? 1 : 0 }

    func make(_ a: RGB, _ b: RGB, speed: UInt8, pace: UInt8) -> Lighting {
        switch self {
        case .off: .off
        case .steady: .steady(a)
        case .spectrum: .spectrum
        case .fastSpectrum: .fastSpectrum(pace: pace)
        case .breathing: .breathing(a)
        case .breathingDual: .breathingDual(a, b)
        case .breathingRandom: .breathingRandom
        case .reactive: .reactive(a, speed: speed)
        }
    }
}

/// Everything the effect menu offers.
enum LightChoice: Hashable {
    case saved(Effect), live(LiveLight.Style)
    var colors: Int {
        switch self {
        case .saved(let e): e.colors
        case .live(let s): s.usesColor ? 1 : 0
        }
    }
}

extension LiveLight.Style {
    var title: String { rawValue.capitalized }
}

extension Lighting {
    var first: RGB? {
        switch self {
        case .steady(let c), .breathing(let c), .breathingDual(let c, _), .reactive(let c, _): c
        default: nil
        }
    }
    var second: RGB? { if case .breathingDual(_, let c) = self { c } else { nil } }
    var speed: UInt8? { if case .reactive(_, let s) = self { s } else { nil } }
    var pace: UInt8? { if case .fastSpectrum(let p) = self { p } else { nil } }
}

extension RGB {
    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        self.init(byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
    /// Spaced so they look distinct through the logo's diffuser.
    static let presets = [RGB.green, RGB(0, 200, 255), RGB(0, 60, 255), RGB(150, 0, 255), RGB(255, 0, 110), RGB(255, 0, 0), RGB(255, 90, 0), RGB(255, 255, 255)]
}
