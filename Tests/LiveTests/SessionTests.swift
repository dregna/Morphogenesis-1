import Foundation
import MorphoCamera
import MorphoRender
import Testing
@testable import MorphoCore
@testable import MorphoLive

/// What becomes of a life at the start, when another takes its place, and at the end. Only ever in temporary folders.
@Suite struct SessionTests {
    /// Shows nothing, but keeps the order of things as the loop of the application does.
    private final class Stagehand: Theatre {
        let queue = DispatchQueue(label: "test.frames")
        var stage: Stage?, log: [String] = [], quality = RenderProfile.Kind.interactive
        func show(_ stage: Stage, byHand: Bool) { queue.async { self.stage = stage; self.log.append(byHand ? "by hand" : "show") } }
        func darken(over seconds: Double, then: @escaping () -> Void) { queue.async { self.log.append("dark"); then() } }
        func lighten() { queue.async { self.log.append("light") } }
        func presentation(then: @escaping (Data?, Data?) -> Void) { queue.async { let saved = self.stage?.saved(profile: self.quality); then(saved?.camera, saved?.render) } }
        func choose(_ quality: RenderProfile.Kind) { queue.async { self.quality = quality } }
        var looks: [LookConfig] = []
        func tune(_ look: LookConfig) { queue.async { self.looks.append(look) } }
        func change(_ body: @escaping (Stage) -> Void) { queue.async { self.stage.map(body) } }
    }

    /// Answers as it was told to, one after another, and then keeps the question.
    private final class User: Dialogue {
        var heard: [String] = [], answers: [Int] = [], chosen: [URL?] = [], quits = 0, waiting: ((Int) -> Void)?
        func speak(_ title: String, _ text: String, _ choices: [String], then: @escaping (Int) -> Void) {
            heard.append(title + ": " + text)
            guard choices.count > 1 else { return then(0) }
            if answers.isEmpty { waiting = then } else { then(answers.removeFirst()) }
        }
        func chooseSave(_ prompt: String, then: @escaping (URL?) -> Void) { if !chosen.isEmpty { then(chosen.removeFirst()) } }
        func quit() { quits += 1 }
    }

    /// The application, from its start on.
    private final class App {
        let queue = DispatchQueue(label: "test.session"), stagehand = Stagehand(), user = User(), session: Session
        private(set) var log: [String] = []

        init(_ folder: URL, _ arguments: [String] = [], answers: [Int] = [], chosen: [URL?] = []) throws {
            (user.answers, user.chosen) = (answers, chosen)
            let keeper = LifeKeeper(store: SaveStore(directory: folder), settings: .beside(folder))
            session = Session(options: try LaunchOptions(arguments: ["--seed", "2", "--begin", "genesis"] + arguments), keeper: keeper, theatre: stagehand, dialogue: user, queue: queue)
            session.log = { [unowned self] in log.append($0) }
            queue.sync { session.start() }
        }

        func now<T>(_ body: (App) -> T) -> T { queue.sync { body(self) } }

        func wait(_ what: Comment, _ isDone: (App) -> Bool) {
            for _ in 0..<3000 {
                if now(isDone) { return }
                usleep(5000)
            }
            Issue.record("never: \(what). Heard: \(now { $0.user.heard })")
        }

        func waitForLife() { wait("a life") { $0.session.runner != nil && !$0.session.isChanging } }
        var life: UUID? { now { $0.session.runner?.life } }
        var tick: Int? { now { $0.session.runner?.tick } }
        var heard: String { now { $0.user.heard.joined(separator: "\n") } }

        /// Whether it would have ended.
        func end() -> Bool {
            let done = DispatchSemaphore(value: 0)
            var mayEnd = false
            queue.async { self.session.end { mayEnd = $0; done.signal() } }
            #expect(done.wait(timeout: .now() + 20) == .success, "it hangs")
            return mayEnd
        }

        func autosave() {
            let before = saves().map(\.url)
            now { $0.session.pass(1000) }
            wait("an autosave") { !$0.session.isSaving }
            #expect(saves().contains { !before.contains($0.url) })
        }

