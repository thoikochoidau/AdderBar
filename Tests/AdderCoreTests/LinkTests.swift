import Foundation
import Testing
@testable import AdderCore

@Suite struct LinkTests {
    @Test(arguments: [LinkKind.receiver, .bluetooth]) func readsFactoryState(_ kind: LinkKind) async throws {
        let link = makeLink(kind, FakeMouse())
        #expect(try await link.stages() == DPIStages(values: [400, 800, 1600, 3200, 6400], active: 2))
        #expect(try await link.battery() == Battery(percent: 84, charging: false))
        #expect(try await link.brightness() == 1)
        #expect(try await link.lighting() == .spectrum)
        #expect(try await link.sleepSeconds() == 300)
        #expect(try await link.pollingRate() == (kind == .bluetooth ? nil : 1000))
        let buttons = try await link.buttons()
        #expect(buttons.count == 10)
        for c in Control.allCases { #expect(buttons[c] == c.factory) }
    }

    @Test(arguments: [LinkKind.receiver, .bluetooth]) func everySettingRoundTrips(_ kind: LinkKind) async throws {
        let m = FakeMouse(), link = makeLink(kind, m)
        for s in [DPIStages(values: [100], active: 0), .init(values: [450, 20_000], active: 1), .init(values: [400, 800, 1200, 1600, 2000], active: 4)] {
            try await link.set(stages: s)
        }
        let a = RGB(1, 2, 3), b = RGB(4, 5, 6)
        for l in [Lighting.off, .steady(a), .spectrum, .fastSpectrum(pace: 1), .fastSpectrum(pace: 2), .fastSpectrum(pace: 0x14), .breathing(a), .breathingDual(a, b), .breathingRandom, .reactive(a, speed: 3)] {
            try await link.set(lighting: l)
        }
        for p in 0...100 { try await link.set(brightness: p) }
        for s in [60, 300, 900] { try await link.set(sleepSeconds: s) }
        for c in Control.allCases { try await link.set(c, to: .key([.command, .shift], 0x04)) }
        #expect(m.hypershift.isEmpty, "normal remaps must never touch the second layer")
        #expect(m.blocks.values.allSatisfy { $0 == [2, 2, 10, 4, 0, 0, 0] })
    }

    /// Both links write to the same memory, so what one saves the other has to understand.
    @Test func linksAgree() async throws {
        let m = FakeMouse(), usb = makeLink(.cable, m), bt = makeLink(.bluetooth, m)
        let s = DPIStages(values: [700, 1450, 12_800], active: 1)
        try await usb.set(stages: s); #expect(try await bt.stages() == s)
        try await bt.set(.back, to: .dpi(.hold(400))); #expect(try await usb.buttons()[.back] == .dpi(.hold(400)))
        try await bt.set(lighting: .breathing(.green)); #expect(try await usb.lighting() == .breathing(.green))
    }

    @Test(arguments: [LinkKind.receiver, .bluetooth]) func noticesWritesThatDontStick(_ kind: LinkKind) async throws {
        let m = FakeMouse(), link = makeLink(kind, m)
        m.forgetful = true
        await #expect(throws: LinkError.notSaved) { try await link.set(stages: DPIStages(values: [500], active: 0)) }
        await #expect(throws: LinkError.notSaved) { try await link.set(.back, to: .disabled) }
        await #expect(throws: LinkError.notSaved) { try await link.set(brightness: 77) }
        await #expect(throws: LinkError.notSaved) { try await link.set(lighting: .off) }
    }

    @Test func macrosSpanSeveralPacketsAndCanBeReplaced() async throws {
        let m = FakeMouse(), link = makeLink(.receiver, m)
        for count in [1, 64, 65, 300] {
            let data = (0..<count).map { UInt8($0 & 0xFF) }
            try await link.store(macro: 0x1001, data: data)
            #expect(m.macros[0x1001] == data)
        }
        #expect(try await link.macroIDs() == [0x1001])
        try await link.delete(macro: 0x1001)
        #expect(m.macros.isEmpty)
    }

    @Test func bluetoothFraming() {
        let p = BluetoothReply.packets(id: 0x35, key: [0x0B, 4, 1, 0], payload: [UInt8](repeating: 7, count: 38))
        #expect(p.map(\.count) == [8, 20, 18] && p[0] == [0x35, 38, 0, 0, 0x0B, 4, 1, 0])
        var r = BluetoothReply(id: 0x40)
        r.append([1, 0, 0, 0, 0, 0, 0, 3]) // unsolicited, seen right after connecting
        r.append([0x3F, 1, 0, 0, 0, 0, 0, 2])
        #expect(r.outcome == .incomplete)
        r.append([0x40, 22, 0, 0, 0, 0, 0, 2]); #expect(r.outcome == .incomplete)
        r.append([UInt8](repeating: 1, count: 20)); #expect(r.outcome == .incomplete)
        r.append([2, 2, 9, 9]); #expect(r.outcome == .ok([UInt8](repeating: 1, count: 20) + [2, 2]))
        var no = BluetoothReply(id: 1); no.append([1, 0, 0, 0, 0, 0, 0, 3]); #expect(no.outcome == .refused(3))
    }
}

@MainActor @Suite struct ModelTests {
    func ready(_ kind: LinkKind = .receiver, _ m: FakeMouse = FakeMouse(), file: URL? = nil) async -> (AppModel, FakeMouse) {
        let model = AppModel(file: file)
        model.attach(makeLink(kind, m)); await model.settle()
        return (model, m)
    }
    let steps: [MacroStep] = [.keyDown(4), .wait(ms: 10), .keyUp(4)]

