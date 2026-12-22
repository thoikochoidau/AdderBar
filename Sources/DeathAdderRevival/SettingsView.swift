import AdderCore
import ServiceManagement
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case dpi = "DPI", buttons = "Buttons", macros = "Macros", light = "Light", general = "General", about = "About"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .dpi: "scope"
        case .buttons: "computermouse"
        case .macros: "keyboard"
        case .light: "lightbulb"
        case .general: "gearshape"
        case .about: "info.circle"
        }
    }
    /// Macros can be written without the mouse, and the credits never need it.
    var needsMouse: Bool { ![.macros, .about, .general].contains(self) }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Controller.self) private var controller
    @State private var page: Page? = .dpi
    @State private var macroDraft: Macro?

    private var blocked: Bool { model.status == .needsInputPermission || model.status == .needsBluetoothPermission }

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { Label($0.rawValue, systemImage: $0.symbol) }
                .navigationSplitViewColumnWidth(170)
                .safeAreaInset(edge: .bottom) { ConnectionBadge() }
        } detail: {
            Group {
                if let page, page.needsMouse && !model.isReady || blocked && page != .about {
                    ConnectionHelp()
                } else {
                    switch page ?? .dpi {
                    case .dpi: DPIPage()
                    case .buttons: ButtonsPage(openMacros: { page = .macros })
                    case .macros: MacrosPage(draft: $macroDraft)
                    case .light: LightPage()
                    case .general: GeneralPage()
                    case .about: AboutPage()
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { if model.notice != nil { NoticeBar().padding(12) } }
            // Without a width to wrap at, macOS measures the text at almost no width, decides the page must be
            // very tall, and pushes everything out of the window.
            .frame(minWidth: 480)
            .navigationTitle((page ?? .dpi).rawValue)
        }
        .frame(minWidth: 680, minHeight: 460)
        .task { await controller.keepFresh() }
        // A menu bar app has no Dock icon or Edit menu; show them while its window is open.
        .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate() }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }
}

private struct ConnectionBadge: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            if let kind = model.kind {
                Label(kind.title, systemImage: kind.symbol)
                Spacer()
                if let b = model.battery { Text("\(b.percent)%").monospacedDigit() }
            } else {
                Label("Not connected", systemImage: "computermouse")
                Spacer()
            }
        }
        .font(.callout).foregroundStyle(.secondary).padding(12)
    }
}

// MARK: DPI

struct DPIPage: View {
    @Environment(AppModel.self) private var model

    private func update(_ change: (inout [Int], inout Int) -> Void) {
        var values = model.stages.values, active = model.stages.active
        change(&values, &active)
        model.setStages(DPIStages(values: values, active: active))
    }

