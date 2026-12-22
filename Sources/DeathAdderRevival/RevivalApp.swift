import AdderCore
import SwiftUI

/// The name people see. Packaging/Info.plist and build.sh have it too.
let appName = "macOS Razer DeathAdder Revival"

@main
struct RevivalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView().environment(delegate.controller).environment(delegate.controller.model)
        } label: {
            MenuBarIcon().environment(delegate.controller).environment(delegate.controller.model)
        }
        .menuBarExtraStyle(.window)

        Window(appName, id: "settings") {
            SettingsView().environment(delegate.controller).environment(delegate.controller.model)
        }
        .defaultSize(width: 760, height: 540)
        .windowResizability(.contentMinSize)
    }
}

/// The icon is the only view that always exists, so it's the one that opens the window.
private struct MenuBarIcon: View {
    @Environment(AppModel.self) private var model
    @Environment(Controller.self) private var controller
    @Environment(\.openWindow) private var openWindow

    private var isBlocked: Bool { model.status == .needsInputPermission || model.status == .needsBluetoothPermission }

    var body: some View {
        Image(systemName: model.isReady ? "computermouse.fill" : "computermouse")
            .accessibilityLabel(appName)
            .onChange(of: isBlocked, initial: true) { _, blocked in if blocked, !controller.hasConnected { showWindow() } }
            .onChange(of: controller.windowRequests) { showWindow() }
    }

    private func showWindow() { openWindow(id: "settings"); NSApp.activate() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let controller = Controller()

    func applicationDidFinishLaunching(_ notification: Notification) { controller.start() }

    /// Opening the app again shows its window, in case the menu bar is too full to show the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller.windowRequests += 1
        return false
    }

    /// Lets a change made a moment ago reach the mouse before the app goes away.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            let done = Task { await controller.model.finish() }
            let limit = Task { try? await Task.sleep(for: .seconds(2)); sender.reply(toApplicationShouldTerminate: true) }
            await done.value
            limit.cancel()
        }
        return .terminateLater
    }
}

/// Connects whatever mouse is present to the model.
@MainActor @Observable
final class Controller {
    let model: AppModel
    var windowRequests = 0
    @ObservationIgnored private let finder = MouseFinder()
    @ObservationIgnored private var current: MouseFinder.Found?
    @ObservationIgnored private var asked = false
    /// Once the mouse has worked, a Bluetooth mouse going to sleep with the receiver plugged in looks like
    /// a move to 2.4 GHz. That's no reason to pop up and ask for permission.
    @ObservationIgnored private(set) var hasConnected = false
    @ObservationIgnored private var permissionWatch: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// - Parameter model: a stand-in for previews; the app uses the real one.
    init(model: AppModel? = nil) {
        self.model = model ?? AppModel(
            // The folder keeps the app's first name, so macros saved by older versions stay.
            file: URL.applicationSupportDirectory.appending(path: "AdderBar/macros.json"),
            defaults: .standard,
            isUserAway: Self.isPointerIdle
        )
    }

    /// No movement, click or scroll for a minute. Asking macOS for this needs no permission.
    private static func isPointerIdle() -> Bool {
        [CGEventType.mouseMoved, .leftMouseDragged, .leftMouseDown, .scrollWheel].allSatisfy {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) > 60
        }
    }

    func start() {
        finder.onChange = { [weak self] in self?.connectWhenSettled() }
        connectWhenSettled()
    }

    /// macOS announces connections one by one. Choosing before the list is complete could pick the idle
    /// receiver, and ask for its permission, while the mouse is on Bluetooth.
    private func connectWhenSettled() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.connect() }
        }
    }

    func connect() {
        let best = finder.best
        if best == current, best == nil || model.isLinked { return }
        current = best
        if model.isLinked { hasConnected = true }
        guard let best else { return model.attach(nil) }
        if best.kind != .bluetooth, !MouseFinder.inputPermission { return waitForPermission() }
        do { model.attach(try MouseFinder.open(best)) } catch {
            if error as? LinkError == .inputPermission { waitForPermission() } else { model.attach(nil); current = nil }
        }
    }

    private func waitForPermission() {
        model.block(.needsInputPermission)
        if !asked, !hasConnected { asked = true; MouseFinder.requestInputPermission() }
        guard permissionWatch == nil else { return }
        permissionWatch = Task { [weak self] in
            while let self, self.model.status == .needsInputPermission, !MouseFinder.inputPermission {
                try? await Task.sleep(for: .seconds(2))
            }
            self?.permissionWatch = nil
            self?.connect()
        }
    }

    /// Runs only while a view is on screen; the app does nothing in the background.
    func keepFresh() async {
        if model.isReady { model.refresh() }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            switch model.status {
            case .ready: model.refreshStages()
            case .asleep: model.refresh()
            case .needsBluetoothPermission, .noMouse: connect()
            case .needsInputPermission, .connecting: break
            }
        }
    }
}

enum SystemSettings {
    static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
