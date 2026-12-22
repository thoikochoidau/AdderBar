import Foundation
import Testing
@testable import AdderCore

@Suite struct LightShowTests {
    /// The same "random" numbers on every run.
    func steps(_ light: LiveLight, _ count: Int) -> [LightShow.Step] {
        var seed: UInt64 = 42
        var show = LightShow(light) { range in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int((seed >> 33) % UInt64(range.count))
        }
        return (0..<count).map { _ in show.next() }
    }

    @Test(arguments: LiveLight.Style.allCases) func everyStyleKeepsGoing(_ style: LiveLight.Style) {
        for speed in LiveLight.Speed.allCases {
            let run = steps(LiveLight(style, color: RGB(200, 0, 100), speed: speed), 3000)
            #expect(run.allSatisfy { (LightShow.shortest...5000).contains($0.milliseconds) })
            #expect(Set(run.map(\.color)).count >= 3)
        }
        func total(_ s: LiveLight.Speed) -> Int { steps(LiveLight(style, speed: s), 3000).map(\.milliseconds).reduce(0, +) }
        #expect(total(.fast) < total(.normal) && total(.normal) < total(.slow))
    }

    @Test func glitchNeverSettles() {
        let run = steps(LiveLight(.glitch), 5000)
        for (a, b) in zip(run, run.dropFirst()) { #expect(a.color != b.color, "every step has to be a visible change") }
        #expect(run.allSatisfy { $0.milliseconds <= 340 })
        #expect(run.map(\.milliseconds).reduce(0, +) / run.count < 90)
        #expect(Set(run.map(\.color)).isSuperset(of: LightShow.neon + [LightShow.black, LightShow.white]))
    }

    @Test func heartbeatUsesTheChosenColor() {
        #expect(steps(LiveLight(.heartbeat, color: RGB(0, 0, 200)), 50).allSatisfy { $0.color.r == 0 && $0.color.g == 0 && $0.color.b > 0 })
    }
}

@MainActor @Suite struct LiveLightTests {
    final class Away { var isAway = false }

    func ready(_ kind: LinkKind = .bluetooth, _ m: FakeMouse = FakeMouse(), defaults: UserDefaults? = nil, away: Away = Away()) async -> (AppModel, FakeMouse) {
        let model = AppModel(defaults: defaults) { away.isAway }
        model.attach(makeLink(kind, m)); await model.settle()
        return (model, m)
    }
    /// Gives a show time to do something, but no longer than needed.
    func until(_ done: () -> Bool) async -> Bool {
        for _ in 0..<400 { if done() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return done()
    }

    @Test(arguments: [LinkKind.receiver, .bluetooth]) func playsWithoutTouchingTheSavedEffect(_ kind: LinkKind) async {
        let (model, m) = await ready(kind), before = m.effect
        model.setLiveLight(LiveLight(.glitch, speed: .fast))
        #expect(await until { Set(m.stream).count >= 6 })
        #expect(m.savedLightWrites == 0 && m.effect == before && model.lighting == .spectrum)
        await model.finish()
        #expect(m.shown.prefix(1) == m.effect.prefix(1), "quitting puts the saved effect back")
        let count = m.stream.count
        try? await Task.sleep(for: .milliseconds(200))
        #expect(m.stream.count == count)
    }

    @Test(arguments: [LinkKind.receiver, .bluetooth]) func choosingASavedEffectEndsTheShow(_ kind: LinkKind) async {
        let (model, m) = await ready(kind)
        for next in [Lighting.spectrum, .breathing(.green)] { // the first one is already saved
            m.stream = []
            model.setLiveLight(LiveLight(.glitch))
            #expect(await until { m.stream.count >= 3 })
            model.setLighting(next); await model.settle()
            #expect(model.liveLight == nil && model.lighting == next && m.shown == m.effect && m.shown[0] == next.body[0])
            let count = m.stream.count
            try? await Task.sleep(for: .milliseconds(200))
            #expect(m.stream.count == count && model.notice == nil)
        }
    }

    @Test func switchingBackAndForthQuicklyEndsOnTheLastChoice() async {
        let (model, m) = await ready()
        model.setLiveLight(LiveLight(.party)); model.setLighting(.off); model.setLiveLight(LiveLight(.glitch))
        await model.settle(); m.stream = []
        #expect(await until { m.stream.count >= 5 })
        #expect(model.liveLight?.style == .glitch && m.effect[0] == 0)
        model.setLiveLight(LiveLight(.candle)); model.setLighting(.steady(.green)); await model.settle()
        #expect(model.liveLight == nil && m.shown == m.effect && m.shown[0] == 1)
    }

    @Test func restsWhileTheUserIsAway() async {
        let away = Away(), (model, m) = await ready(away: away)
        model.setLiveLight(LiveLight(.glitch))
        #expect(await until { m.stream.count >= 5 })
        away.isAway = true
        // Longer than any single step, so whatever was playing has ended.
        try? await Task.sleep(for: .milliseconds(500))
        #expect(m.stream.last == LightShow.black, "it goes dark")
        m.stream = []
        try? await Task.sleep(for: .milliseconds(700))
        #expect(m.stream.isEmpty, "and then sends nothing at all")
        away.isAway = false
        #expect(await until { m.stream.count >= 5 })
        await model.finish()
    }

    @Test func survivesRelaunchAndReconnect() async {
        let name = "adderbar-test-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let light = LiveLight(.heartbeat, color: RGB(9, 9, 200), speed: .slow)
        let m = FakeMouse(), (first, _) = await ready(.bluetooth, m, defaults: defaults)
        first.setLiveLight(light); await first.finish()
        let (second, _) = await ready(.bluetooth, m, defaults: defaults)
        #expect(second.liveLight == light)
        m.stream = []; #expect(await until { m.stream.count >= 3 })
        second.attach(nil); m.stream = []
        second.attach(makeLink(.bluetooth, m)); await second.settle()
        #expect(await until { m.stream.count >= 3 })
        second.setLighting(.spectrum); await second.settle()
        #expect(AppModel(defaults: defaults).liveLight == nil)
    }

    @Test func keepsTryingWhileTheMouseSleeps() async {
        let (model, m) = await ready()
        model.setLiveLight(LiveLight(.glitch))
        #expect(await until { m.stream.count >= 3 })
        m.asleep = true
        model.refresh(); await model.settle()
        #expect(model.status == .asleep(.bluetooth))
        m.asleep = false; m.stream = []
        #expect(await until { m.stream.count >= 3 && model.isReady })
        #expect(model.liveLight != nil && model.notice == nil)
        await model.finish()
    }

    @Test func aRefusalStopsTheShowAndSaysSo() async {
        let (model, m) = await ready()
        m.refuseShow = true
        model.setLiveLight(LiveLight(.glitch))
        #expect(await until { model.liveLight == nil })
        #expect(model.notice != nil && model.lighting == .spectrum && model.isReady)
    }
}
