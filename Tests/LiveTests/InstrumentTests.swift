import Foundation
import MorphoCamera
import MorphoRender
import TestLives
import Testing
import simd
@testable import MorphoCore
@testable import MorphoLive

/// What the panel and Research are made of, without a window.
@Suite struct InstrumentTests {
    // MARK: What is seen

    @Test func nothingIsShownUntilItIsAskedForAndHidesAtOnce() {
        var instruments = Instruments()
        #expect(!instruments.isAnythingShown)
        instruments.toggleAll()
        #expect(instruments.showsPanel && !instruments.showsResearch)
        instruments.toggleResearch()
        #expect(instruments.showsPanel && instruments.showsResearch)
        instruments.toggleAll()
        #expect(!instruments.isAnythingShown)
        instruments.toggleAll()
        #expect(instruments.showsPanel && instruments.showsResearch)
        instruments.toggleAll()
        // R alone, and then H brings the panel, not nothing.
        instruments.toggleResearch()
        #expect(!instruments.showsPanel && instruments.showsResearch)
        instruments.toggleResearch()
        #expect(!instruments.isAnythingShown)
        instruments.toggleAll()
        #expect(instruments.showsPanel && !instruments.showsResearch)
    }

    // MARK: Dials

    /// Whatever its velocity, a life has come equally far when its oldest tissue withers.
    @Test func aSlowLifeWithersSlowly() throws {
        let usual = SimConfig.forNewLives, slow = ["growth": 0.1].config, other = ["torsion": 0.2].config
        #expect(other.succession == usual.succession)
        let before = try #require(usual.succession), after = try #require(slow.succession)
        for time in [\Succession.span, \.notice, \.foresight] { #expect(abs(after[keyPath: time] * 0.1 - before[keyPath: time] * usual.growthVelocity) < 1e-9) }
        #expect(try abs(#require(after.dusk) * 0.1 - #require(before.dusk) * usual.growthVelocity) < 1e-9)
        #expect(after.leaders == before.leaders && after.girth == before.girth)
    }

    private var dials: [any Dial] { LookDial.all + LifeDial.all + [SpeedDial.life, .camera] }

    @Test func nothingTurnedIsExactlyWhatItIsWithoutDials() {
        #expect(DialPositions().look == LookConfig() && DialPositions().config == SimConfig.forNewLives)
        for dial in dials {
            #expect(dial.range.contains(dial.usual) && dial.value(at: dial.place(of: dial.usual)) == dial.usual, "\(dial.id)")
            #expect(!dial.title.isEmpty && !dial.help.isEmpty && !dial.text(dial.usual).isEmpty)
            #expect(dial.sound(.nan) == dial.usual && dial.sound(1e9) == dial.range.upperBound && dial.sound(-1e9) == dial.range.lowerBound)
            for value in [dial.range.lowerBound, dial.range.upperBound] { #expect(abs(dial.value(at: dial.place(of: value)) - value) < 1e-9) }
            var positions = DialPositions()
            positions.set(dial.range.upperBound, for: dial)
            #expect(positions.value(of: dial) == dial.range.upperBound)
            positions.set(dial.usual, for: dial)
            #expect(positions.isEmpty)
        }
        #expect(Set(dials.map(\.id)).count == dials.count)
    }

    /// Each moves its own value and no other.
    @Test func everyDialDoesSomethingOfItsOwn() {
        var looks: [LookConfig] = []
        for dial in LookDial.all {
            let look = [dial.id: dial.range.lowerBound].look
            #expect(look != LookConfig() && !looks.contains(look), "\(dial.id)")
            looks.append(look)
        }
        var configs: [SimConfig] = []
        for dial in LifeDial.all {
            let config = [dial.id: dial.range.upperBound].config
            #expect(config != .forNewLives && !configs.contains(config) && dial.value(in: config) == dial.range.upperBound, "\(dial.id)")
            configs.append(config)
        }
        #expect(LifeDial.all[0].text(5) == "5, 8, 13, …" && LifeDial.all[0].text(7) == "13, 21, 34, …")
    }

    @Test func theLookGoesOverWithoutAJump() {
        var fader = LookFader(), last = fader.look, steps = 0
        fader.goal = ["glow": 2.5, "haze": 0].look
        while fader.look != fader.goal, steps < 1000 {
            fader.advance(by: 1.0 / 60)
            #expect(fader.look.glow.strength >= last.glow.strength && fader.look.glow.strength - last.glow.strength < 0.2 && fader.look.atmosphere.hazeDensity <= last.atmosphere.hazeDensity)
            (last, steps) = (fader.look, steps + 1)
        }
        #expect(fader.look == fader.goal && steps > 20 && steps < 120)
        fader.goal = LookConfig()
        for _ in 0..<200 { fader.advance(by: 1.0 / 60) }
        #expect(fader.look == LookConfig(), "exactly as it was")
    }

    /// What is usual is what the palette has. A dial that is turned changes it by the same share in each.
    @Test(arguments: Palette.allCases) func dialsActOnTopOfAPalette(palette: Palette) {
        let own = palette.look
        #expect(DialPositions().look(on: palette) == own)
        for dial in LookDial.all {
            var positions = DialPositions()
            for end in [dial.range.lowerBound, dial.range.upperBound] {
                positions.set(end, for: dial)
                let look = positions.look(on: palette), value = look[keyPath: dial.path]
                #expect(look != own && value >= Float(dial.range.lowerBound) && value <= Float(dial.range.upperBound), "\(dial.id) \(end): \(value)")
                #expect(end == dial.range.lowerBound ? value < own[keyPath: dial.path] : value > 1.2 * own[keyPath: dial.path], "\(dial.id) \(end): \(value) of \(own[keyPath: dial.path])")
                var rest = look
                rest[keyPath: dial.path] = own[keyPath: dial.path]
                #expect(rest == own, "\(dial.id)")
            }
            positions.set(dial.usual, for: dial)
            #expect(positions.look(on: palette) == own)
        }
        #expect(["glow": 1.5].look(on: palette).glow.strength == 1.5 * own.glow.strength)
        #expect(["glow": 1.5].look(on: .ivoryAmber) == ["glow": 1.5].look)
    }

    /// From any palette to any other every colour stays between the two in brightness, and never turns greyer than the greyer of them.
    @Test(arguments: Palette.allCases) func palettesGoOverWithoutAnOddColor(from: Palette) {
        for to in Palette.allCases where to != from {
            var fader = LookFader(from.look), steps = 0
            fader.goal = to.look
            let ends = LookConfig.colors.map { (Oklab(from.look[keyPath: $0]), Oklab(to.look[keyPath: $0])) }
            while fader.look != fader.goal, steps < 1000 {
                let before = fader.look
                fader.advance(by: 1.0 / 60)
                steps += 1
                for (path, (a, b)) in zip(LookConfig.colors, ends) {
                    let color = fader.look[keyPath: path], now = Oklab(color), last = Oklab(before[keyPath: path])
                    func richness(_ c: Oklab) -> Float { simd_length(c.cast) / max(c.light, 1e-3) }
                    let isWell = color.min() >= 0 && now.light > 0.97 * min(a.light, b.light) - 1e-3 && now.light < 1.05 * max(a.light, b.light) + 1e-3
                        && richness(now) > 0.85 * min(richness(a), richness(b)) - 5e-3 && abs(now.light - last.light) < 0.05
                    if !isWell { Issue.record("\(from) to \(to), step \(steps), \(path): \(a) \(b) \(now)"); return }
                }
                for path in LookConfig.strengths {
                    let ends = [from.look[keyPath: path], to.look[keyPath: path]], value = fader.look[keyPath: path]
                    if value < ends.min()! || value > ends.max()! { Issue.record("\(path) \(value) is not between \(ends)"); return }
                }
            }
            #expect(fader.look == to.look && steps > 60 && steps < 360, "\(steps) steps to \(to)")
        }
    }

    /// The other way before it has got there, with a dial turned besides.
    @Test func aFadeCanTurnBack() {
        var fader = LookFader()
        fader.goal = Palette.livingOpal.look
        for _ in 0..<20 { fader.advance(by: 1.0 / 60) }
        #expect(fader.look != LookConfig() && fader.look != fader.goal)
        fader.goal = ["glow": 0].look
        for _ in 0..<400 { fader.advance(by: 1.0 / 60) }
        #expect(fader.look == ["glow": 0].look)
    }

    struct Extreme: CustomTestStringConvertible, Sendable {
        let id: String, isUpper: Bool
        var testDescription: String { id + (isUpper ? " up" : " down") }
    }
    /// Where the usual value is the end of the dial, there is nothing new to try.
    static let extremes = LifeDial.all.flatMap { dial in
        [false, true].filter { ($0 ? dial.range.upperBound : dial.range.lowerBound) != dial.usual }.map { Extreme(id: dial.id, isUpper: $0) }
    }

    /// Whatever the user composes, it lives, stays within its bounds, and costs no more than the machine can bear.
    @Test(arguments: extremes)
    func aLifeAtTheEndOfADialThrives(extreme: Extreme) throws {
        let dial = LifeDial.all.first { $0.id == extreme.id }!, config = [dial.id: extreme.isUpper ? dial.range.upperBound : dial.range.lowerBound].config
        try config.validate()
        let organism = Organism(seed: 3, config: config)
        organism.advance(ticks: 9000)
        let stats = organism.stats
        #expect(stats.living > 60 && stats.active > 0 && stats.living <= config.maxLiving && stats.retained <= config.maxRetained)
        #expect(SceneBuilder().delta(from: organism).timeStep > 0)
    }

    // MARK: Research

    /// SPEC §27, line by line.
    @Test func everyDiagnosticIsThereAndTrue() throws {
        let organism = grown(seed: 1, ticks: 6000), body = BodyReport(of: organism), stats = organism.stats
        var picture = PictureReport(), costs = SimulationRunner.Costs()
        (picture.behaviour, picture.targetWords, picture.reason) = (.follow, "a tip", "it grows")
        (picture.render.allTriangles, picture.render.allDrawCalls, picture.profile, picture.cpu, picture.gpu) = (1_234_567, 89, .exhibition, 0.004, 0.0123)
        (picture.gpuInUse, picture.gpuRecommended, picture.process, picture.machine) = (700 << 20, 4000 << 20, 900 << 20, 40 << 30)
        var frames = RecentFrames()
        for index in 0..<300 { frames.add(at: 5 + Double(index) / 30) }
        (picture.frames, picture.basis) = (frames.summary(at: 5 + 299.0 / 30), .display)
        (costs.steps, costs.stepCount, costs.updates, costs.updateCount) = (0.02, 10, 0.03, 5)
        let text = ResearchText(body: body, picture: picture, pace: Pace(from: .init(), to: costs, seconds: 1), elapsed: 3725)
        let expected: [(String, String)] = [
            ("Simulated age", "10 min 0 s"), ("Real time since the start", "1 h 2 min 5 s"), ("Current generation", "\(body.generation)"),
            ("Generational depth", "\(stats.deepestLivingGeneration) living, \(organism.branches.map(\.generation).max()!) present"),
            ("Branches ever", ResearchText.number(stats.historical)), ("Living", ResearchText.number(organism.branches.filter(\.isLiving).count)),
            ("Growing tips", ResearchText.number(organism.branches.filter { $0.isLiving && $0.isGrowing }.count)), ("Dormant", ResearchText.number(stats.dormant)),
            ("Dead, still present", ResearchText.number(organism.branches.filter { !$0.isLiving }.count)), ("Regenerating", ResearchText.number(stats.regenerating)),
            ("Webs", ResearchText.number(organism.membranes.count)), ("Fibonacci milestones", ResearchText.number(stats.milestones)), ("Mutations", ResearchText.number(stats.mutations)),
            ("Active lineages", ResearchText.number(stats.activeLineages)), ("In living tissue", String(format: "%.1f", stats.totalEnergy)), ("Behavior", "follow"), ("Target", "a tip"),
            ("Chosen because", "it grows"), ("Triangles", "1\u{202F}234\u{202F}567 in all passes"), ("Draw calls", "89"), ("Frame rate", "30.0 per second"), ("Frame time", "33.3 ms, longest 33.3"),
            ("One step", "2.00 ms"), ("Its processor is busy", "5% of the time"), ("Drawing, processor", "4.0 ms"), ("Drawing, GPU", "12.3 ms"), ("In use on it by this", "700 MB"),
            ("Free on it", "not told by the system"), ("Profile", "exhibition"), ("Born with", "the usual"),
        ]
        for (name, value) in expected { #expect(text.value(name) == value, "\(name)") }
        // The energy of all generations is all there is, and the counts add up.
        #expect(abs(body.shares.reduce(0) { $0 + $1.energy } - stats.totalEnergy) < 1e-9 && body.shares.reduce(0) { $0 + $1.limbs } == stats.living)
        #expect(body.events == organism.events.recent && Set(body.events.map(\.id)).count == body.events.count)
        for event in body.events { #expect(ResearchText.line(for: event).id == event.id && !ResearchText.line(for: event).what.isEmpty) }
        #expect(BodyReport(of: Organism(seed: 1, config: ["torsion": 0.3].config)).traits == ["Torsion 250%"])
    }

    /// After a year there have been thousands of generations, and after a long life more than there is memory for. Only those that are there are counted.
    @Test func generationsAreCountedHoweverManyHaveBeen() {
        let old = 1 << 42, counts = BodyReport.census([(old, true, false, 2), (old + 1, true, true, 3), (old + 2, true, true, 4), (old + 2, false, false, 5), (old + 9, false, false, 1), (old, true, false, 1)])
        #expect(counts.deepest == old + 9 && counts.generation == old + 1)
        #expect(counts.shares == [.init(generation: old, limbs: 2, energy: 3), .init(generation: old + 1, limbs: 1, energy: 3), .init(generation: old + 2, limbs: 1, energy: 4)])
        // If nothing grows most of the living count.
        #expect(BodyReport.census([(7, true, false, 1), (8, true, false, 1), (8, true, false, 1)]).generation == 8 && BodyReport.census([]).shares.isEmpty)
    }

    @Test func theFramesOfTheLastSecondsAreKeptAndNoMore() {
        var frames = RecentFrames()
        for index in 0..<100_000 { frames.add(at: Double(index) / 100) }
        #expect(frames.summary(at: 999.99).frames == 200 && abs(frames.summary(at: 999.99).perSecond - 100) < 1e-6)
        #expect(frames.summary(at: 1005).frames == 0, "what was once is not now")
        frames.add(at: 1000.29)
        #expect(abs(frames.summary(at: 1000.29).longest - 0.3) < 1e-9)
    }

    /// From any limb back to the seed, also if it has long been gone.
    @Test func everyLimbCanBeTracedBackToTheSeed() throws {
        let organism = grown(seed: 1, ticks: 24_000), records = organism.drainArchive()
        let deepest = organism.branches.max { $0.generation < $1.generation }!, line = Ancestor.line(of: deepest.id, in: organism)
        #expect(line.count == deepest.generation + 1 && line.first?.id == deepest.id && line.last?.parent == nil && line.last?.generation == 0)
        for (limb, parent) in zip(line, line.dropFirst()) { #expect(limb.parent == parent.id && limb.bornAt >= parent.bornAt && limb.generation == parent.generation + 1) }
        #expect(Ancestor.line(of: 1 << 40, in: organism).isEmpty)

        let gone = try #require(records.max { $0.generation < $1.generation }, "none has retired")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trace " + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: folder.appendingPathExtension("settings.json")) }
        let keeper = LifeKeeper(store: SaveStore(directory: folder), settings: .beside(folder)), runner = SimulationRunner(organism: organism, life: UUID())
        func trace() -> [Ancestor] {
            let done = DispatchSemaphore(value: 0)
            var found: [Ancestor] = []
            keeper.trace(gone.id, of: runner) { found = $0; done.signal() }
            done.wait()
            return found
        }
        #expect(trace().isEmpty, "nothing is made up where there is no record yet")
        keeper.note(records, life: runner.life)
        let saved = DispatchSemaphore(value: 0)
        keeper.keep(runner, as: .autosave, camera: nil, render: nil) { _ in saved.signal() }
        saved.wait()
        let whole = trace()
        #expect(whole.count == gone.generation + 1 && whole.first?.state == "gone" && whole.last?.parent == nil)
        for limb in whole { #expect(!ResearchText.line(for: limb).what.isEmpty && !ResearchText.line(for: limb).details.contains(" nan")) }
    }

    /// In a life without a centre what bore the living has long withered away, and may stand between limbs that are still there. The way leads through both.
    @Test func theWayBackLeadsPastWhatHasWitheredAway() throws {
        let organism = Organism(seed: 1, config: .hastyEndless)
        while organism.branch(id: 0) != nil, organism.time < 3500 { organism.advance(ticks: 500) }
        organism.advance(ticks: 500)
        try #require(organism.branch(id: 0) == nil)
        let records = organism.drainArchive(), deepest = organism.branches.max { $0.generation < $1.generation }!
        let here = Ancestor.line(of: deepest.id, in: organism)
        #expect(here.last!.parent != nil && here.last!.generation > 0, "the records go on from there")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trace " + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: folder.appendingPathExtension("settings.json")) }
        let keeper = LifeKeeper(store: SaveStore(directory: folder), settings: .beside(folder)), runner = SimulationRunner(organism: organism, life: UUID())
        keeper.note(records, life: runner.life)
        let saved = DispatchSemaphore(value: 0)
        keeper.keep(runner, as: .autosave, camera: nil, render: nil) { _ in saved.signal() }
        saved.wait()
        for id in [deepest.id, records.max { $0.generation < $1.generation }!.id] {
            let done = DispatchSemaphore(value: 0)
            var line: [Ancestor] = []
            keeper.trace(id, of: runner) { line = $0; done.signal() }
            done.wait()
            #expect(line.first?.id == id && line.last?.id == 0 && line.last?.parent == nil && line.count == line[0].generation + 1)
            for (limb, parent) in zip(line, line.dropFirst()) { #expect(limb.parent == parent.id && limb.generation == parent.generation + 1) }
        }
    }

    /// Research looks on: the same organism comes of it, to the last bit, whether it is watched or not and whatever is turned on the picture.
    @Test func beingLookedAtChangesNothing() {
        let watched = SimulationRunner(organism: grown(seed: 5, ticks: 3000), life: UUID()), twin = grown(seed: 5, ticks: 3000)
        for round in 1...40 {
            watched.live(until: 3000 + 50 * round, stepsPerUpdate: 5)
            for _ in 0..<5 {
                watched.report { report in watched.trace(report.stoutest[0]) { _ in } }
                _ = watched.takeUpdates()
                usleep(1000)
            }
            while !watched.isAtRest { _ = watched.takeUpdates(); usleep(200) }
        }
        twin.advance(ticks: 2000)
        let now = watched.digestNow()
        #expect(now.tick == 5000 && now.digest == twin.stateDigest() && watched.costs.reportCount == 200)
    }

    // MARK: Speeds

    /// Faster or slower, it is the same life.
    @Test func theSpeedOfLifeChangesOnlyHowSoonItComes() {
        var passed: [Double] = []
        for speed in [0.25, 1, 4] {
            let stage = Stage(SimulationRunner(organism: grown(seed: 2, ticks: 1500), life: UUID()).arrive(), time: .realTime), start = stage.clock.time
            stage.speed = speed
            for _ in 0..<600 {
                _ = stage.advance(by: 1.0 / 60)
                _ = stage.takeDue()
                while !stage.runner.isAtRest { usleep(100) }
            }
            passed.append(stage.clock.time - start)
            let twin = grown(seed: 2, ticks: stage.runner.tick), now = stage.runner.digestNow()
            #expect(now.digest == twin.stateDigest())
            stage.speed = .nan
            #expect(stage.speed == speed)
        }
        #expect(passed[0] < 0.4 * passed[1] && passed[2] > 3 * passed[1], "\(passed)")
    }

    /// Whoever sets a speed before it begins, as a film does, has it from the first moment on.
    @Test func aStageBeginsAtTheSpeedThatIsSet() {
        let stage = Stage(SimulationRunner(organism: grown(seed: 2, ticks: 1500), life: UUID()).arrive(), time: .realTime)
        stage.speed = 4
        _ = stage.advance(by: 1.0 / 30)
        let first = stage.rate
        stage.speed = 1
        _ = stage.advance(by: 1.0 / 30)
        #expect(first > 3.5 * stage.temporal.rate && stage.rate > 3 * stage.temporal.rate, "\(first), \(stage.rate)")
    }

    @Test func whatAFilmWillWeighIsToldBeforehand() {
        var plan = FilmPlan()
        #expect(plan.promise(aspect: 16.0 / 9, codec: .hevc).contains("30 s of 1920 × 1080: about 280 MB"))
        (plan.seconds, plan.height) = (600, 2160)
        #expect(plan.promise(aspect: 16.0 / 9, codec: .hevc).contains("10 min of 3840 × 2160: about 22 GB"))
        plan.framesPerSecond = 60
        #expect(plan.bytes(aspect: 16.0 / 9, codec: .hevc) == 30_000_000_000)
    }

    @Test func filmsHaveSizesThatCanBeCoded() {
        var plan = FilmPlan()
        #expect(plan.size(aspect: 16.0 / 9) == SIMD2(1920, 1080) && plan.frames == 900)
        plan.height = 2160
        #expect(plan.size(aspect: 16.0 / 9) == SIMD2(3840, 2160))
        for aspect in [0.3, 1, 1.777, 2.4, 9, .nan] {
            let size = plan.size(aspect: aspect)
            #expect(size.x % 2 == 0 && size.y % 2 == 0 && max(size.x, size.y) <= 3840 && min(size.x, size.y) >= 2, "\(aspect)")
        }
    }
}
