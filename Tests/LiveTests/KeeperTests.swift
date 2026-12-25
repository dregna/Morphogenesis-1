import Foundation
import Testing
@testable import MorphoCore
@testable import MorphoLive

/// Only ever in temporary folders.
@Suite struct KeeperTests {
    private final class Box<T> { var value: T?; let done = DispatchSemaphore(value: 0) }

    private func wait<T>(_ body: (@escaping (T) -> Void) -> Void) -> T {
        let box = Box<T>()
        body { box.value = $0; box.done.signal() }
        box.done.wait()
        return box.value!
    }

    private func withKeeper(_ body: (LifeKeeper, URL) throws -> Void) throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("lives " + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: place) }
        try body(keeper(place), place)
    }

    private func keeper(_ place: URL) -> LifeKeeper {
        let folder = place.appendingPathComponent("store", isDirectory: true)
        return LifeKeeper(store: SaveStore(directory: folder), settings: .beside(folder))
    }

    private func runner(ticks: Int, seed: UInt64 = 1, life: UUID = UUID()) -> SimulationRunner { SimulationRunner(organism: grown(seed: seed, ticks: ticks), life: life) }

    private func open(_ keeper: LifeKeeper) throws -> Opening { try wait { keeper.open(then: $0) }.get() }

    @discardableResult
    private func keep(_ runner: SimulationRunner, _ purpose: LifeKeeper.Purpose, in keeper: LifeKeeper) throws -> LifeKeeper.Kept {
        try wait { keeper.keep(runner, as: purpose, camera: Data([1]), render: nil, then: $0) }.get()
    }

    @Test func aLifeGoesOnFromWhereItWasSaved() throws {
        try withKeeper { first, place in
            guard case .begin = try open(first) else { return #expect(Bool(false), "nothing has ever been here") }
            let runner = runner(ticks: 700)
            #expect(try keep(runner, .autosave, in: first).tick == 700)
            runner.live(until: 750, stepsPerUpdate: 5)
            while runner.tick < 750 { _ = runner.takeUpdates(); usleep(200) }
            try keep(runner, .snapshot, in: first)
            first.close()
            let second = keeper(place)
            guard case .goOn(let found, let doubts) = try open(second) else { return #expect(Bool(false), "it was saved") }
            #expect(doubts.isEmpty && found.file.life == runner.life && found.file.camera == Data([1]))
            #expect(found.file.organism.stateDigest() == runner.digestNow().digest)
            second.close()
        }
    }

    /// Never a silent restart: whatever becomes of the saves, a life that was here is asked about.
    @Test func aLostLifeIsAskedAbout() throws {
        try withKeeper { first, place in
            _ = try open(first)
            let runner = runner(ticks: 300)
            let known = AppSettings.KnownLife(life: runner.life, seed: 1, tick: 320)
            try keep(runner, .autosave, in: first)
            runner.live(until: 320, stepsPerUpdate: 20)
            while runner.tick < 320 { usleep(200) }
            let latest = try keep(runner, .autosave, in: first).url
            first.close()
            #expect(first.settings.value.knownLife == known)
            func damage(_ url: URL) throws {
                var data = try Data(contentsOf: url)
                data[data.count - 9] ^= 1
                try data.write(to: url)
            }

            // The latest is damaged: it goes on from the one before, and says so, but only once.
            try damage(latest)
            var keeper = keeper(place)
            guard case .goOn(let found, let doubts) = try open(keeper) else { return #expect(Bool(false)) }
            #expect(found.file.organism.tick == 300)
            #expect(doubts == [.damaged([latest.lastPathComponent: .corrupt("checksum of a section")]), .older(steps: 20)])
            keeper.settings.change { $0.toldOf = [latest.lastPathComponent] }
            keeper.close()
            guard case .goOn(_, [.older(steps: 20)]) = try open(keeper) else { return #expect(Bool(false)) }
            keeper.close()

            // All are damaged.
            try damage(found.entry.url)
            guard case .ask(.unreadable(.nothingRecoverable(let names))) = try open(keeper) else { return #expect(Bool(false)) }
            #expect(names.count == 2)
            keeper.close()

            // Only a life from elsewhere is left.
            for url in [latest, found.entry.url] { try FileManager.default.removeItem(at: url) }
            try SaveFile(organism: grown(seed: 5, ticks: 10), life: UUID()).encode().write(to: place.appendingPathComponent("a.morpho"))
            let imported: URL = try wait { keeper.import(place.appendingPathComponent("a.morpho"), then: $0) }.get()
            keeper = self.keeper(place)
            guard case .ask(.otherLife(known, imported)) = try open(keeper) else { return #expect(Bool(false)) }
            keeper.close()

            // The whole folder is gone.
            try FileManager.default.removeItem(at: keeper.store.directory)
            keeper = self.keeper(place)
            guard case .ask(.vanished(known)) = try open(keeper) else { return #expect(Bool(false)) }
            keeper.close()
        }
    }

    @Test func twoAtOnceAreRefused() throws {
        try withKeeper { first, place in
            _ = try open(first)
            #expect(throws: SaveError.inUse) { try open(keeper(place)) }
            first.close()
            _ = try open(keeper(place))
        }
    }

    @Test func savesByHandGetNamesOfTheirOwn() throws {
        try withKeeper { keeper, _ in
            _ = try open(keeper)
            let runner = runner(ticks: 754)
            #expect(try (0..<3).map { _ in try keep(runner, .save, in: keeper).url.deletingPathExtension().lastPathComponent }
                == ["Seed 1 at 1 min 15 s", "Seed 1 at 1 min 15 s (2)", "Seed 1 at 1 min 15 s (3)"])
            keeper.close()
        }
    }

    /// All saves are from a newer version, say: asked, "Begin a New Life", and it goes on for a while.
    @Test func whatCannotBeReadOutlastsANewLife() throws {
        try withKeeper { first, place in
            _ = try open(first)
            let url = try keep(runner(ticks: 300), .autosave, in: first).url
            var data = try Data(contentsOf: url)
            data[data.count - 9] ^= 1
            try data.write(to: url)
            first.close()
            let keeper = keeper(place)
            guard case .ask(.unreadable) = try open(keeper) else { return #expect(Bool(false)) }
            let new = runner(ticks: 100, seed: 2)
            for _ in 0..<7 { try keep(new, .autosave, in: keeper) }
            #expect(try Data(contentsOf: url) == data)
            keeper.close()
        }
    }

    /// Back to an earlier state of the same life: the latest is not lost, by whatever way it came to that.
    @Test func theLatestStateOutlastsAnEarlierOneOfTheSameLife() throws {
        try withKeeper { keeper, _ in
            _ = try open(keeper)
            let life = UUID()
            try keep(runner(ticks: 900, life: life), .autosave, in: keeper)
            let earlier = runner(ticks: 100, life: life)
            for _ in 0..<7 { try keep(earlier, .autosave, in: keeper) }
            #expect(try keeper.store.entries().compactMap { try? $0.meta.get().tick }.contains(900))
            keeper.close()
        }
    }

    /// Five autosaves of another life, and nothing would be left of the one before.
    @Test func aLifeThatIsLeftIsSetApart() throws {
        try withKeeper { keeper, _ in
            _ = try open(keeper)
            let old = runner(ticks: 300)
            let url = try keep(old, .autosave, in: keeper).url
            func setApart(_ url: URL, _ next: (UUID, Int)?) throws { try wait { keeper.setApart(url, next: next, then: $0) }.get() }
            try setApart(url, (old.life, 300))
            #expect(try keeper.store.entries([.manual]).isEmpty, "the same life goes on")
            try setApart(url, (old.life, 299))
            #expect(try keeper.store.entries([.manual]).count == 1, "but not from where it was")
            try setApart(url, (UUID(), 1000))
            #expect(try keeper.store.entries([.manual]).count == 2)
            let next = runner(ticks: 100, seed: 2)
            for _ in 0..<7 { try keep(next, .autosave, in: keeper) }
            #expect(!FileManager.default.fileExists(atPath: url.path))
            let kept = try #require(try keeper.store.entries([.manual]).first?.url)
            let file = try SaveStore.load(kept)
            #expect(file.life == old.life && file.organism.stateDigest() == old.digestNow().digest)
            try setApart(kept, nil)
            #expect(try keeper.store.entries([.manual]).count == 2)
            keeper.close()
        }
    }

    /// Files from elsewhere are copied, and the copy is what is loaded.
    @Test func livesTravel() throws {
        try withKeeper { keeper, place in
            _ = try open(keeper)
            let runner = runner(ticks: 200, seed: 3), out = place.appendingPathComponent("Ein Leben.morpho")
            let kept: LifeKeeper.Kept = try wait { keeper.export(runner, camera: nil, render: nil, to: out, replacing: false, then: $0) }.get()
            #expect(kept.url == out && kept.tick == 200)
            let again: Result<LifeKeeper.Kept, SaveError> = wait { keeper.export(runner, camera: nil, render: nil, to: out, replacing: false, then: $0) }
            #expect(throws: SaveError.alreadyExists("Ein Leben.morpho")) { try again.get() }
            let file: SaveFile = try wait { keeper.load(out, then: $0) }.get()
            #expect(file.life == runner.life && file.organism.tick == 200)
            #expect(try keeper.store.entries([.manual]).map(\.name) == ["Ein Leben"])
            // Nor is another copy made of the same file from elsewhere, at every start with it.
            _ = try wait { keeper.load(out, then: $0) }.get()
            #expect(try keeper.store.entries([.manual]).map(\.name) == ["Ein Leben"])
            // One that is in there already is not copied again.
            let inside = try keeper.store.entries([.manual])[0].url
            _ = try wait { keeper.load(inside, then: $0) }.get()
            #expect(try keeper.store.entries([.manual]).count == 1)
            // A bad one leaves nothing behind.
            try Data("no life".utf8).write(to: out)
            let bad: Result<SaveFile, SaveError> = wait { keeper.load(out, then: $0) }
            #expect(throws: SaveError.corrupt("not a save file")) { try bad.get() }
            #expect(try keeper.store.entries([.manual]).count == 1)
            keeper.close()
        }
    }

    /// The save is there, so it counts, and the doubt is told.
    @Test func whatIsNotSecuredCountsWithADoubt() throws {
        try withKeeper { keeper, place in
            _ = try open(keeper)
            keeper.store.watch = { if $0 == .placed { throw SaveError.notSecured("a test") } }
            for purpose in [LifeKeeper.Purpose.autosave, .snapshot, .save] {
                let kept = try keep(runner(ticks: 100), purpose, in: keeper)
                #expect(kept.doubt == .notSecured("a test") && FileManager.default.fileExists(atPath: kept.url.path))
            }
            keeper.store.watch = { _ in throw SaveError.notWritten("a test") }
            let known = keeper.settings.value.knownLife
            #expect(throws: SaveError.notWritten("a test")) { try keep(runner(ticks: 101), .save, in: keeper) }
            #expect(keeper.settings.value.knownLife == known)
            keeper.store.watch = nil
            keeper.close()
        }
    }

    @Test func theRetiredAreWrittenDown() throws {
        try withKeeper { keeper, _ in
            _ = try open(keeper)
            let (organism, records) = Nursery.begin(seed: 1, .continuum), life = UUID()
            #expect(organism.time == Nursery.shownAt && records.count == organism.branches.last!.id + 1 - organism.branches.count)
            keeper.note(records, life: life)
            #expect(try keeper.store.archivedBranches(life: life).isEmpty)
            try keep(SimulationRunner(organism: organism, life: life), .autosave, in: keeper)
            #expect(try keeper.store.archivedBranches(life: life).map(\.id) == records.map(\.id))
            keeper.close()
        }
    }

    // MARK: Lives in the dark

    @Test func aNewLifeIsWhatItsSeedSays() {
        #expect(Nursery.begin(seed: 9, .genesis).organism.tick == 0)
        // Whoever stops it gets what there is.
        var asked = 0
        let early = Nursery.begin(seed: 9, .continuum) { asked += 1; return asked < 5 }.organism
        #expect(early.tick == 64 && early.stateDigest() == grown(seed: 9, ticks: 64, config: .forNewLives).stateDigest())
    }

    @Test func missedTimeIsBounded() {
        let then = Date(timeIntervalSinceReferenceDate: 1000)
        func missed(_ seconds: Double) -> Int { Nursery.missedSteps(savedAt: then, now: then + seconds, timeStep: 0.1) }
        #expect(missed(60) == 600 && missed(0) == 0 && missed(-500) == 0 && missed(1e9) == 12_000)
    }

    @Test func savingHasItsTimes() {
        var schedule = SaveSchedule(interval: 180, age: 900), saved: [(second: Int, what: LifeKeeper.Purpose)] = []
        for second in 1...800 { if let due = schedule.pass(1, age: 900 + Double(second)) { saved.append((second, due)) } }
        #expect(saved.map(\.second) == [5, 185, 300, 480, 660] && saved.map(\.what) == [.autosave, .autosave, .snapshot, .autosave, .autosave])
        // After a failure soon again, but not at once.
        schedule.failed()
        #expect((1...30).compactMap { schedule.pass(1, age: 1700 + Double($0)) }.count == 1)
        // A shorter interval counts at once.
        schedule.interval = 60
        #expect((1...60).compactMap { schedule.pass(1, age: 1750 + Double($0) / 10) }.count == 1)
    }
}