    var body: some View {
        Form {
            Section {
                ForEach(Array(model.stages.values.enumerated()), id: \.offset) { i, value in
                    HStack(spacing: 12) {
                        Button { update { $1 = i } } label: {
                            Image(systemName: model.stages.active == i ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(model.stages.active == i ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Use stage \(i + 1)")
                        Text("Stage \(i + 1)").frame(width: 56, alignment: .leading)
                        DPISlider(dpi: Binding(get: { value }, set: { new in update { v, _ in v[i] = new } }))
                        DPIField(value: value) { new in update { v, _ in v[i] = new } }
                        Button { update { v, a in v.remove(at: i); if a > i || a == v.count { a -= 1 } } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).disabled(model.stages.values.count == 1).accessibilityLabel("Remove stage \(i + 1)")
                    }
                }
                if model.stages.values.count < DPIStages.maxCount {
                    Button("Add Stage") { update { v, _ in v.append(min(v.last! * 2, DPIStages.range.upperBound)) } }
                }
            } header: { Text("Stages") } footer: {
                Text("The two buttons behind the wheel step through these. Saved in the mouse, so they work on any computer.")
            }
            Section("Polling rate") {
                if let rate = model.pollingRate {
                    Picker("Reports per second", selection: Binding(get: { rate }, set: { model.setPollingRate($0) })) {
                        ForEach(Command.pollingRates, id: \.self) { Text(verbatim: "\($0) Hz").tag($0) }
                    }.pickerStyle(.segmented)
                } else {
                    Text("Bluetooth sets its own rate. Switch to 2.4 GHz or the cable to change it.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Sends the number only when you're done typing, not on every digit.
private struct DPIField: View {
    let value: Int
    let commit: (Int) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("DPI", text: $text)
            .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 72)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit(finish)
            .onChange(of: focused) { if !focused { finish() } }
            .onChange(of: value, initial: true) { if !focused { text = "\(value)" } }
    }
    private func finish() {
        // Anything that isn't plainly a number is a typing slip; guessing could leave the mouse crawling.
        if let typed = DPIStages.parse(text) {
            let clean = DPIStages.clamp(typed)
            if clean != value { commit(clean) }
            text = "\(clean)"
        } else { text = "\(value)" }
    }
}

// MARK: Buttons

struct ButtonsPage: View {
    @Environment(AppModel.self) private var model
    let openMacros: () -> Void
    @State private var recording: Control?

    private let groups: [(String, [Control])] = [
        ("Main", [.left, .right, .wheel, .scrollUp, .scrollDown]),
        ("Side", [.forward, .back]),
        ("DPI and profile", [.dpiUp, .dpiDown, .underneath]),
    ]

    private var hasSilentMacro: Bool { model.kind?.playsMacros == false && model.buttons.values.contains { $0.macroID != nil } }

    var body: some View {
        Form {
            ForEach(groups, id: \.0) { name, controls in
                Section(name) {
                    ForEach(controls) { c in
                        LabeledContent(c.title) {
                            ActionMenu(control: c, recordShortcut: { recording = c }, openMacros: openMacros)
                        }
                    }
                }
            }
            Section {
                Button("Reset All Buttons") { model.resetButtons() }
                    .disabled(Control.allCases.allSatisfy { model.buttons[$0]?.block == $0.factory.block })
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Buttons are saved in the mouse and keep working when this app isn't running.")
                    if hasSilentMacro {
                        Label {
                            Text("This mouse doesn't play macros over Bluetooth. Buttons set to one do nothing until you use 2.4 GHz or the cable.")
                        } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $recording) { c in
            ShortcutSheet(title: c.title) { m, k in model.setButton(c, .key(m, k)) }
        }
    }
}

private struct ActionMenu: View {
    @Environment(AppModel.self) private var model
    let control: Control
    let recordShortcut: () -> Void
    let openMacros: () -> Void

    private func item(_ title: String, _ action: ButtonAction) -> some View {
        Button { model.setButton(control, action) } label: {
            if model.buttons[control] == action { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    var body: some View {
        let current = model.buttons[control]
        Menu(current?.title(model.macros) ?? "…") {
            item("Default (\(control.factory.title(model.macros)))", control.factory)
            Divider()
            Menu("Mouse") {
                ForEach(MouseButton.allCases, id: \.self) { item($0.title, .mouse($0)) }
                item("Double-Click", .doubleClick(.left))
            }
            Menu("Keyboard") {
                Button("Record Shortcut…", action: recordShortcut)
                Divider()
                ForEach(CommonShortcut.all, id: \.0) { name, m, k in item("\(name)  \(Keys.name(m, k))", .key(m, k)) }
            }
            Menu("Media") { ForEach(Media.all, id: \.1) { item($0.0, .media($0.1)) } }
            Menu("DPI") {
                item("Next Stage", .dpi(.next))
                item("Previous Stage", .dpi(.previous))
                item("Cycle Through Stages", .dpi(.cycleUp))
                Menu("While Held") { ForEach([200, 400, 800, 1600, 3200], id: \.self) { item("\($0) DPI", .dpi(.hold($0))) } }
            }
            Menu("Macro") {
                Text("Plays on 2.4 GHz and the cable, not Bluetooth")
                Divider()
                ForEach(model.macros) { m in
                    Menu(m.macro.name) {
                        if m.saved != nil {
                            item("Play Once", .macro(id: m.id, .times(1)))
                            item("Play 3 Times", .macro(id: m.id, .times(3)))
                            item("Repeat While Held", .macro(id: m.id, .whileHeld))
                            item("Press to Start and Stop", .macro(id: m.id, .toggle))
                        } else {
                            Text("Not on the mouse yet. Connect with 2.4 GHz or the cable first.")
                        }
                    }
                }
                Divider()
                Button("Edit Macros…", action: openMacros)
            }
            Divider()
            item("Do Nothing", .disabled)
        }
        .fixedSize()
        .accessibilityLabel(control.title)
        .accessibilityValue(current?.title(model.macros) ?? "")
    }
}

// MARK: Light

struct LightPage: View {
    @Environment(AppModel.self) private var model
    private let flashing = "It flashes quickly, which can bother people sensitive to flashing light."

    var body: some View {
        let editor = LightEditor(model: model)
        Form {
            Section {
                EffectPicker()
                if let choice = editor.choice, choice.colors > 0 {
                    LabeledContent("Color") {
                        HStack {
                            Swatches(selected: editor.first) { editor.set(first: $0) }
                            ColorPicker("Custom", selection: Binding(get: { editor.first.color }, set: { editor.set(first: RGB($0)) }), supportsOpacity: false).labelsHidden()
                        }
                    }
                    if choice.colors == 2 {
                        LabeledContent("Second color") {
                            HStack {
                                Swatches(selected: editor.second) { editor.set(second: $0) }
                                ColorPicker("Custom", selection: Binding(get: { editor.second.color }, set: { editor.set(second: RGB($0)) }), supportsOpacity: false).labelsHidden()
                            }
                        }
                    }
                }
                if editor.choice == .saved(.reactive) {
                    Picker("Fade", selection: Binding(get: { editor.speed }, set: { editor.set(speed: $0) })) {
                        Text("Shortest").tag(UInt8(1)); Text("Short").tag(UInt8(2)); Text("Long").tag(UInt8(3)); Text("Longest").tag(UInt8(4))
                    }.pickerStyle(.segmented)
                }
                if editor.choice == .saved(.fastSpectrum) {
                    Picker("Speed", selection: Binding(get: { editor.pace }, set: { editor.set(pace: $0) })) {
                        Text("Fast").tag(UInt8(0x14)); Text("Faster").tag(UInt8(4)); Text("Ultrafast").tag(UInt8(2)); Text("Maximum").tag(UInt8(1))
                    }.pickerStyle(.segmented)
                }
                if model.liveLight != nil {
                    Picker("Speed", selection: Binding(get: { editor.liveSpeed }, set: { editor.set(liveSpeed: $0) })) {
                        ForEach(LiveLight.Speed.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                }
            } header: { Text("Logo light") } footer: {
                if let live = model.liveLight {
                    Text("This app plays the effect, so it runs while the app is open and uses more battery. It rests after a minute without the pointer moving." + (live.style.flashes ? " " + flashing : ""))
                } else if editor.choice == .saved(.fastSpectrum) {
                    Text("The mouse plays this by itself, even when this app isn't running. " + flashing)
                }
            }
            if !editor.isOff {
                Section { BrightnessSlider() } header: { Text("Brightness") } footer: {
                    if model.liveLight != nil || editor.choice == .saved(.fastSpectrum), model.brightness < 15 { Text("The light is turned down very low, so this effect is hard to see.") }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: General

struct GeneralPage: View {
    @Environment(AppModel.self) private var model
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    private var sleepChoices: [Int] { Array(Set([60, 120, 180, 300, 600, 900, model.sleepSeconds])).sorted() }

    var body: some View {
        Form {
            Section("Mouse") {
                if model.isReady {
                    if let b = model.battery {
                        LabeledContent("Battery") { Label("\(b.percent)%" + (b.charging ? ", charging" : ""), systemImage: b.symbol) }
                    }
                    Picker("Sleep after", selection: Binding(get: { model.sleepSeconds }, set: { model.setSleep($0) })) {
                        ForEach(sleepChoices, id: \.self) { s in
                            Text(s % 60 == 0 ? (s == 60 ? "1 minute" : "\(s / 60) minutes") : "\(s) seconds").tag(s)
                        }
                    }
                } else { Text("Not connected").foregroundStyle(.secondary) }
            }
            Section("App") {
                Toggle("Open at login", isOn: $opensAtLogin).onChange(of: opensAtLogin) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {
                        model.notice = "macOS didn't allow that change: \(error.localizedDescription)"
                        opensAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: About

struct AboutPage: View {
    private let thanks: [(String, String, String)] = [
        ("OpenRazer", "USB commands for DPI, light and power", "https://github.com/openrazer/openrazer"),
        ("razerqdhid by geezmolycos", "Button and macro format", "https://github.com/geezmolycos/razerqdhid"),
        ("OpenSnek by gh123man", "Bluetooth protocol notes", "https://github.com/gh123man/OpenSnek"),
    ]
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(appName).font(.title.weight(.semibold)).multilineTextAlignment(.center)
                    Text("Version \(version)").foregroundStyle(.secondary)
                }
                VStack(spacing: 4) {
                    Text("Made by yung bae").font(.headline)
                    Text("Built with Claude (Opus 5.6) by Anthropic")
                }
                VStack(spacing: 8) {
                    Text("With thanks to").foregroundStyle(.secondary)
                    ForEach(thanks, id: \.0) { name, what, url in
                        VStack(spacing: 1) {
                            Link(name, destination: URL(string: url)!)
                            Text(what).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("This is an unofficial, independent project. It isn't made, endorsed or supported by Razer. Razer and DeathAdder are trademarks of Razer Inc.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
            .padding(28).frame(maxWidth: .infinity)
        }
    }
}
