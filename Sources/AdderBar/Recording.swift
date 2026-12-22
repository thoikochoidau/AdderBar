import AdderCore
import AppKit
import SwiftUI

/// Reads keys typed into this app's own window. Other apps' typing is never visible to it.
@MainActor @Observable
final class KeyRecorder {
    enum Event { case down(UInt8, Modifiers), up(UInt8) }
    private(set) var isRecording = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var heldModifiers: Set<UInt16> = []

    /// While recording, keys are swallowed so ⌘W records instead of closing the window.
    func start(_ handle: @escaping (Event) -> Void) {
        stop()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, let usage = Keys.usage(forKeyCode: event.keyCode) else { return nil }
            switch event.type {
            case .keyDown: if !event.isARepeat { handle(.down(usage, Self.modifiers(event))) }
            case .keyUp: handle(.up(usage))
            default:
                if event.keyCode == 0x39 { break } // Caps Lock reports a state, not a press and release
                if self.heldModifiers.remove(event.keyCode) != nil { handle(.up(usage)) } else {
                    self.heldModifiers.insert(event.keyCode)
                    handle(.down(usage, Self.modifiers(event)))
                }
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        heldModifiers = []
        isRecording = false
    }

    private static func modifiers(_ e: NSEvent) -> Modifiers {
        var m: Modifiers = []
        if e.modifierFlags.contains(.control) { m.insert(.control) }
        if e.modifierFlags.contains(.shift) { m.insert(.shift) }
        if e.modifierFlags.contains(.option) { m.insert(.option) }
        if e.modifierFlags.contains(.command) { m.insert(.command) }
        return m
    }
}

struct ShortcutSheet: View {
    let title: String
    let save: (Modifiers, UInt8) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = KeyRecorder()
    @State private var result: (Modifiers, UInt8)?

    var body: some View {
        VStack(spacing: 16) {
            Text("Shortcut for \(title)").font(.headline)
            Text(result.map { Keys.name($0.0, $0.1) } ?? "Press the keys…")
                .font(.title2.monospaced()).foregroundStyle(result == nil ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save") { if let result { save(result.0, result.1) }; dismiss() }
                    .buttonStyle(.borderedProminent).disabled(result == nil)
            }
        }
        .padding(20).frame(width: 340)
        .onAppear {
            recorder.start { if case .down(let k, let m) = $0, k < 0xE0 { result = (m, k) } }
        }
        .onDisappear { recorder.stop() }
    }
}
