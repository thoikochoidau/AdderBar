import Testing
@testable import AdderCore

@Suite struct ReportTests {
    @Test func layoutAndChecksum() {
        let r = Command.setDPIStages(DPIStages(values: [400, 1600], active: 1)), b = r.bytes
        #expect(b.count == 90)
        #expect(Array(b[0..<25]) == [0, 0x3F, 0, 0, 0, 0x26, 4, 6, 1, 2, 2, 1, 1, 0x90, 1, 0x90, 0, 0, 2, 6, 0x40, 6, 0x40, 0, 0])
        #expect(b[88] == b[2..<88].reduce(0, ^) && b[89] == 0)
        #expect(Report(bytes: b) == r)
        #expect(Report(bytes: [1, 2]) == nil)
    }
    @Test func lightingMatchesDocumentedPackets() {
        func args(_ l: Lighting) -> [UInt8] { let r = Command.setLighting(l); return Array(r.args.prefix(Int(r.size))) }
        let red = RGB(255, 0, 0), green = RGB(0, 255, 0)
        #expect(args(.steady(red)) == [1, 4, 1, 0, 0, 1, 255, 0, 0])
        #expect(args(.off) == [1, 4, 0, 0, 0, 0])
        #expect(args(.spectrum) == [1, 4, 3, 0, 0, 0])
        #expect(args(.fastSpectrum(pace: 2)) == [1, 4, 4, 1, 2, 0])
        #expect(args(.fastSpectrum(pace: 0)) == [1, 4, 4, 1, 1, 0])
        #expect(args(.breathing(green)) == [1, 4, 2, 1, 0, 1, 0, 255, 0])
        #expect(args(.breathingDual(green, red)) == [1, 4, 2, 2, 0, 2, 0, 255, 0, 255, 0, 0])
        #expect(args(.breathingRandom) == [1, 4, 2, 0, 0, 0])
        #expect(args(.reactive(red, speed: 9)) == [1, 4, 5, 0, 4, 1, 255, 0, 0])
    }
    @Test func clampsAndScales() {
        #expect(DPIStages.clamp(5) == 100 && DPIStages.clamp(99_999) == 20_000 && DPIStages.clamp(1612) == 1600)
        for good in ["1600", " 1600 ", "1,600", "1.600", "1 600"] { #expect(DPIStages.parse(good) == 1600) }
        for bad in ["", "aa0", "a100", "16,00", "1.5", "-800", "1600 dpi", "99999999999999999999"] { #expect(DPIStages.parse(bad) == nil) }
        #expect(DPIStages(values: [], active: 3) == DPIStages(values: [800], active: 0))
        #expect(DPIStages(values: [400, 800, 1, 2, 3, 4, 5], active: 9).values.count == 5)
        #expect(Command.setBrightness(percent: 100).args[2] == 255 && Command.setBrightness(percent: -4).args[2] == 0)
        #expect(Command.setIdleTime(seconds: 5).args[0...1] == [0, 60])
        for hz in Command.pollingRates { #expect(Command.parsePollingRate(Command.setPollingRate(hz)) == hz) }
    }
}

@Suite struct ButtonTests {
    @Test func knownBlocks() {
        #expect(ButtonAction.mouse(.right).block == [1, 1, 2, 0, 0, 0, 0])
        #expect(ButtonAction.key(.command, 0x2F).block == [2, 2, 8, 0x2F, 0, 0, 0])
        #expect(ButtonAction.dpi(.cycleUp).block == [6, 1, 6, 0, 0, 0, 0])
        #expect(ButtonAction.dpi(.hold(400)).block == [6, 5, 5, 1, 0x90, 1, 0x90])
        #expect(ButtonAction.media(0xE9).block == [0x0A, 2, 0, 0xE9, 0, 0, 0])
        #expect(ButtonAction.disabled.block == [0, 0, 0, 0, 0, 0, 0])
        #expect(ButtonAction.nextProfile.block == [7, 1, 4, 0, 0, 0, 0])
    }
    @Test func roundTrips() {
        let all: [ButtonAction] = [.disabled, .nextProfile, .mouse(.left), .doubleClick(.left), .key([.command, .shift], 4),
            .media(0xCD), .dpi(.next), .dpi(.previous), .dpi(.cycleUp), .dpi(.cycleDown), .dpi(.stage(3)), .dpi(.hold(1200)),
            .macro(id: 0x1234, .times(3)), .macro(id: 7, .whileHeld), .macro(id: 7, .toggle)]
        for a in all { #expect(ButtonAction(block: a.block) == a) }
    }
    @Test func unknownBlocksSurviveUntouched() {
        // Factory forms seen on other Razer mice that don't fit our model must be preserved exactly.
        for b: [UInt8] in [[2, 1, 0, 0x1E, 0, 0, 0], [0x12, 1, 1, 0, 0, 0, 0], [1, 1, 1, 4, 0xE4, 0, 0], [0x0E, 3, 0x68, 0, 0x14, 0, 0], [0, 1, 0, 0, 0, 0, 0], [6, 1, 9, 0, 0, 0, 0], [1, 9, 1, 0, 0, 0, 0]] {
            #expect(ButtonAction(block: b).block == b)
        }
    }
    @Test func rejectsReplyForAnotherButton() {
        let r = Command.setButton(4, .mouse(.back))
        #expect(Command.parseButton(r, slot: 4) == .mouse(.back))
        #expect(Command.parseButton(r, slot: 5) == nil)
    }
}

@Suite struct MacroTests {
    @Test func encodesAndDecodes() throws {
        let m = Macro(id: 1, name: "t", steps: [.keyDown(0xE3), .keyDown(6), .wait(ms: 20), .keyUp(6), .keyUp(0xE3), .wait(ms: 1000), .mouse(1), .mouse(0), .scroll(-1)])
        let data = try m.encoded()
        #expect(data == [1, 0xE3, 1, 6, 0x11, 20, 2, 6, 2, 0xE3, 0x12, 3, 0xE8, 8, 1, 8, 0, 0x0A, 0xFF])
        #expect(Macro.decode(data) == m.steps)
    }
    @Test func neverLeavesKeysStuck() throws {
        let m = Macro(id: 1, name: "t", steps: [.keyDown(0xE3), .keyDown(4), .mouse(1)])
        #expect(try m.encoded() == [1, 0xE3, 1, 4, 8, 1, 2, 4, 2, 0xE3, 8, 0])
    }
    @Test func refusesEmptyAndHuge() {
        #expect(throws: Macro.Problem.empty) { try Macro(id: 1, name: "").encoded() }
        #expect(throws: Macro.Problem.tooLong) { try Macro(id: 1, name: "", steps: Array(repeating: .wait(ms: 1), count: 2000)).encoded() }
    }
    @Test func decodeRejectsTruncatedOrUnknown() {
        #expect(Macro.decode([1]) == nil && Macro.decode([0x12, 1]) == nil && Macro.decode([0x55, 1]) == nil)
        #expect(Macro.decode([]) == [])
    }
    @Test func chunkPacketLayout() {
        let r = Command.setMacroData(0x0102, offset: 64, [9, 8, 7])
        #expect(Array(r.args.prefix(Int(r.size))) == [1, 2, 0, 0, 0, 64, 3, 9, 8, 7])
        #expect(Command.parseMacroSize(Command.setMacroSize(5, 300)) == 300)
    }
}

@Suite struct KeyTests {
    @Test func tableIsConsistent() {
        let usages = Keys.all.map(\.usage), codes = Keys.all.map(\.code)
        #expect(Set(usages).count == usages.count && Set(codes).count == codes.count)
        #expect(Keys.usage(forKeyCode: 0x00) == 0x04 && Keys.usage(forKeyCode: 0x24) == 0x28 && Keys.usage(forKeyCode: 0x7A) == 0x3A)
        #expect(Keys.usage(forKeyCode: 0x37) == 0xE3 && Keys.usage(forKeyCode: 0x3F) == nil)
        // Every letter and digit has to be there, in HID order.
        for (i, ch) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890".enumerated() { #expect(Keys.name(UInt8(4 + i)) == String(ch)) }
        #expect(Keys.name([.command, .shift], 0x21) == "⇧⌘4")
    }
}
