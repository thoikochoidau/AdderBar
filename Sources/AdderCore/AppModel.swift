import Foundation
import Observation

public struct StoredMacro: Codable, Equatable, Identifiable, Sendable {
    public var macro: Macro
    /// The bytes last confirmed on the mouse, or nil if it has never been there.
    public var saved: [UInt8]?
    public var id: UInt16 { macro.id }
    public var isOnMouse: Bool { saved != nil && saved == (try? macro.encoded()) }
    public init(macro: Macro, saved: [UInt8]? = nil) { self.macro = macro; self.saved = saved }
}

/// The app's single source of truth. The mouse holds the real settings; this mirrors them.
@MainActor @Observable
public final class AppModel {
    public enum Status: Equatable, Sendable {
        case noMouse
        case needsInputPermission
        case needsBluetoothPermission
        case connecting(LinkKind)
        case asleep(LinkKind)
        case ready(LinkKind)
    }

    public private(set) var status = Status.noMouse
    public private(set) var battery: Battery?
    public private(set) var stages = DPIStages(values: [800], active: 0)
    /// The effect saved in the mouse. Nil when it's one this app doesn't offer.
    public private(set) var lighting: Lighting?
    /// The effect this app is playing over the saved one, if any.
    public private(set) var liveLight: LiveLight?
    public private(set) var brightness = 0
    public private(set) var sleepSeconds = 300
    public private(set) var pollingRate: Int?
    public private(set) var buttons: [Control: ButtonAction] = [:]
    public private(set) var macros: [StoredMacro] = []
    /// Something the user should know, in plain words.
    public var notice: String?

    public var kind: LinkKind? { if case .ready(let k) = status { k } else { nil } }
    public var isReady: Bool { kind != nil }
    /// A connection is open or being opened, even if the mouse isn't answering right now.
    public var isLinked: Bool {
        switch status {
        case .connecting, .asleep, .ready: true
        case .noMouse, .needsInputPermission, .needsBluetoothPermission: false
        }
    }

    @ObservationIgnored private var link: (any MouseLink)?
    @ObservationIgnored private var jobs: [Job] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var removedMacros: [UInt16] = []
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let isUserAway: @MainActor () -> Bool
    @ObservationIgnored private var show: Task<Void, Never>?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    /// The light is showing something other than the saved effect.
    @ObservationIgnored private var isOverridden = false
    private static let liveLightKey = "liveLight"

    private struct Job {
        let key: String
        let run: (any MouseLink) async throws -> Void
    }
    private struct Library: Codable { var macros: [StoredMacro]; var removed: [UInt16] }

    /// - Parameters:
    ///   - file: where macros are kept on this Mac. Nil keeps them in memory.
    ///   - defaults: where the live effect is remembered. Nil forgets it.
    ///   - isUserAway: true while nobody is using the pointer, so a live effect can rest the battery.
    public init(file: URL? = nil, defaults: UserDefaults? = nil, isUserAway: @escaping @MainActor () -> Bool = { false }) {
        self.file = file
        self.defaults = defaults
        self.isUserAway = isUserAway
        liveLight = defaults?.data(forKey: Self.liveLightKey).flatMap { try? JSONDecoder().decode(LiveLight.self, from: $0) }
        if let file, let data = try? Data(contentsOf: file), let library = try? JSONDecoder().decode(Library.self, from: data) {
            macros = library.macros
            removedMacros = library.removed
        }
    }

    // MARK: Connection

    public func attach(_ new: (any MouseLink)?) {
        stopShow()
        isOverridden = false
        link?.close()
        link = new
        jobs = []
        battery = nil
        guard let new else { status = .noMouse; return }
        status = .connecting(new.kind)
        refresh()
        startShow()
    }

    /// Shows why the mouse can't be used yet, for example a missing permission.
    public func block(_ reason: Status) {
        stopShow()
        isOverridden = false
        link?.close()
        link = nil
        jobs = []
        status = reason
    }

    public func refresh() {
        enqueue("refresh") { [weak self] link in try await self?.readEverything(link) }
    }

    /// Cheap check that keeps the DPI on screen right when it's changed with the mouse's own buttons.
    public func refreshStages() {
        enqueue("refresh.stages") { [weak self] link in
            let stages = try await link.stages()
            self?.apply("stages", link) { $0.stages = stages }
        }
    }

    private func readEverything(_ link: any MouseLink) async throws {
        let stages = try await link.stages()
        apply("stages", link) { $0.stages = stages }
        let battery = try await link.battery()
        apply("battery", link) { $0.battery = battery }
        let lighting = try await link.lighting()
        apply("lighting", link) { $0.lighting = lighting }
        let brightness = try await link.brightness()
        apply("brightness", link) { $0.brightness = brightness }
        let sleep = try await link.sleepSeconds()
        apply("sleep", link) { $0.sleepSeconds = sleep }
        let rate = try await link.pollingRate()
        apply("polling", link) { $0.pollingRate = rate }
        for (control, action) in try await link.buttons() {
            apply("button.\(control.rawValue)", link) { $0.buttons[control] = action }
        }
        guard link === self.link else { return }
        let firstTime = !isReady
        status = .ready(link.kind)
        if firstTime, link.kind.canStoreMacros { enqueue("macros") { [weak self] in try await self?.syncMacros($0) } }
    }