        func saves(_ kinds: [SaveStore.Kind] = SaveStore.Kind.allCases) -> [SaveStore.Entry] { (try? session.keeper.store.entries(kinds)) ?? [] }
        /// The oldest age that a life is saved at, in steps.
        func furthest(_ life: UUID) -> Int? { saves().compactMap { try? $0.meta.get() }.filter { $0.life == life }.map(\.tick).max() }
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("session " + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: place) }
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try body(place.appendingPathComponent("Lives", isDirectory: true))
    }

    private func file(_ folder: URL, _ name: String, seed: UInt64 = 1, ticks: Int, life: UUID = UUID()) throws -> URL {
        let url = folder.deletingLastPathComponent().appendingPathComponent(name + ".morpho")
        try SaveFile(organism: grown(seed: seed, ticks: ticks), life: life).encode().write(to: url)
        return url
    }

    /// A folder in which a life was saved, and what was known of it when the application ended. With `later` steps.
    private func leave(_ folder: URL, ticks: Int = 300) throws -> UUID {
        let life = UUID(), app = try App(folder, ["--load", file(folder, "born", ticks: ticks, life: life).path])
        app.waitForLife()
        #expect(app.life == life && app.end())
        // The copy by hand would hide what becomes of the others.
        for entry in app.saves([.manual]) { try FileManager.default.removeItem(at: entry.url) }
        #expect(app.furthest(life) == ticks)
        return life
    }

    private func harm(_ url: URL) throws {
        var data = try Data(contentsOf: url)
        data[data.count - 9] ^= 1
        try data.write(to: url)
    }

    // MARK: The start

    @Test func theFirstLifeBeginsUnaskedAndGoesOnTheNextTime() throws {
        try withFolder { folder in
            let first = try App(folder)
            first.waitForLife()
            #expect(first.heard.isEmpty && first.now { $0.session.runner!.seed } == 2)
            let life = first.life
            #expect(first.end())
            let next = try App(folder)
            next.waitForLife()
            #expect(next.life == life && next.heard.isEmpty)
            #expect(next.end())
        }
    }

    /// Killed: nobody ended the session, and the folder is as it was at that moment.
    @Test func itGoesOnAfterItWasKilled() throws {
        try withFolder { folder in
            let first = try App(folder, ["--load", file(folder, "born", ticks: 300).path])
            first.waitForLife()
            first.autosave()
            let copy = folder.deletingLastPathComponent().appendingPathComponent("Copy", isDirectory: true)
            try FileManager.default.copyItem(at: folder, to: copy)
            try Data(contentsOf: folder.deletingLastPathComponent().appendingPathComponent("Lives.settings.json")).write(to: folder.deletingLastPathComponent().appendingPathComponent("Copy.settings.json"))
            #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent("session.open").path))
            let next = try App(copy)
            next.waitForLife()
            #expect(next.life == first.life && next.tick == 300 && next.heard.isEmpty)
            #expect(next.end() && first.end())
        }
    }

    @Test func aSecondCopyIsToldAndQuits() throws {
        try withFolder { folder in
            let first = try App(folder)
            first.waitForLife()
            let second = try App(folder)
            second.wait("the end") { $0.user.quits == 1 }
            #expect(second.heard.hasPrefix("Morphogenesis is open already") && second.life == nil)
            #expect(second.end() && first.end())
            // It has not taken the other's session with it.
            let next = try App(folder)
            next.waitForLife()
            #expect(next.life == first.life && next.end())
        }
    }

    @Test func damagedSavesAreToldOfOnce() throws {
        try withFolder { folder in
            let life = try leave(folder), app = try App(folder)
            app.waitForLife()
            app.autosave()
            #expect(app.end())
            let latest = app.saves([.autosave])[0].url
            try harm(latest)
            let next = try App(folder)
            next.waitForLife()
            #expect(next.life == life && next.heard.contains(latest.lastPathComponent) && next.now { $0.user.heard.count } == 1)
            for _ in 0..<7 { next.autosave() }
            #expect(FileManager.default.fileExists(atPath: latest.path), "they are left as they are, it said")
            #expect(next.end())
            let last = try App(folder)
            last.waitForLife()
            #expect(last.heard.isEmpty && last.end())
        }
    }

    // MARK: Asked

    @Test func quitChangesNothing() throws {
        try withFolder { folder in
            _ = try leave(folder)
            try FileManager.default.removeItem(at: folder)
            let app = try App(folder, answers: [1])
            app.wait("the end") { $0.user.quits == 1 }
            #expect(app.heard.contains("no saves of it any more") && app.life == nil && app.end() && app.saves().isEmpty)
            // Asked again the next time.
            let next = try App(folder, answers: [1])
            next.wait("the end") { $0.user.quits == 1 }
            #expect(next.end())
        }
    }

    /// Nothing can be read, and the user begins anew: what is there outlasts the new life.
    @Test func aNewLifeLeavesWhatCannotBeRead() throws {
        try withFolder { folder in
            let old = try leave(folder), looking = SaveStore(directory: folder), urls = try looking.entries().map(\.url)
            for url in urls { try harm(url) }
            let app = try App(folder, answers: [2])
            app.waitForLife()
            #expect(app.life != old && app.now { $0.user.heard.count } == 1)
            for _ in 0..<7 { app.autosave() }
            #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
            #expect(app.end())
        }
    }

    /// The saves belong to another life than the one that was here last.
    private func leaveOther(_ folder: URL) throws -> UUID {
        let other = try leave(folder)
        SettingsKeeper.beside(folder).change { $0.knownLife = .init(life: UUID(), seed: 77, tick: 1000) }
        return other
    }

    @Test func aNewLifeSetsTheOtherApart() throws {
        try withFolder { folder in
            let other = try leaveOther(folder), app = try App(folder, answers: [2])
            app.waitForLife()
            #expect(app.life != other && app.heard.contains("seed 77"))
            #expect(app.saves([.manual]).contains { (try? $0.meta.get())?.life == other })
            #expect(app.end())
        }
    }

    @Test func ifItCannotBeSetApartItIsNotLeft() throws {
        try withFolder { folder in
            let other = try leaveOther(folder), app = try App(folder)
            app.wait("the question") { $0.user.waiting != nil }
            app.session.keeper.store.watch = { if $0 == .halfWritten { throw SaveError.notWritten("a test") } }
            app.now {
                $0.user.answers = [1]
                $0.user.waiting?(2)
            }
            app.wait("the end") { $0.user.quits == 1 }
            #expect(app.life == nil && app.heard.contains("could not be set apart") && app.now { $0.user.heard.count } == 3, "asked again")
            app.session.keeper.store.watch = nil
            #expect(app.end() && app.furthest(other) == 300)
        }
    }

    @Test func aSaveCanBeChosenAndWhoeverChoosesNoneIsAskedAgain() throws {
        try withFolder { folder in
            let other = try leaveOther(folder), bad = try file(folder, "bad", ticks: 10), good = try file(folder, "earlier", ticks: 100, life: other)
            try harm(bad)
            let app = try App(folder, answers: [0, 0, 0], chosen: [nil, bad, good])
            app.waitForLife()
            #expect(app.life == other && app.tick == 100)
            #expect(app.now { $0.user.heard.filter { $0.hasPrefix("The life that was here cannot be found") }.count } == 3)
            #expect(app.heard.contains("This life could not be loaded"))
            for _ in 0..<7 { app.autosave() }
            #expect(app.furthest(other) == 300, "it had come further than what was chosen")
            #expect(app.end())
        }
    }

    // MARK: --load over what is there

    @Test func anotherLifeIsLoadedAndTheOneThatWasHereIsKept() throws {
        try withFolder { folder in
            let old = try leave(folder), new = UUID(), url = try file(folder, "new", seed: 3, ticks: 50, life: new)
            for _ in 0..<3 {
                let app = try App(folder, ["--load", url.path])
                app.waitForLife()
                #expect(app.life == new && app.heard.isEmpty)
                for _ in 0..<7 { app.autosave() }
                #expect(app.furthest(old) == 300 && app.end())
                #expect(app.saves([.manual]).filter { (try? $0.meta.get())?.tick == 50 && (try? $0.meta.get())?.sequence == nil }.count == 1, "one copy")
            }
        }
    }

    @Test func anEarlierStateIsLoadedAndTheLatestIsKept() throws {
        try withFolder { folder in
            let life = try leave(folder), app = try App(folder, ["--load", file(folder, "earlier", ticks: 50, life: life).path])
            app.waitForLife()
            #expect(app.tick == 50 && app.saves([.manual]).contains { (try? $0.meta.get())?.tick == 300 })
            for _ in 0..<7 { app.autosave() }
            #expect(app.furthest(life) == 300 && app.end())
        }
    }

    @Test func withLoadTheDoubtsAreToldToo() throws {
        try withFolder { folder in
            _ = try leave(folder)
            let url = try file(folder, "new", seed: 3, ticks: 50), entries = try SaveStore(directory: folder).entries()
            for entry in entries { try harm(entry.url) }
            let app = try App(folder, ["--load", url.path])
            app.waitForLife()
            #expect(app.tick == 50 && app.heard.contains(entries[0].url.lastPathComponent), "all are damaged")
            #expect(app.end())
            try harm(app.saves([.autosave])[0].url)
            let next = try App(folder, ["--load", url.path])
            next.waitForLife()
            #expect(next.heard.contains("cannot be loaded, and are left as they are") && next.end(), "some are")
        }
    }

    @Test func whatCannotBeLoadedBeginsNothing() throws {
        try withFolder { folder in
            let life = try leave(folder), app = try App(folder, ["--load", folder.appendingPathComponent("nowhere.morpho").path])
            app.wait("the end") { $0.user.quits == 1 }
            #expect(app.life == nil && app.heard.contains("could not be loaded") && app.end() && app.furthest(life) == 300)
        }
    }

    // MARK: Another life

    @Test func aLifeIsSavedBeforeItIsLeft() throws {
        try withFolder { folder in
            let app = try App(folder), url = try file(folder, "new", seed: 3, ticks: 50)
            app.waitForLife()
            let first = app.life!
            app.now { $0.session.go(to: url) }
            app.wait("the other life") { $0.session.runner!.life != first }
            #expect(app.saves([.manual]).contains { (try? $0.meta.get())?.life == first } && app.heard.isEmpty)
            #expect(app.stagehand.queue.sync { app.stagehand.log.prefix(3) } == ["show", "dark", "show"])
            #expect(app.end())
        }
    }

    @Test func aLifeThatCannotBeSavedIsNotLeft() throws {
        try withFolder { folder in
            let app = try App(folder), url = try file(folder, "new", seed: 3, ticks: 50)
            app.waitForLife()
            let first = app.now { $0.session.runner! }
            // The other is in the store already.
            _ = try app.session.keeper.store.import(from: url, named: "new")
            app.session.keeper.store.watch = { if $0 == .halfWritten { throw SaveError.notWritten("a test") } }
            app.now { $0.session.go(to: url) }
            app.wait("word of it") { !$0.user.heard.isEmpty && !$0.session.isChanging }
            #expect(app.now { $0.session.runner === first } && app.heard.contains("could not be saved, so it was not left"))
            #expect(app.stagehand.queue.sync { app.stagehand.log } == ["show", "dark", "light"])
            app.session.keeper.store.watch = nil
            #expect(app.end())
        }
    }

    @Test func aDamagedLifeChangesNothing() throws {
        try withFolder { folder in
            let app = try App(folder), url = try file(folder, "bad", ticks: 50)
            try harm(url)
            app.waitForLife()
            let first = app.now { $0.session.runner! }
            app.now { $0.session.go(to: url) }
            app.wait("word of it") { !$0.user.heard.isEmpty }
            #expect(app.now { $0.session.runner === first && !$0.session.isChanging } && app.heard.contains("The present life goes on"))
            #expect(app.stagehand.queue.sync { app.stagehand.log } == ["show"] && app.end())
        }
    }

    /// What the user chooses while a life is on its way counts more than what was saved with it; otherwise that counts.
    /// The palette in use before is `.deepSea`, and to choose it once more is a choice as well.
    @Test(arguments: [(false, nil), (true, Palette.roseCopper), (true, .deepSea), (true, .moonlitPearl)])
    func whatWasChosenMeanwhileHolds(isChosen: Bool, palette: Palette?) throws {
        try withFolder { folder in
            let app = try App(folder)
            app.waitForLife()
            app.now { $0.session.choose(.development); $0.session.choose(.realTime); $0.session.choose(Palette.moonlitPearl); $0.session.pause(true) }
            app.now { $0.session.save() }
            app.wait("a save") { !$0.saves([.manual]).isEmpty }
            let url = app.saves([.manual])[0].url, first = app.life!
            var pauses = 0
            app.now {
                $0.session.choose(.interactive)
                $0.session.choose(.cinematic)
                $0.session.choose(Palette.deepSea)
                $0.session.onPause = { pauses += 1 }
                $0.session.go(to: url)
                if isChosen {
                    $0.session.choose(.exhibition)
                    $0.session.choose(.cinematic)
                }
                if let palette { $0.session.choose(palette) }
            }
            app.wait("the same life again") { !$0.session.isChanging }
            #expect(app.life == first && app.now { $0.session.quality } == (isChosen ? .exhibition : .development))
            #expect(app.now { $0.session.timeMode } == (isChosen ? .cinematic : .realTime))
            #expect(app.stagehand.queue.sync { app.stagehand.quality == (isChosen ? .exhibition : .development) && app.stagehand.stage!.timeMode == (isChosen ? .cinematic : .realTime) })
            #expect(isIn(palette ?? .moonlitPearl, app))
            // The life that was left was seen in Deep Sea to its end, whatever is chosen for the next.
            #expect(try app.saves([.manual]).map { try self.palette(in: $0) }.sorted { $0! < $1! } == ["deepSea", "moonlitPearl"])
            #expect(app.now { !$0.session.isPaused && pauses == 1 }, "whoever keeps the display awake has to know")
            #expect(app.end())
        }
    }

    // MARK: Saving and the end

    @Test func aFailureIsToldOnceAndTriedAgain() throws {
        try withFolder { folder in
            let app = try App(folder)
            app.waitForLife()
            app.session.keeper.store.watch = { _ in throw SaveError.notWritten("a test") }
            for _ in 0..<3 {
                app.now { $0.session.pass(1000) }
                app.session.keeper.close()
                usleep(100_000)
            }
            #expect(app.now { $0.user.heard.count } == 1 && app.saves().isEmpty)
            app.session.keeper.store.watch = nil
            app.autosave()
            #expect(app.end())
        }
    }

    @Test func atTheEndTheUserMayStayOrGoAnyway() throws {
        try withFolder { folder in
            let app = try App(folder, answers: [0, 1])
            app.waitForLife()
            app.session.keeper.store.watch = { _ in throw SaveError.notWritten("a test") }
            #expect(!app.end() && app.heard.contains("is lost"))
            #expect(app.stagehand.queue.sync { app.stagehand.log } == ["show", "dark", "light"])
            #expect(app.end())
            #expect(app.saves().isEmpty)
        }
    }

    /// Before there is any life there is nothing to save, and none comes afterwards.
    @Test func itMayEndWhileALifeIsGrowing() throws {
        try withFolder { folder in
            let app = try App(folder, ["--begin", "continuum"])
            #expect(app.end())
            usleep(300_000)
            #expect(app.life == nil && app.saves().isEmpty)
        }
    }

    // MARK: Another life

    /// Dials that were turned long ago shape a life that begins by itself, too. It is said where somebody is asked, and written down where nobody is.
    @Test func whatALifeWillBeBornWithIsSaid() throws {
        try withFolder { folder in
            let usual = try App(folder)
            usual.waitForLife()
            #expect(usual.now { $0.log.isEmpty } && usual.end())
        }
        try withFolder { folder in
            SettingsKeeper.beside(folder).change { $0.nextLife.set(6, for: LifeDial.all[0]) }
            let app = try App(folder)
            app.waitForLife()
            #expect(app.heard.isEmpty && app.now { $0.log.count == 1 && $0.log[0].contains("8, 13, 21") }, "\(app.now { $0.log })")
            #expect(app.end())
            for entry in app.saves() { try FileManager.default.removeItem(at: entry.url) }
            let next = try App(folder, answers: [2])
            next.waitForLife()
            #expect(next.heard.contains("cannot be found") && next.heard.contains("8, 13, 21"), "\(next.heard)")
            #expect(next.end())
        }
    }

    /// Asked first, with what is safe as the first answer; then the present life is saved by its name; and only then the new one begins, with what was set for it.
    @Test func aNewSeedLeavesTheOldLifeBehindSafely() throws {
        try withFolder { folder in
            let app = try App(folder, answers: [0, 1])
            app.waitForLife()
            let old = app.now { $0.session.runner! }
            app.now { app in
                app.session.adjust { $0.nextLife.set(6, for: LifeDial.all[0]) }
                app.session.beginAnother(seed: 77, .genesis)
            }
            // The first answer is to stay.
            #expect(app.now { $0.session.runner === old && !$0.session.isChanging } && app.saves([.manual]).isEmpty)
            #expect(app.heard.contains("Seed 77") && app.heard.contains("8, 13, 21"))
            var left = 0
            app.now { app in
                app.session.beforeLeaving = { left += 1; $0() }
                app.session.beginAnother(seed: 77, .genesis)
            }
            app.wait("the new life") { $0.session.runner !== old && !$0.session.isChanging }
            let new = app.now { $0.session.runner! }
            #expect(left == 1 && new.seed == 77 && new.life != old.life)
            let kept = app.saves([.manual])
            #expect(kept.count == 1 && kept[0].name.hasPrefix("Seed 2 at") && (try? kept[0].meta.get())?.life == old.life)
            // What it was born with is in its save, and it is what its seed and these say.
            app.autosave()
            let entry = try #require(app.saves([.autosave]).first), file = try SaveStore.load(entry.url)
            #expect(file.life == new.life && file.organism.config.firstThresholdIndex == 6 && file.organism.config.seed == 77)
            #expect(app.end() && left == 2)
        }
    }

    @Test func aNewSeedThatCannotLeaveSafelyDoesNotBegin() throws {
        try withFolder { folder in
            let app = try App(folder, answers: [1, 1])
            app.waitForLife()
            let old = app.now { $0.session.runner! }
            app.session.keeper.store.watch = { _ in throw SaveError.notWritten("the disk is full") }
            app.now { $0.session.beginAnother(seed: 77, .genesis) }
            app.wait("word of it") { !$0.session.isChanging }
            #expect(app.now { $0.session.runner === old } && app.heard.contains("nothing new has begun"))
            app.stagehand.queue.sync { #expect(app.stagehand.log.last == "light") }
            app.session.keeper.store.watch = nil
            #expect(app.end())
        }
    }

    /// Dials act at once on the stage and on the presentation, come back with the next start, and never touch the present life's own traits.
    @Test func dialsActAndAreRemembered() throws {
        try withFolder { folder in
            let app = try App(folder)
            app.waitForLife()
            app.now { $0.session.adjust { $0.look.set(0.2, for: LookDial.all[0]); $0.speeds.set(4, for: SpeedDial.life); $0.speeds.set(2, for: SpeedDial.camera) } }
            app.stagehand.queue.sync {
                #expect(app.stagehand.looks.map(\.skin.relief) == [0.75, 0.2])
                #expect(app.stagehand.stage?.speed == 4 && app.stagehand.stage?.cameraSpeed == 2 && app.stagehand.stage?.director.speed == 2)
            }
            #expect(app.end())
            let next = try App(folder)
            next.waitForLife()
            next.stagehand.queue.sync { #expect(next.stagehand.looks.map(\.skin.relief) == [0.2] && next.stagehand.stage?.speed == 4) }
            next.now { $0.session.adjust { $0.look = [:]; $0.speeds = [:] } }
            next.stagehand.queue.sync { #expect(next.stagehand.looks.last == LookConfig() && next.stagehand.stage?.speed == 1 && next.stagehand.stage?.cameraSpeed == 1) }
            #expect(next.end())
        }
    }

    // MARK: Palettes

    private func palette(in entry: SaveStore.Entry) throws -> String? {
        let render = try #require(try SaveStore.load(entry.url).render)
        return (try JSONSerialization.jsonObject(with: render) as? [String: Any])?["palette"] as? String
    }

    private func waitForLook(_ app: App, _ look: LookConfig) -> Bool { app.stagehand.queue.sync { app.stagehand.looks.last == look } }

    /// It is what is remembered, what is seen, and what the present life will be saved with.
    private func isIn(_ palette: Palette, _ app: App) -> Bool {
        app.now { $0.session.keeper.settings.value.palette } == palette && waitForLook(app, palette.look) && app.stagehand.queue.sync { app.stagehand.stage?.palette } == palette
    }

    /// A choice that was made while another life was on its way is for the present one if that does not come.
    @Test func aPaletteChosenForALifeThatDoesNotComeIsForTheOneThatStays() throws {
        try withFolder { folder in
            let broken = try file(folder, "broken", render: nil), app = try App(folder)
            try harm(broken)
            app.waitForLife()
            app.now { $0.session.go(to: broken); $0.session.choose(Palette.deepSea) }
            app.wait("the news") { !$0.user.heard.isEmpty && !$0.session.isChanging }
            #expect(isIn(.deepSea, app))
            // And it does not count for one that comes later.
            let pearl = try file(folder, "pearl", render: try saved(#","palette":"moonlitPearl""#))
            app.now { $0.session.go(to: pearl) }
            app.waitForLife()
            #expect(isIn(.moonlitPearl, app) && app.end())
        }
    }

    /// Chosen, it acts at once, is remembered, and goes into the save. The organism has no part in it.
    @Test func aPaletteIsChosenRememberedAndSaved() throws {
        try withFolder { folder in
            let app = try App(folder)
            app.waitForLife()
            #expect(waitForLook(app, LookConfig()))
            app.now { $0.session.choose(Palette.deepSea); $0.session.adjust { $0.look.set(1.5, for: LookDial.all.first { $0.id == "glow" }!) } }
            #expect(waitForLook(app, ["glow": 1.5].look(on: .deepSea)))
            app.autosave()
            #expect(try palette(in: #require(app.saves([.autosave]).first)) == "deepSea")
            #expect(app.end())
            let next = try App(folder)
            next.waitForLife()
            #expect(next.heard.isEmpty && next.now { $0.session.keeper.settings.value.palette } == .deepSea && waitForLook(next, ["glow": 1.5].look(on: .deepSea)))
            #expect(next.end())
            // What was asked for at the start comes first, and is what is remembered from then on.
            let asked = try App(folder, ["--palette", "roseCopper"])
            asked.waitForLife()
            #expect(asked.now { $0.session.keeper.settings.value.palette } == .roseCopper && waitForLook(asked, ["glow": 1.5].look(on: .roseCopper)))
            #expect(asked.end() && SettingsKeeper.beside(folder).value.palette == .roseCopper)
        }
    }

    /// What a save says of the presentation, with this about the palette.
    private func saved(_ palette: String) throws -> String {
        #"{"version":1,"time":"realTime","temporal":\#(String(decoding: try JSONEncoder().encode(TemporalDirector()), as: UTF8.self))\#(palette)}"#
    }

    private func file(_ folder: URL, _ name: String, render: String?) throws -> URL {
        let url = folder.deletingLastPathComponent().appendingPathComponent(name + ".morpho")
        try SaveFile(organism: grown(seed: 1, ticks: 200), life: UUID(), render: render.map { Data($0.utf8) }).encode().write(to: url)
        return url
    }

    /// A life brings its palette with it. One from before there were palettes is Ivory and Amber.
    @Test func aLoadedLifeBringsItsPalette() throws {
        try withFolder { folder in
            let pearl = try file(folder, "pearl", render: try saved(#","palette":"moonlitPearl""#)), old = try file(folder, "old", render: try saved("")), bare = try file(folder, "bare", render: nil)
            let strange = try file(folder, "strange", render: try saved(#","palette":"Sunken Neon""#))
            let app = try App(folder, ["--palette", "livingOpal"])
            app.waitForLife()
            func go(_ url: URL) { app.now { $0.session.go(to: url) }; app.waitForLife() }
            func isIn(_ palette: Palette) -> Bool { self.isIn(palette, app) }
            #expect(isIn(.livingOpal))
            go(pearl)
            #expect(isIn(.moonlitPearl))
            go(old)
            #expect(isIn(.ivoryAmber))
            app.now { $0.session.choose(Palette.deepSea) }
            #expect(isIn(.deepSea))
            go(bare)
            #expect(isIn(.ivoryAmber) && app.heard.isEmpty)
            // One that nobody knows: the life is there all the same, with everything else that was saved, and it is said.
            app.now { $0.session.choose(Palette.deepSea); $0.session.choose(.cinematic) }
            go(strange)
            #expect(isIn(.ivoryAmber) && app.now { $0.session.timeMode } == .realTime)
            #expect(app.heard.contains("Sunken Neon") && app.heard.contains("Ivory and Amber"))
            // What is no name at all takes nothing else with it either.
            for (index, nonsense) in ["7", "true", #"{"a":[1]}"#].enumerated() {
                let odd = try file(folder, "odd \(index)", render: try saved(#","palette":\#(nonsense)"#))
                app.now { $0.session.choose(Palette.deepSea); $0.session.choose(.cinematic); $0.user.heard = [] }
                go(odd)
                #expect(isIn(.ivoryAmber) && app.now { $0.session.timeMode } == .realTime, "\(nonsense)")
                #expect(app.heard.contains("palette") && app.heard.contains("Ivory and Amber"), "\(nonsense): \(app.heard)")
            }
            // Another life begins in what is in use.
            app.now { $0.session.choose(Palette.roseCopper); $0.user.answers = [1]; $0.session.beginAnother(seed: 5, .genesis) }
            app.wait("the new one") { $0.session.runner?.seed == 5 }
            #expect(isIn(.roseCopper))
            #expect(app.end())
        }
    }
}
