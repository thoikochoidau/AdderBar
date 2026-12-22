import AdderCore
import SwiftUI

/// The panel under the menu bar icon: only what you change often.
struct MenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(Controller.self) private var controller
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            NoticeBar()
            if model.isReady {
                dpi
                Divider()
                light
            } else {
                ConnectionHelp(compact: true)
            }
            Divider()
            HStack {
                Button("Settings…") { dismiss(); openWindow(id: "settings"); NSApp.activate() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 300)
        .task { await controller.keepFresh() }
    }

    private var header: some View {
        HStack {
            Text("DeathAdder V2 Pro").font(.headline)
            Spacer()
            if let kind = model.kind { Image(systemName: kind.symbol).help(kind.title).accessibilityLabel(kind.title) }
            if let battery = model.battery {
                Label("\(battery.percent)%", systemImage: battery.symbol).monospacedDigit()
            }
        }
        .font(.callout)
    }

    private var dpi: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DPI").foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(model.stages.current)").monospacedDigit().fontWeight(.semibold)
            }
            StageRow(stages: model.stages) { model.setStages(DPIStages(values: model.stages.values, active: $0)) }
            DPISlider(dpi: Binding(
                get: { model.stages.current },
                set: { var v = model.stages.values; v[model.stages.active] = $0; model.setStages(DPIStages(values: v, active: model.stages.active)) }
            ))
        }
    }

    private var light: some View {
        let editor = LightEditor(model: model)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Light").foregroundStyle(.secondary)
                Spacer()
                EffectPicker().labelsHidden().fixedSize()
            }
            if (editor.choice?.colors ?? 0) > 0 {
                Swatches(selected: editor.first) { editor.set(first: $0) }
            }
            if !editor.isOff { BrightnessSlider() }
        }
    }
}

/// Equal-width stage buttons. The system's segmented control outgrows the panel when the numbers get longer.
private struct StageRow: View {
    let stages: DPIStages
    let pick: (Int) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(stages.values.enumerated()), id: \.offset) { i, value in
                let isActive = i == stages.active
                Button { pick(i) } label: {
                    Text(verbatim: "\(value)").monospacedDigit().lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                        .foregroundStyle(isActive ? Color.white : .primary)
                        .background(isActive ? Color.accentColor : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stage \(i + 1), \(value) DPI")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }
}

struct EffectPicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let editor = LightEditor(model: model)
        Picker("Effect", selection: Binding(get: { editor.choice }, set: { if let c = $0 { editor.set(choice: c) } })) {
            if editor.choice == nil { Text("Other").tag(LightChoice?.none) }
            Section("Saved in the mouse") {
                ForEach(Effect.allCases) { Text($0.rawValue).tag(LightChoice?.some(.saved($0))) }
            }
            Section("Played by this app") {
                ForEach(LiveLight.Style.allCases, id: \.self) { Text($0.title).tag(LightChoice?.some(.live($0))) }
            }
        }
    }
}

struct BrightnessSlider: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Image(systemName: "sun.min").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(model.brightness) }, set: { model.setBrightness(Int($0.rounded())) }), in: 0...100)
                .labelsHidden()
                .accessibilityLabel("Brightness")
            Text("\(model.brightness)%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }
}