    /// Takes a value read from the mouse, unless the user has changed it in the meantime.
    private func apply(_ key: String, _ from: any MouseLink, _ change: (AppModel) -> Void) {
        guard from === link, !jobs.contains(where: { $0.key == key }) else { return }
        change(self)
    }

    // MARK: Changes

    public func setStages(_ new: DPIStages) {
        guard isReady, new != stages else { return }
        stages = new
        enqueue("stages") { try await $0.set(stages: new) }
    }
    public func setLighting(_ new: Lighting) {
        guard isReady, new != lighting || liveLight != nil else { return }
        remember(nil)
        stopShow()
        lighting = new
        enqueue("lighting") { [weak self] link in
            try await link.set(lighting: new)
            try await self?.endOverride(link)
        }
    }
    public func setBrightness(_ new: Int) {
        guard isReady, new != brightness else { return }
        brightness = min(max(new, 0), 100)
        enqueue("brightness") { [brightness] in try await $0.set(brightness: brightness) }
    }
    public func setSleep(_ new: Int) {
        guard isReady, new != sleepSeconds else { return }
        sleepSeconds = min(max(new, 60), 900)
        enqueue("sleep") { [sleepSeconds] in try await $0.set(sleepSeconds: sleepSeconds) }
    }
    public func setPollingRate(_ new: Int) {
        guard isReady, new != pollingRate, Command.pollingRates.contains(new) else { return }
        pollingRate = new
        enqueue("polling") { try await $0.set(pollingRate: new) }
    }

    @discardableResult
    public func setButton(_ control: Control, _ action: ButtonAction) -> Bool {
        guard isReady, buttons[control] != action else { return false }
        var after = buttons
        after[control] = action
        guard after.values.contains(.mouse(.left)) else {
            notice = "One button has to stay a left click. Give another button Left Click first."
            return false
        }
        buttons = after
        enqueue("button.\(control.rawValue)") { try await $0.set(control, to: action) }
        return true
    }

    /// Puts every button back to its factory job.
    public func resetButtons() {
        for c in Control.allCases where buttons[c]?.block != c.factory.block { setButton(c, c.factory) }
    }

    // MARK: Live light

    public func setLiveLight(_ new: LiveLight) {
        guard isReady, new != liveLight else { return }
        remember(new)
        startShow()
    }

    private func remember(_ new: LiveLight?) {
        liveLight = new
        defaults?.set(new.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.liveLightKey)
    }

    private func startShow() {
        stopShow()
        guard let liveLight, let link else { return }
        show = Task { [weak self] in
            var steps = LightShow(liveLight)
            while !Task.isCancelled, let pause = await self?.play(&steps, link) { try? await Task.sleep(for: pause) }
        }
    }

    private func stopShow() {
        show?.cancel()
        show = nil
        setAwake(false)
    }

    /// Sends the next color. Returns how long to leave it on, or nil when the show is over.
    private func play(_ steps: inout LightShow, _ link: any MouseLink) async -> Duration? {
        guard link === self.link else { return nil }
        if isUserAway() {
            // Dark and silent, so the battery rests and the mouse is free to fall asleep.
            if activity != nil { setAwake(false); try? await link.show(LightShow.black) }
            return .milliseconds(500)
        }
        setAwake(true)
        let started = ContinuousClock.now, step = steps.next()
        isOverridden = true
        let length = Duration.milliseconds(step.milliseconds)
        do {
            // Over Bluetooth the mouse dozes off after a few quiet milliseconds and then answers a third of
            // a second late. Repeating the color during short steps keeps it listening.
            repeat { try await link.show(step.color) }
            while link.kind == .bluetooth && step.milliseconds <= 160 && ContinuousClock.now - started < length && !Task.isCancelled
        } catch {
            guard !Task.isCancelled, link === self.link else { return nil }
            guard [.refused, .unsupported].contains(error as? LinkError) else { return .seconds(2) }
            remember(nil)
            setAwake(false)
            notice = "The mouse didn't accept that effect."
            return nil
        }
        guard !Task.isCancelled else { return nil }
        if case .asleep = status, worker == nil { refresh() }
        return max(length - (ContinuousClock.now - started), .zero)
    }

    /// macOS slows down apps that have no window open, which would make an effect drag.
    private func setAwake(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Playing a light effect")
        } else if !on, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func endOverride(_ link: any MouseLink) async throws {
        guard isOverridden, show == nil else { return }
        try await link.showSavedLighting()
        // A new effect may have started in the meantime.
        if show == nil { isOverridden = false }
    }

    /// Leaves the mouse showing its saved effect and waits for the last changes. Call before quitting.
    public func finish() async {
        stopShow()
        if isOverridden { enqueue("refresh.light") { [weak self] in try await self?.endOverride($0) } }
        await settle()
    }

    // MARK: Macros

