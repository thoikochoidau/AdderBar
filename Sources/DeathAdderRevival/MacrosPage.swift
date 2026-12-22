import AdderCore
import SwiftUI

struct MacrosPage: View {
    @Environment(AppModel.self) private var model
    /// Held by the window, so unsaved edits are still here after looking at another page.
    @Binding var draft: Macro?
    @State private var selection: UInt16?
    @State private var deleting: StoredMacro?

    init(draft: Binding<Macro?>) {
        _draft = draft
        _selection = State(initialValue: draft.wrappedValue?.id)
    }

    private var stored: StoredMacro? { model.macros.first { $0.id == draft?.id } }
    private var isChanged: Bool { draft != nil && draft != stored?.macro }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.macros) { m in
                        HStack {
                            Text(m.macro.name)
                            Spacer()
                            if !m.isOnMouse {
                                Image(systemName: "arrow.up.circle").foregroundStyle(.secondary)
                                    .help("Not on the mouse yet").accessibilityLabel("Not on the mouse yet")
                            }
                        }.tag(m.id)
                    }
                    if let draft, stored == nil { Text("\(draft.name) (not saved)").foregroundStyle(.secondary).tag(draft.id) }
                }
                Divider()
                HStack {
                    Button { let m = model.newMacro(); draft = m; selection = m.id } label: { Image(systemName: "plus") }
                        .disabled(isChanged).accessibilityLabel("New macro")
                    Button { deleting = stored; if stored == nil { draft = nil; selection = nil } } label: { Image(systemName: "minus") }
                        .disabled(draft == nil).accessibilityLabel("Delete macro")
                    Spacer()
                }
                .buttonStyle(.borderless).padding(8)
            }
            .frame(minWidth: 150, idealWidth: 170, maxWidth: 230)

            Group {
                if let draft {
                    MacroEditor(
                        macro: Binding(get: { self.draft ?? draft }, set: { self.draft = $0 }),
                        isChanged: isChanged,
                        isOnMouse: stored?.isOnMouse == true,
                        save: { if let d = self.draft { model.saveMacro(d) } },
                        revert: { self.draft = stored?.macro; if stored == nil { selection = nil } }
                    )
                    .id(draft.id)
                } else {
                    ContentUnavailableView {
                        Label("No Macro Selected", systemImage: "keyboard")
                    } description: { Text("A macro plays a series of keys, clicks and pauses from one button. This mouse plays them on 2.4 GHz and the cable, not Bluetooth.") }
                }
            }
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selection) { old, new in
            guard new != draft?.id else { return }
            // Don't throw away edits by clicking another row.
            if isChanged { selection = old; model.notice = "Save or revert this macro first." } else {
                draft = model.macros.first { $0.id == new }?.macro
            }
        }
        .confirmationDialog("Delete “\(deleting?.macro.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { m in
            Button("Delete", role: .destructive) { if model.deleteMacro(m.id) { draft = nil; selection = nil } }
        } message: { _ in Text("Buttons that use it go back to their default.") }
    }
}

private struct MacroEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var macro: Macro
    let isChanged: Bool, isOnMouse: Bool
    let save: () -> Void, revert: () -> Void

    @State private var recorder = KeyRecorder()
    @State private var keepsTiming = false
    @State private var lastEvent: Date?

    private var tooLong: Bool { !macro.steps.isEmpty && (try? macro.encoded()) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name", text: $macro.name).textFieldStyle(.roundedBorder).font(.title3)
            HStack {
                Button { recorder.isRecording ? stop() : record() } label: {
                    Label(recorder.isRecording ? "Stop" : "Record Keys", systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                }
                .tint(recorder.isRecording ? .red : nil)
                Menu("Add") {
                    Button("Pause") { macro.steps.append(.wait(ms: 100)) }
                    Divider()
                    click("Left Click", 1); click("Right Click", 2); click("Middle Click", 4); click("Back", 8); click("Forward", 16)
                    Divider()
                    Button("Scroll Up") { macro.steps.append(.scroll(1)) }
                    Button("Scroll Down") { macro.steps.append(.scroll(-1)) }
                }.fixedSize()
                Spacer()
                Toggle("Keep my timing", isOn: $keepsTiming).disabled(recorder.isRecording)
            }
            List {
                ForEach(Array(macro.steps.enumerated()), id: \.offset) { i, step in
                    StepRow(step: step, change: { macro.steps[i] = $0 }, remove: { macro.steps.remove(at: i) })
                }
                .onMove { macro.steps.move(fromOffsets: $0, toOffset: $1) }
                if macro.steps.isEmpty {
                    Text(recorder.isRecording ? "Type the keys now…" : "Record some keys, or add steps from the menu.").foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            HStack {
                Text(status).font(.callout).foregroundStyle(tooLong ? .red : .secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Revert", action: revert).disabled(!isChanged)
                Button("Save") { stop(); save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isChanged || macro.steps.isEmpty || tooLong || macro.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .onDisappear { recorder.stop() }
    }

    private var status: String {
        if tooLong { return "Too long for the mouse. Remove some steps." }
        if isChanged { return "Not saved" }
        if isOnMouse { return model.kind?.playsMacros == false ? "Saved on the mouse. It plays on 2.4 GHz and the cable, not Bluetooth." : "Saved on the mouse" }
        return model.kind?.canStoreMacros == true ? "Not on the mouse yet" : "Saved on this Mac. It's copied to the mouse next time you use 2.4 GHz or the cable."
    }

    private func click(_ name: String, _ mask: UInt8) -> some View {
        Button(name) { macro.steps += [.mouse(mask), .wait(ms: 20), .mouse(0)] }
    }

    private func record() {
        lastEvent = nil
        recorder.start { event in
            let now = Date()
            if let last = lastEvent {
                macro.steps.append(.wait(ms: keepsTiming ? min(max(Int(now.timeIntervalSince(last) * 1000), 1), 60_000) : 10))
            }
            lastEvent = now
            switch event {
            case .down(let k, _): macro.steps.append(.keyDown(k))
            case .up(let k): macro.steps.append(.keyUp(k))
            }
        }
    }

    /// Adds any key releases that were missed, so what you see is what gets saved.
    private func stop() {
        guard recorder.isRecording else { return }
        recorder.stop()
        macro.steps = macro.safeSteps
    }
}

private struct StepRow: View {
    let step: MacroStep
    let change: (MacroStep) -> Void
    let remove: () -> Void

    var body: some View {
        HStack {
            switch step {
            case .keyDown(let k): Label("Press \(Keys.name(k))", systemImage: "arrow.down")
            case .keyUp(let k): Label("Release \(Keys.name(k))", systemImage: "arrow.up")
            case .mouse(0): Label("Release mouse button", systemImage: "arrow.up")
            case .mouse(let m): Label("Hold \(buttons(m))", systemImage: "arrow.down")
            case .scroll(let n): Label(n > 0 ? "Scroll up" : "Scroll down", systemImage: "arrow.up.arrow.down")
            case .wait(let ms):
                Label("Wait", systemImage: "clock")
                TextField("ms", value: Binding(get: { ms }, set: { change(.wait(ms: min(max($0, 0), 65_535))) }), format: .number.grouping(.never))
                    .labelsHidden().multilineTextAlignment(.trailing).frame(width: 64).textFieldStyle(.roundedBorder)
                Text("ms").foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: remove) { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Remove step")
        }
    }

    private func buttons(_ mask: UInt8) -> String {
        let names = ["left", "right", "middle", "back", "forward"]
        return names.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element).joined(separator: " + ") + " button"
    }
}