    @Test(arguments: [LinkKind.receiver, .bluetooth]) func connectsAndReads(_ kind: LinkKind) async {
        let (model, _) = await ready(kind)
        #expect(model.status == .ready(kind) && model.stages.current == 1600 && model.battery?.percent == 84 && model.buttons.count == 10)
        #expect(model.notice == nil)
    }
    @Test func draggingSendsFewWritesAndEndsOnTheLast() async {
        let (model, m) = await ready()
        m.log = []
        for b in 2...100 { model.setBrightness(b); if b % 20 == 0 { await Task.yield() } }
        await model.settle()
        #expect(m.brightness == 255 && model.brightness == 100)
        #expect(m.log.filter { $0 == "0f:04" }.count < 10)
    }
    @Test func refusedChangeIsReportedAndRolledBack() async {
        let (model, m) = await ready()
        m.refuseWrites = true
        model.setStages(DPIStages(values: [500], active: 0)); await model.settle()
        #expect(model.notice != nil && model.stages.current == 1600 && model.isReady)
    }
    @Test func sleepingMouseThenWakes() async {
        let (model, m) = await ready()
        m.asleep = true
        model.setBrightness(50); await model.settle()
        #expect(model.status == .asleep(.receiver) && model.notice != nil)
        m.asleep = false
        model.refresh(); await model.settle()
        #expect(model.isReady && model.brightness == 1, "shows what the mouse really has")
    }
    @Test func cannotLoseTheLastLeftClick() async {
        let (model, m) = await ready()
        #expect(!model.setButton(.left, .disabled))
        await model.settle()
        #expect(m.blocks[1] == ButtonAction.mouse(.left).block && model.notice != nil)
        #expect(model.setButton(.right, .mouse(.left)) && model.setButton(.left, .mouse(.right)))
        model.resetButtons(); await model.settle()
        for c in Control.allCases { #expect(m.blocks[c.rawValue] == c.factory.block) }
    }
    @Test func macroIsStoredBoundAndDeleted() async throws {
        let (model, m) = await ready()
        var macro = model.newMacro(); macro.steps = steps
        model.saveMacro(macro); await model.settle()
        #expect(m.macros[macro.id] == [1, 4, 0x11, 10, 2, 4] && model.macros[0].isOnMouse)
        model.setButton(.back, .macro(id: macro.id, .times(1))); await model.settle()
        model.deleteMacro(macro.id); await model.settle()
        #expect(m.macros.isEmpty && model.macros.isEmpty && m.blocks[4] == Control.back.factory.block)
    }
    @Test func macroMadeOnBluetoothWaitsForUSB() async {
        let m = FakeMouse(), (model, _) = await ready(.bluetooth, m)
        var macro = model.newMacro(); macro.steps = steps
        model.saveMacro(macro); await model.settle()
        #expect(m.macros.isEmpty && !model.macros[0].isOnMouse && model.notice == nil)
        model.attach(makeLink(.receiver, m)); await model.settle()
        #expect(m.macros[macro.id] != nil && model.macros[0].isOnMouse)
        model.attach(makeLink(.bluetooth, m)); await model.settle()
        model.deleteMacro(macro.id); await model.settle()
        #expect(m.macros[macro.id] != nil)
        model.attach(makeLink(.receiver, m)); await model.settle()
        #expect(m.macros.isEmpty, "the delete is carried out once USB is back")
    }
    @Test func oneRefusedMacroDoesNotBlockTheRest() async {
        let m = FakeMouse(), (model, _) = await ready(.bluetooth, m)
        model.saveMacro(Macro(id: 0x9000, name: "Bad", steps: steps))
        model.saveMacro(Macro(id: 0x1234, name: "Good", steps: steps)); await model.settle()
        model.attach(makeLink(.receiver, m)); await model.settle()
        #expect(m.macros.keys.sorted() == [0x1234] && model.notice != nil && model.isReady)
        #expect(model.macros.map(\.isOnMouse) == [false, true])
    }
    @Test func importsMacrosAlreadyOnTheMouse() async {
        let m = FakeMouse(); m.macros[0x0102] = [1, 4, 2, 4]
        let (model, _) = await ready(.cable, m)
        #expect(model.macros.count == 1 && model.macros[0].macro.steps == [.keyDown(4), .keyUp(4)] && model.macros[0].isOnMouse)
    }
    @Test func macrosSurviveRelaunch() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "adderbar-test-\(UUID().uuidString)/macros.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let m = FakeMouse(), (model, _) = await ready(.receiver, m, file: file)
        var macro = model.newMacro(); macro.steps = steps; model.saveMacro(macro); await model.settle()
        let again = AppModel(file: file)
        #expect(again.macros == model.macros && again.macros.count == 1)
    }
}