    public func newMacro() -> Macro {
        // Ids are ours to choose, but the mouse refuses 0x8000 and up. A random one stays clear of any
        // that Synapse left behind.
        var id: UInt16
        repeat { id = UInt16.random(in: 0x1000...0x1FFF) } while macros.contains { $0.id == id } || removedMacros.contains(id)
        let names = Set(macros.map(\.macro.name))
        let number = (1...).first { !names.contains("Macro \($0)") }!
        return Macro(id: id, name: "Macro \(number)")
    }

    public func saveMacro(_ macro: Macro) {
        if let i = macros.firstIndex(where: { $0.id == macro.id }) { macros[i].macro = macro } else { macros.append(StoredMacro(macro: macro)) }
        persist()
        guard let kind, kind.canStoreMacros, macros.first(where: { $0.id == macro.id })?.isOnMouse == false,
              let data = try? macro.encoded() else { return }
        enqueue("macro.\(macro.id)") { [weak self] in try await self?.upload(macro.id, data, $0) }
    }

    /// False when a button uses the macro and can't be changed right now.
    @discardableResult
    public func deleteMacro(_ id: UInt16) -> Bool {
        let users = buttons.filter { $0.value.macroID == id }.map(\.key)
        if !users.isEmpty {
            guard isReady else {
                notice = "A button still uses this macro. Connect the mouse, then delete it."
                return false
            }
            for c in users { guard setButton(c, c.factory) else { return false } }
        }
        let wasSaved = macros.first { $0.id == id }?.saved != nil
        macros.removeAll { $0.id == id }
        jobs.removeAll { $0.key == "macro.\(id)" }
        if wasSaved { removedMacros.append(id) }
        persist()
        if kind?.canStoreMacros == true { enqueue("macros") { [weak self] in try await self?.syncMacros($0) } }
        return true
    }

    private func upload(_ id: UInt16, _ data: [UInt8], _ link: any MouseLink) async throws {
        try await link.store(macro: id, data: data)
        if let i = macros.firstIndex(where: { $0.id == id }) { macros[i].saved = data; persist() }
    }

    /// Makes the mouse's macro memory match this Mac's list, and picks up macros made elsewhere.
    private func syncMacros(_ link: any MouseLink) async throws {
        var onMouse = Set(try await link.macroIDs())
        for id in removedMacros {
            if onMouse.contains(id) { try await link.delete(macro: id); onMouse.remove(id) }
            removedMacros.removeAll { $0 == id }
        }
        var refusal: LinkError?
        for item in macros {
            guard let data = try? item.macro.encoded() else { continue }
            if onMouse.contains(item.id), try await link.macroData(item.id) == data {
                if let i = macros.firstIndex(where: { $0.id == item.id }) { macros[i].saved = data }
            } else {
                // One macro the mouse won't take shouldn't keep the others off it.
                do { try await upload(item.id, data, link) } catch let error as LinkError where [.refused, .notSaved].contains(error) { refusal = error }
            }
        }
        for id in onMouse.sorted() where !macros.contains(where: { $0.id == id }) && !removedMacros.contains(id) {
            let data = try await link.macroData(id)
            guard let steps = Macro.decode(data), !steps.isEmpty else { continue }
            macros.append(StoredMacro(macro: Macro(id: id, name: "From mouse \(id)", steps: steps), saved: data))
        }
        persist()
        if let refusal { throw refusal }
    }

    private func persist() {
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Library(macros: macros, removed: removedMacros)).write(to: file, options: .atomic)
        } catch {
            notice = "Couldn't save your macro list on this Mac: \(error.localizedDescription)"
        }
    }

    // MARK: Queue

    /// Runs one job at a time. A newer job with the same key replaces one still waiting, so dragging
    /// a slider sends a few values and always ends on the last.
    private func enqueue(_ key: String, _ run: @escaping (any MouseLink) async throws -> Void) {
        guard link != nil else { return }
        jobs.removeAll { $0.key == key }
        jobs.append(Job(key: key, run: run))
        guard worker == nil else { return }
        worker = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            while let self, let link = self.link, !self.jobs.isEmpty {
                let job = self.jobs.removeFirst()
                do { try await job.run(link) } catch { self.failed(job, error as? LinkError ?? .noAnswer, link) }
            }
            self?.worker = nil
        }
    }

    /// Waits until every queued change has been sent. Used by tests and on quit.
    public func settle() async { while let worker { await worker.value } }

    private func failed(_ job: Job, _ error: LinkError, _ from: any MouseLink) {
        guard from === link else { return }
        let wasChange = !job.key.hasPrefix("refresh") && job.key != "macros"
        switch error {
        case .inputPermission: block(.needsInputPermission)
        case .bluetoothPermission: block(.needsBluetoothPermission)
        case .noAnswer, .disconnected:
            jobs = []
            status = .asleep(from.kind)
            if wasChange { notice = "The mouse stopped answering, so the last change wasn't saved." }
        case .refused, .unsupported, .notSaved:
            if job.key.hasPrefix("macro") {
                notice = "The mouse didn't accept a macro. Its macro memory may be full."
            } else if wasChange {
                notice = "The mouse didn't accept that change."
                refresh()
            } else if !isReady {
                status = .asleep(from.kind)
            }
        }
    }
}
