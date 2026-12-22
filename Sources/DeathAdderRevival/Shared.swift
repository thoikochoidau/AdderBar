import AdderCore
import SwiftUI

/// A DPI slider where each step feels the same size, from 100 all the way to 20,000.
struct DPISlider: View {
    @Binding var dpi: Int
    private static let low = Double(DPIStages.range.lowerBound), high = Double(DPIStages.range.upperBound)

    var body: some View {
        Slider(value: Binding(
            get: { log(Double(dpi) / Self.low) / log(Self.high / Self.low) },
            set: { dpi = DPIStages.clamp(Int(Self.low * pow(Self.high / Self.low, $0))) }
        ))
        .labelsHidden()
        .accessibilityLabel("DPI")
        .accessibilityValue("\(dpi)")
    }
}

/// Explains why there's nothing to adjust, and how to fix it.
struct ConnectionHelp: View {
    @Environment(AppModel.self) private var model
    @Environment(Controller.self) private var controller
    var compact = false

    private var text: (title: String, detail: String, symbol: String) {
        switch model.status {
        case .noMouse:
            ("No Mouse Found", "Plug in the receiver or the cable, or connect the mouse in Bluetooth settings.", "computermouse")
        case .needsInputPermission:
            ("Allow Input Monitoring", "macOS asks for this before any app may change a mouse's settings. Turn on \(appName) in the list. It only sends settings and never records what you type or click.", "lock.shield")
        case .needsBluetoothPermission:
            ("Allow Bluetooth", "Turn on \(appName) in the Bluetooth list to change settings over Bluetooth.", "lock.shield")
        case .connecting(let k):
            ("Connecting…", "Reading your settings over \(k.title).", k.symbol)
        case .asleep:
            ("Mouse Not Answering", "Move or click it to wake it up. If it's on, check the switch underneath.", "moon.zzz")
        case .ready: ("", "", "computermouse")
        }
    }

    var body: some View {
        VStack(spacing: compact ? 6 : 10) {
            Image(systemName: text.symbol).font(.system(size: compact ? 24 : 38)).foregroundStyle(.secondary)
            Text(text.title).font(compact ? .headline : .title2.weight(.semibold))
            Text(text.detail).font(compact ? .callout : .body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if model.status == .needsInputPermission {
                Button("Open System Settings") {
                    MouseFinder.requestInputPermission()
                    SystemSettings.open("Privacy_ListenEvent")
                }.buttonStyle(.borderedProminent)
            } else if model.status == .needsBluetoothPermission {
                Button("Open System Settings") { SystemSettings.open("Privacy_Bluetooth") }.buttonStyle(.borderedProminent)
            }
        }
        .padding(compact ? 12 : 24)
        .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity)
    }
}

struct NoticeBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let notice = model.notice {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(notice).font(.callout)
                Spacer(minLength: 4)
                Button { model.notice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Dismiss")
            }
            .padding(10)
            .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
        }
    }
}

struct Swatches: View {
    let selected: RGB?
    let pick: (RGB) -> Void
    var body: some View {
        HStack(spacing: 8) {
            ForEach(RGB.presets, id: \.self) { c in
                Button { pick(c) } label: {
                    Circle().fill(c.color).frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                        .padding(3)
                        .overlay(Circle().strokeBorder(c == selected ? Color.accentColor : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: "Color %02X%02X%02X", c.r, c.g, c.b))
            }
        }
    }
}

/// Changes one part of the light while keeping the rest, and remembers colours between effects.
@MainActor struct LightEditor {
    let model: AppModel
    var choice: LightChoice? {
        if let live = model.liveLight { return .live(live.style) }
        return model.lighting.map { .saved(Effect($0)) }
    }
    var isOff: Bool { choice == .saved(.off) }
    var first: RGB { (model.liveLight.map { $0.style.usesColor ? $0.color : nil } ?? model.lighting?.first) ?? LightEditor.lastFirst }
    var second: RGB { model.lighting?.second ?? LightEditor.lastSecond }
    var speed: UInt8 { model.lighting?.speed ?? 2 }
    var pace: UInt8 { model.lighting?.pace ?? LightEditor.lastPace }
    var liveSpeed: LiveLight.Speed { model.liveLight?.speed ?? LightEditor.lastLiveSpeed }
    private static var lastFirst = RGB.green, lastSecond = RGB(0, 60, 255), lastLiveSpeed = LiveLight.Speed.normal, lastPace: UInt8 = 2

    func set(choice: LightChoice? = nil, first: RGB? = nil, second: RGB? = nil, speed: UInt8? = nil, pace: UInt8? = nil, liveSpeed: LiveLight.Speed? = nil) {
        guard let target = choice ?? self.choice else { return }
        Self.lastFirst = first ?? self.first
        Self.lastSecond = second ?? self.second
        Self.lastLiveSpeed = liveSpeed ?? self.liveSpeed
        Self.lastPace = pace ?? self.pace
        switch target {
        case .saved(let effect): model.setLighting(effect.make(Self.lastFirst, Self.lastSecond, speed: speed ?? self.speed, pace: Self.lastPace))
        case .live(let style): model.setLiveLight(LiveLight(style, color: Self.lastFirst, speed: Self.lastLiveSpeed))
        }
    }
}
