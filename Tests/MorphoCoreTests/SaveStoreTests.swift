import Foundation
import Testing
@testable import MorphoCore

/// The store is only ever given temporary directories here.
@Suite struct SaveStoreTests {
    private struct Interruption: Error {}
    private static let life = PersistenceTests.life, other = UUID()

    /// A store in a directory of its own, which goes when the test is over.
    private func withStore(_ limits: SaveStore.Limits = .init(), _ body: (SaveStore) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("store-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(SaveStore(directory: directory, limits: limits))
    }

    /// An organism of this many steps, saved at this time.
    private func save(ticks: Int, at time: Double = 0, note: String = "", seed: UInt64 = 1, life: UUID = Self.life) -> FrozenSave {
        let organism = Organism(seed: seed, config: .standard)
        organism.advance(ticks: ticks)
        return SaveFile(organism: organism, life: life)
            .frozen(savedAt: Date(timeIntervalSinceReferenceDate: time), note: note)
    }

    private func names(_ url: URL) -> [String] { (try? SafeFile.names(in: url)) ?? [] }

    private func damage(_ url: URL) throws {
        var data = try Data(contentsOf: url)
        data[data.count - 9] ^= 0x10
        try data.write(to: url)
    }

    @Test func aManualSaveComesBackAndIsNeverReplacedUnasked() throws {
        try withStore { store in
            #expect(names(store.directory) == [])
            let url = try store.save(save(ticks: 30), named: "Première nuit")
            #expect(try SaveStore.load(url).organism.tick == 30)
            let before = try Data(contentsOf: url)
            #expect(throws: SaveError.alreadyExists("Première nuit.morpho")) {
                try store.save(save(ticks: 40), named: "Première nuit")
            }
            #expect(try Data(contentsOf: url) == before)
            try store.save(save(ticks: 40), named: "Première nuit", replacing: true)
            #expect(try SaveStore.load(url).organism.tick == 40)
            #expect(names(url.deletingLastPathComponent()) == ["Première nuit.morpho"])
            for name in ["", ".hidden", "../elsewhere", "a/b", "a:b", "a\nb", String(repeating: "x", count: 300)] {
                #expect(throws: SaveError.invalidName(name)) { try store.save(save(ticks: 1), named: name) }
            }
        }
    }

    @Test func aBrokenOffWriteLeavesWhatWasThere() throws {
        try withStore { store in
            let url = try store.save(save(ticks: 30), named: "one")
            let auto = try store.autosave(save(ticks: 31, at: 1))
            for moment in [SafeFile.Moment.begun, .halfWritten, .written] {
                store.watch = { if $0 == moment { throw Interruption() } }
                #expect(throws: Interruption.self) { try store.save(save(ticks: 50), named: "one", replacing: true) }
                #expect(throws: Interruption.self) { try store.save(save(ticks: 50), named: "two") }
                #expect(throws: Interruption.self) { try store.autosave(save(ticks: 50)) }
            }
            store.watch = nil
            #expect(try SaveStore.load(url).organism.tick == 30 && SaveStore.load(auto).organism.tick == 31)
            #expect(try store.entries().count == 2)

            // A program that ends in the midst of it leaves its unfinished file, which nobody takes for a save.
            let remains = auto.deletingLastPathComponent().appendingPathComponent(SafeFile.unfinished + "x.morpho")
            try Data(contentsOf: auto).prefix(1000).write(to: remains)
            #expect(try store.entries().count == 2)
            #expect(try store.recover()?.file.organism.tick == 31)
            _ = try store.beginSession()
            #expect(!FileManager.default.fileExists(atPath: remains.path))
            #expect(try store.entries().count == 2)
        }
    }

    @Test func whatCannotBeWrittenIsReported() throws {
        try withStore { store in
            // A file is in the way of the directory.
            try Data([1]).write(to: store.directory)
            func isNotWritten(_ body: () throws -> Void) -> Bool {
                do { try body() } catch SaveError.notWritten { return true } catch {}
                return false
            }
            #expect(isNotWritten { try store.save(save(ticks: 1), named: "a") })
            #expect(isNotWritten { try store.autosave(save(ticks: 1)) })
            #expect(isNotWritten { try store.appendArchive(records(0..<1), life: Self.life) })
            #expect(try Data(contentsOf: store.directory) == Data([1]))
        }
        #expect(throws: SaveError.self) { try SaveStore.load(URL(fileURLWithPath: "/nowhere/at/all.morpho")) }
        do { _ = try SaveStore.load(URL(fileURLWithPath: "/nowhere/at/all.morpho")) } catch SaveError.unreadable {} catch {
            Issue.record("\(error)")
        }
    }

    /// Nobody should find out only when it is needed that a save cannot be loaded.
    @Test func aLifeThatCouldNotBeLoadedIsNotSaved() throws {
        try withStore { store in
            var config = SimConfig.standard
            config.yolk = .infinity
            let save = SaveFile(organism: Organism(seed: 1, config: config), life: Self.life).frozen()
            #expect(throws: SaveError.corrupt("configuration: yolk")) { try store.save(save, named: "a") }
            #expect(throws: SaveError.corrupt("configuration: yolk")) { try store.autosave(save) }
            let left = try store.entries()
            #expect(left.isEmpty)
        }
    }

    @Test func autosavesGoRoundAndTouchNothingElse() throws {
        var limits = SaveStore.Limits()
        limits.autosaves = 3
        try withStore(limits) { store in
            let manual = try store.save(save(ticks: 5), named: "autosave-00000001"), snapshot = try store.snapshot(save(ticks: 6))
            var folder = store.directory
            for step in 1...8 {
                folder = try store.autosave(save(ticks: step, at: Double(step))).deletingLastPathComponent()
                if step == 2 { try Data([1]).write(to: folder.appendingPathComponent("mine.morpho")) }
            }
            #expect(names(folder) == ["autosave-00000008.morpho", "autosave-00000009.morpho", "autosave-00000010.morpho",
                                      "mine.morpho"])
            #expect(try store.entries([.autosave]).map { try? $0.meta.get().tick } == [8, 7, 6])
            #expect(FileManager.default.fileExists(atPath: manual.path) && FileManager.default.fileExists(atPath: snapshot.path))
            // All saves are counted together, and the first two were of other kinds. Another store in
            // the same place, as after a restart, goes on counting.
            let next = try SaveStore(directory: store.directory, limits: limits).autosave(save(ticks: 9, at: 9))
            #expect(next.lastPathComponent == "autosave-00000011.morpho")
        }
    }

    @Test func snapshotsStaySpreadOverTheWholeLife() throws {
        var limits = SaveStore.Limits()
        limits.snapshots = 6
        try withStore(limits) { store in
            for step in 1...40 { try store.snapshot(save(ticks: step, at: Double(step))) }
            let ticks = try store.entries([.snapshot]).compactMap { try? $0.meta.get().tick }.reversed().map { $0 }
            #expect(ticks.count == 6 && ticks.first == 1 && ticks.last == 40)
            let gaps = zip(ticks, ticks.dropFirst()).map { $1 - $0 }
            #expect(gaps.max()! <= 16, "\(ticks)")
        }
    }

    private enum Harm: CaseIterable { case newer, description, content, cut }

    private func harm(_ url: URL, _ harm: Harm) throws {
        var data = try Data(contentsOf: url)
        switch harm {
        case .newer: data[8] = 200
        case .description: data[30] ^= 1
        case .content: data[data.count - 9] ^= 0x10
        case .cut: data = data.prefix(data.count / 2)
        }
        try data.write(to: url)
    }

    /// It may be a good life that only a later version of this program can read. And the ring turns all the same.
    @Test(arguments: [SaveStore.Kind.autosave, .snapshot])
    func whatCannotBeReadIsNeverThinnedOut(kind: SaveStore.Kind) throws {
        var limits = SaveStore.Limits()
        (limits.autosaves, limits.snapshots) = (3, 3)
        try withStore(limits) { store in
            func add(_ ticks: Int) throws -> URL { kind == .autosave ? try store.autosave(save(ticks: ticks)) : try store.snapshot(save(ticks: ticks)) }
            var harmed: [URL] = []
            for (index, how) in Harm.allCases.enumerated() {
                harmed.append(try add(10 * index + 1))
                try harm(harmed.last!, how)
                _ = try add(10 * index + 2)
            }
            let before = try harmed.map { try Data(contentsOf: $0) }
            for step in 0..<12 { _ = try add(100 + step) }
            #expect(harmed.map { try? Data(contentsOf: $0) } == before)
            let sound = try store.entries([kind]).filter { (try? SaveStore.load($0.url)) != nil }
            // One whose description is good is only found out when it is its turn to go, and until then has a place in the ring. The first
            // snapshot never has a turn.
            #expect(sound.count == (kind == .autosave ? 3 : 2), "it neither grows nor stops")
            #expect(try store.recover()?.file.organism.tick == 111)
        }
    }

    /// Whoever goes back to an earlier state of a life, or to another life, does not lose how far this one had come.
    @Test(arguments: [SaveStore.Kind.autosave, .snapshot])
    func theFurthestStateOfALifeStaysUntilItIsReachedAgain(kind: SaveStore.Kind) throws {
        var limits = SaveStore.Limits()
        (limits.autosaves, limits.snapshots) = (3, 3)
        try withStore(limits) { store in
            func add(_ ticks: Int, _ life: UUID = Self.life) throws { _ = kind == .autosave ? try store.autosave(save(ticks: ticks, life: life)) : try store.snapshot(save(ticks: ticks, life: life)) }
            func ticks(_ life: UUID = Self.life) throws -> [Int] { try store.entries([kind]).compactMap { try? $0.meta.get() }.filter { $0.life == life }.map(\.tick) }
            try add(5, Self.other)
            for tick in [80, 90] { try add(tick) }
            for tick in 10..<20 { try add(tick) }
            #expect(try ticks().contains(90) && ticks().contains(19) && ticks(Self.other) == [5])
            #expect(try ticks().count <= 4, "the ring, and what it may not touch")
            // From here on nothing is lost with it.
            for tick in 91..<97 { try add(tick) }
            #expect(try ticks().max() == 96 && ticks(Self.other) == [5])
            #expect(try ticks().count <= 3)
            if kind == .autosave { #expect(try ticks() == [96, 95, 94]) }
        }
    }

    /// The save is there and was read again. That the ring could not be thinned out is a matter for the next time.
    @Test(arguments: [SaveStore.Kind.autosave, .snapshot])
    func whatCannotBeThinnedOutIsNoFailureOfTheSave(kind: SaveStore.Kind) throws {
        var limits = SaveStore.Limits()
        (limits.autosaves, limits.snapshots) = (2, 2)
        try withStore(limits) { store in
            func add(_ ticks: Int) throws -> URL { kind == .autosave ? try store.autosave(save(ticks: ticks)) : try store.snapshot(save(ticks: ticks)) }
            for ticks in 1...2 { _ = try add(ticks) }
            try store.save(save(ticks: 1), named: "by hand")
            let folder = store.directory.appendingPathComponent(SaveStore.Kind.manual.rawValue).path
            func open(_ mode: Int) { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder) }
            defer { open(0o755) }
            // From when it is in its place the others cannot be looked through.
            store.watch = { if $0 == .placed { open(0) } }
            let url = try add(3)
            open(0o755)
            store.watch = nil
            #expect(try SaveStore.load(url).organism.tick == 3)
            #expect(try store.entries([kind]).count == 3)
            _ = try add(4)
            #expect(try store.entries([kind]).count == 2)
        }
    }

    /// What is further, but cannot be loaded, is no reason to let the last that can be go.
    @Test func aDamagedStateDoesNotStandInForAnEarlierOne() throws {
        var limits = SaveStore.Limits()
        limits.autosaves = 1
        try withStore(limits) { store in
            let good = try store.autosave(save(ticks: 50)), later = try store.save(save(ticks: 60), named: "later")
            try damage(later)
            for tick in 10..<14 { try store.autosave(save(ticks: tick)) }
            #expect(try SaveStore.load(good).organism.tick == 50)
        }
    }

    @Test func recoveryTakesTheNewestThatIsSound() throws {
        try withStore { store in
            #expect(try store.recover() == nil)
            try store.save(save(ticks: 10, at: 100), named: "early")
            try store.snapshot(save(ticks: 20, at: 200))
            let third = try store.autosave(save(ticks: 30, at: 300)), fourth = try store.autosave(save(ticks: 40, at: 400))
            var found = try #require(try store.recover())
            #expect(found.file.organism.tick == 40 && found.skipped.isEmpty && found.entry.kind == .autosave)

            // Damage to the newest is passed over, and told of.
            try damage(fourth)
            found = try #require(try store.recover())
            #expect(found.file.organism.tick == 30 && found.skipped.map(\.name) == [fourth.lastPathComponent])
            let half = try Data(contentsOf: third)
            try half.prefix(half.count / 2).write(to: third)
            found = try #require(try store.recover())
            #expect(found.file.organism.tick == 20 && found.skipped.contains { $0.error == .truncated })
            #expect(found.skipped.count == 2 && found.entry.kind == .snapshot)

            // A manual save made since is newer than all of them.
            try store.save(save(ticks: 50, at: 500), named: "late")
            #expect(try store.recover()?.file.organism.tick == 50)

            // Even if the clock was set back in between, the later autosave counts as later.
            try store.autosave(save(ticks: 60, at: 600))
            try store.autosave(save(ticks: 70, at: 7))
            #expect(try store.recover()?.file.organism.tick == 70)
        }
    }

    /// What cannot be looked into is not empty.
    @Test func aStoreThatCannotBeReadIsNotAnEmptyOne() throws {
        try withStore { store in
            let folder = try store.autosave(save(ticks: 10)).deletingLastPathComponent()
            for place in [folder, store.directory] {
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: place.path)
                defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path) }
                do {
                    let found = try store.recover()
                    Issue.record("no error, and \(found == nil ? "nothing" : "something") found")
                } catch SaveError.unreadable {}
                #expect(throws: SaveError.self) { try store.entries() }
                #expect(throws: SaveError.self) { try store.autosave(save(ticks: 11)) }
                if place == store.directory {
                    #expect(throws: SaveError.self) { try store.archivedBranches(life: Self.life) }
                }
            }
            #expect(try store.recover()?.file.organism.tick == 10)
        }
    }

    @Test func recoveryLooksAtFilesWithoutANumberToo() throws {
        try withStore { store in
            let url = try store.autosave(save(ticks: 10))
            let copy = url.deletingLastPathComponent().appendingPathComponent("autosave-00000001 copy.morpho")
            try FileManager.default.moveItem(at: url, to: copy)
            #expect(try store.recover()?.file.organism.tick == 10)
            try damage(copy)
            #expect(throws: SaveError.nothingRecoverable([copy.lastPathComponent: .corrupt("checksum of a section")])) {
                try store.recover()
            }
        }
    }

    /// The clock on the wall was wrong for a while. That must not outlast the save it was made with.
    @Test(arguments: [SaveStore.Kind.snapshot, .manual])
    func aClockThatWasAheadDoesNotHoldRecoveryBack(kind: SaveStore.Kind) throws {
        try withStore { store in
            let early = save(ticks: 20, at: 1e9)
            if kind == .manual { try store.save(early, named: "ahead") } else { try store.snapshot(early) }
            #expect(try store.recover()?.file.organism.tick == 20)
            for step in 30...37 { try store.autosave(save(ticks: step, at: Double(step))) }
            #expect(try store.recover()?.file.organism.tick == 37)
            try store.snapshot(save(ticks: 50, at: 50))
            #expect(try store.recover()?.file.organism.tick == 50)
            try store.autosave(save(ticks: 60, at: 60))
            #expect(try store.recover()?.file.organism.tick == 60)
            try store.save(save(ticks: 70, at: 7), named: "late")
            #expect(try store.recover()?.file.organism.tick == 70)
        }
    }

    @Test func enormousNumbersInNamesAreIgnored() throws {
        try withStore { store in
            let first = try store.autosave(save(ticks: 10, at: 1)), folder = first.deletingLastPathComponent()
            for name in ["autosave-9223372036854775807", "autosave-99999999999999999999", "autosave-1125899906842624"] {
                try Data([1]).write(to: folder.appendingPathComponent(name + ".morpho"))
            }
            #expect(try store.autosave(save(ticks: 20, at: 2)).lastPathComponent == "autosave-00000002.morpho")
            #expect(try store.recover()?.file.organism.tick == 20)
        }
    }

    /// The largest number that a name may have by itself. The store goes on counting from there.
    @Test(arguments: [1 << 40, 1 << 40 - 1])
    func aNumberAtTheLimitDoesNotStopSaving(number: Int) throws {
        var limits = SaveStore.Limits()
        limits.autosaves = 3
        try withStore(limits) { store in
            let folder = try store.autosave(save(ticks: 10)).deletingLastPathComponent()
            try Data([1]).write(to: folder.appendingPathComponent("autosave-\(number).morpho"))
            for step in 1...6 {
                try store.autosave(save(ticks: 10 + step))
                #expect(try store.recover()?.file.organism.tick == 10 + step)
            }
            // The ring still turns, and nothing of it is taken for a stranger's.
            #expect(names(folder) == [0, 4, 5, 6].map { "autosave-\(number + $0).morpho" }, "and what cannot be read stays")
            // The latest is damaged: the next does not get its name.
            try damage(folder.appendingPathComponent("autosave-\(number + 6).morpho"))
            var file = try Data(contentsOf: folder.appendingPathComponent("autosave-\(number + 6).morpho"))
            file[30] ^= 1
            try file.write(to: folder.appendingPathComponent("autosave-\(number + 6).morpho"))
            try store.autosave(save(ticks: 30))
            #expect(try store.recover()?.file.organism.tick == 30)
        }
    }

    /// Never a fresh organism in place of a lost one.
    @Test func recoveryFailsAloudIfNothingIsSound() throws {
        try withStore { store in
            let a = try store.save(save(ticks: 10), named: "a"), b = try store.autosave(save(ticks: 10))
            try damage(a)
            try Data().write(to: b)
            #expect(throws: SaveError.nothingRecoverable(["a.morpho": .corrupt("checksum of a section"),
                                                          "autosave-00000002.morpho": .truncated])) { try store.recover() }
            // Their descriptions fail, or not, each by itself.
            #expect(try store.entries().count == 2)
        }
    }

    @Test func aSessionThatBrokeOffIsNoticed() throws {
        try withStore { store in
            #expect(try store.beginSession() == false)
            try store.endSession()
            // A store that is gone without having ended its session, like a program that crashed.
            #expect(try SaveStore(directory: store.directory).beginSession() == false)
            #expect(try store.beginSession() == true)
            try store.endSession()
            try store.endSession()
            #expect(try store.beginSession() == false)
        }
    }

    /// The marker is there, only not confirmed: that is no reason to refuse to begin, nor for the next
    /// start to speak of a session that broke off.
    @Test func aSessionBeginsAlsoIfItsMarkerIsNotSecured() throws {
        try withStore { store in
            store.watch = { if $0 == .placed { throw SaveError.notSecured("a test") } }
            #expect(try store.beginSession() == false)
            store.watch = nil
            #expect(names(store.directory).contains("session.open"))
            #expect(throws: SaveError.inUse) { try SaveStore(directory: store.directory).beginSession() }
            try store.autosave(save(ticks: 1))
            try store.endSession()
            #expect(try store.beginSession() == false)
        }
    }

    @Test func aSecondSessionIsRefusedAndChangesNothing() throws {
        try withStore { store in
            _ = try store.beginSession()
            let url = try store.autosave(save(ticks: 10)), folder = url.deletingLastPathComponent()
            try Data([1]).write(to: folder.appendingPathComponent(SafeFile.unfinished + "x"))
            let before = names(folder) + names(store.directory)
            let second = SaveStore(directory: store.directory)
            #expect(throws: SaveError.inUse) { try second.beginSession() }
            #expect(throws: SaveError.inUse) { try store.beginSession() }
            #expect(throws: SaveError.inUse) { try second.autosave(save(ticks: 11)) }
            #expect(throws: SaveError.inUse) { try second.save(save(ticks: 11), named: "a") }
            #expect(throws: SaveError.inUse) { try second.import(from: url, named: "a") }
            #expect(throws: SaveError.inUse) { try second.appendArchive(records(1..<2), life: Self.life) }
            // Not its session to end.
            try second.endSession()
            #expect(names(folder) + names(store.directory) == before)
            #expect(try second.recover()?.file.organism.tick == 10)
            try store.endSession()
            #expect(try second.beginSession() == false)
            #expect(names(folder) == [url.lastPathComponent])
        }
    }

    /// Another process that has the lock, and then is killed.
    @Test func theLockGoesWithItsProcess() throws {
        try withStore { store in
            try store.autosave(save(ticks: 10))
            let holder = Process(), output = Pipe()
            holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            holder.arguments = ["-e", "use Fcntl ':flock'; open(F, '>>', $ARGV[0]); flock(F, LOCK_EX); $| = 1; print 'x'; sleep 60",
                                store.directory.appendingPathComponent("session.lock").path]
            holder.standardOutput = output
            try holder.run()
            defer { holder.terminate() }
            #expect(output.fileHandleForReading.readData(ofLength: 1) == Data("x".utf8))
            #expect(throws: SaveError.inUse) { try store.beginSession() }
            kill(holder.processIdentifier, SIGKILL)
            holder.waitUntilExit()
            #expect(try store.beginSession() == false)
        }
    }

    /// Whatever has it for a moment only, like a child of this process that has not yet become the program it is to be, is waited for.
    @Test func aLockHeldForAMomentIsWaitedFor() throws {
        try withStore { store in
            let file = store.directory.appendingPathComponent("session.lock")
            var held: FileLock? = try FileLock(file)
            let release = DispatchQueue(label: "release")
            release.asyncAfter(deadline: .now() + 0.02) { held = nil }
            let clock = ContinuousClock(), begin = clock.now
            // Far more time than it takes, for a machine that is busy.
            _ = try FileLock(file, patience: 20)
            #expect(begin.duration(to: clock.now) >= .milliseconds(15))
            release.sync { #expect(held == nil) }
        }
    }

    /// One that is really in use is refused all the same, and nobody waits long to be told.
    @Test func aLockThatIsKeptIsRefusedPromptly() throws {
        try withStore { store in
            #expect(try store.beginSession() == false)
            let other = SaveStore(directory: store.directory), clock = ContinuousClock()
            let waits = (0..<5).map { _ in clock.measure { #expect(throws: SaveError.inUse) { try other.beginSession() } } }
            #expect(waits.min()! >= .milliseconds(30) && waits.min()! < .milliseconds(250), "\(waits)")
            try store.endSession()
            #expect(try other.beginSession() == false)
        }
    }

    @Test func manyThreadsMaySaveAtOnce() throws {
        try withStore { store in
            let save = save(ticks: 10)
            DispatchQueue.concurrentPerform(iterations: 24) { index in
                if index % 3 == 0 { _ = try? store.recover() } else { _ = try? store.snapshot(save) }
            }
            let numbers = try store.entries().compactMap(\.sequence)
            #expect(numbers == Array((1...16).reversed()))
        }
    }

    /// Bringing a file here does not make it the state that the life here goes on from.
    @Test func anImportDoesNotOvertakeTheLifeThatGoesOn() throws {
        try withStore { store in
            let foreign = SaveStore(directory: store.directory.appendingPathComponent("foreign"))
            for step in 1...4 { try foreign.autosave(save(ticks: step)) }
            let source = try foreign.save(save(ticks: 90, at: 1e9, note: "far"), named: "far")
            #expect(try SaveStore.load(source).meta?.sequence == 5)
            try store.autosave(save(ticks: 10, at: 1))
            let imported = try SaveStore.load(try store.import(from: source, named: "far"))
            #expect(imported.meta?.sequence == nil && imported.meta?.savedAt == Date(timeIntervalSinceReferenceDate: 1e9))
            #expect(imported.life == Self.life)
            #expect(try store.recover()?.file.organism.tick == 10)
            try FileManager.default.removeItem(at: store.directory.appendingPathComponent("Autosaves"))
            #expect(try store.recover()?.file.organism.tick == 90)
        }
    }

    @Test func whatWasWrittenCanBeVerified() throws {
        try withStore { store in
            let kept = save(ticks: 600, at: 5, note: "kept"), url = try store.autosave(kept)
            try SaveStore.verify(url, against: kept)
            let organism = Organism(seed: 1, config: .standard)
            organism.advance(ticks: 600)
            let date = Date(timeIntervalSinceReferenceDate: 5), unlike = SaveError.corrupt("not what was saved")
            func verify(_ file: SaveFile) throws { try SaveStore.verify(url, against: file.frozen(savedAt: date, note: "kept")) }
            try verify(SaveFile(organism: organism, life: Self.life))
            #expect(throws: unlike) { try verify(SaveFile(organism: organism, life: Self.other)) }
            #expect(throws: unlike) { try verify(SaveFile(organism: organism, life: Self.life, camera: Data())) }
            // Something that the description does not show.
            _ = organism.drainArchive()
            organism.economy.yolk = organism.economy.yolk.nextUp
            #expect(throws: unlike) { try verify(SaveFile(organism: organism, life: Self.life)) }
            try damage(url)
            #expect(throws: SaveError.corrupt("checksum of a section")) { try SaveStore.verify(url, against: kept) }
        }
    }

    @Test func enormousFilesAreNotRead() throws {
        try withStore { store in
            let url = try store.save(save(ticks: 1), named: "a"), folder = url.deletingLastPathComponent()
            // Takes no room on the disk.
            let size = SaveContainer.longestFile + 1, file = try FileHandle(forWritingTo: url)
            try file.truncate(atOffset: UInt64(size))
            try file.close()
            #expect(throws: SaveError.corrupt("\(size) bytes long")) { try SaveStore.load(url) }
            // Nor is a pipe, which would keep everybody waiting.
            #expect(mkfifo(folder.appendingPathComponent("b.morpho").path, 0o644) == 0)
            #expect(throws: SaveError.unreadable("not a file")) { try SaveStore.load(folder.appendingPathComponent("b.morpho")) }
            #expect(throws: SaveError.self) { try store.recover() }
            // What could not be loaded is not saved either.
            let huge = SaveFile(organism: Organism(seed: 1, config: .standard), life: Self.life, camera: Data(count: SaveContainer.longest))
            do { try store.autosave(huge.frozen()) } catch SaveError.notWritten {}
            let left = try store.entries([.autosave])
            #expect(left.isEmpty)
        }
    }

    // MARK: On the disk

    @Test func newDirectoriesAreSettledFromTheTopDown() throws {
        try withStore { store in
            let base = FileManager.default.temporaryDirectory.standardizedFileURL
            let deep = store.directory.appendingPathComponent("a/b", isDirectory: true)
            let changed = try SafeFile.makeDirectory(deep).map(\.standardizedFileURL.path)
            #expect(changed == [base.path, store.directory.standardizedFileURL.path,
                                store.directory.appendingPathComponent("a").standardizedFileURL.path])
            #expect(try SafeFile.makeDirectory(deep) == [])
        }
    }

    /// `notSecured` says that the file is in its place. So it must be, also where a directory had to be made for it first.
    @Test func whatIsNotSecuredIsThere() throws {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("place-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        // May be written to, but not be opened to settle it.
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: place.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path)
            try? FileManager.default.removeItem(at: place)
        }
        func isNotSecured(_ body: () throws -> Void) -> Bool {
            do { try body() } catch SaveError.notSecured { return true } catch {}
            return false
        }
        #expect(isNotSecured { try SafeFile.write(Data([1, 2]), to: place.appendingPathComponent("one/file"), replacing: false) })
        #expect(try Data(contentsOf: place.appendingPathComponent("one/file")) == Data([1, 2]))
        let store = SaveStore(directory: place.appendingPathComponent("two"))
        #expect(isNotSecured { try store.save(save(ticks: 7), named: "a") })
        #expect(try store.recover()?.file.organism.tick == 7)
        // A session can begin where nothing has been saved yet, and tells of it only when something is.
        let third = SaveStore(directory: place.appendingPathComponent("three"))
        #expect(try third.beginSession() == false)
        #expect(isNotSecured { try third.autosave(save(ticks: 8)) })
        #expect(try third.recover()?.file.organism.tick == 8)
    }

    /// A snapshot counts only once it has been read again and compared.
    @Test func aSnapshotThatDoesNotComeBackIsNoSnapshot() throws {
        var limits = SaveStore.Limits()
        limits.snapshots = 2
        try withStore(limits) { store in
            for step in 1...2 { try store.snapshot(save(ticks: step)) }
            let folder = store.directory.appendingPathComponent("Snapshots"), before = names(folder)
            store.watch = { moment in
                guard moment == .placed else { return }
                try self.damage(folder.appendingPathComponent(self.names(folder).last!))
            }
            #expect(throws: SaveError.corrupt("checksum of a section")) { try store.snapshot(save(ticks: 3)) }
            #expect(names(folder) == before)
            store.watch = nil
            try store.snapshot(save(ticks: 4))
            #expect(try store.recover()?.file.organism.tick == 4)
        }
    }

    @Test func whatCannotBeSettledIsReported() throws {
        #expect([ENOTSUP, ENOTTY, EINVAL].allSatisfy(SafeFile.isUnsupported))
        #expect(![EIO, ENOSPC, EBADF, EDQUOT, EROFS].contains(where: SafeFile.isUnsupported))
        #expect(throws: SaveError.self) { try SafeFile.settle(-1) }
        try withStore { store in
            func isNotSecured(_ body: () throws -> Void) -> Bool {
                do { try body() } catch SaveError.notSecured { return true } catch {}
                return false
            }
            #expect(isNotSecured { try SafeFile.settleDirectory(store.directory) })
            // May be written to, but not be opened to settle it.
            let url = store.directory.appendingPathComponent("file")
            try SafeFile.makeDirectory(store.directory)
            try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: store.directory.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.path) }
            #expect(isNotSecured { try SafeFile.write(Data([1, 2]), to: url, replacing: false) })
            #expect(try Data(contentsOf: url) == Data([1, 2]))
        }
    }

    @Test func filesTravel() throws {
        try withStore { store in
            let source = try store.save(save(ticks: 33, at: 3, note: "away"), named: "here")
            let outside = store.directory.appendingPathComponent("elsewhere/copy.morpho")
            try store.export(source, to: outside)
            #expect(try Data(contentsOf: outside) == Data(contentsOf: source))
            #expect(throws: SaveError.alreadyExists("copy.morpho")) { try store.export(source, to: outside) }
            try store.export(source, to: outside, replacing: true)
            #expect(throws: SaveError.alreadyExists("here.morpho")) { try store.import(from: outside, named: "here") }
            let back = try store.import(from: outside, named: "back")
            #expect(try SaveStore.load(back).meta?.note == "away" && SaveStore.load(back).organism.tick == 33)
            // Nothing damaged is passed on, in either direction.
            try damage(outside)
            #expect(throws: SaveError.corrupt("checksum of a section")) { try store.import(from: outside, named: "bad") }
            try damage(source)
            #expect(throws: SaveError.self) { try store.export(source, to: outside, replacing: true) }
            #expect(try store.entries([.manual]).map(\.name).sorted() == ["back", "here"])
        }
    }

    // MARK: Archive

    private func records(_ ids: Range<Int>) -> [ArchivedBranch] {
        let organism = Organism(seed: 3, config: .standard)
        organism.advance(ticks: 300)
        return ids.map { id in
            let origin = Branch.Origin(parent: 0, mother: organism.root, lineage: 0, frame: organism.root.base.frame,
                                       identity: UInt64(id), mutations: [Mutation(trait: .torsion, from: 1, to: 1.5)],
                                       random: RandomStream(seed: 1, label: "growth"))
            return ArchivedBranch(Branch(id: id, origin: origin, config: .standard), at: Double(id))
        }
    }

    @Test func theArchiveLogKeepsWhatItIsGiven() throws {
        try withStore { store in
            #expect(try store.archivedBranches(life: Self.life) == [])
            let all = records(1..<40)
            try store.appendArchive(Array(all[..<10]), life: Self.life)
            try store.appendArchive([], life: Self.life)
            try store.appendArchive(Array(all[10..<20]), life: Self.other)
            // As after going back to an earlier save, some come twice.
            try store.appendArchive(Array(all[5..<15]), life: Self.life)
            let again = SaveStore(directory: store.directory)
            #expect(try again.archivedBranches(life: Self.life) == Array(all[..<15]))
            #expect(try again.archivedBranches(life: Self.other) == Array(all[10..<20]))
        }
    }

    @Test func aCutOffRecordCostsOnlyItself() throws {
        try withStore { store in
            let all = records(1..<40), log = store.directory.appendingPathComponent("archive.log")
            try store.appendArchive(Array(all[..<10]), life: Self.life)
            let first = try Data(contentsOf: log).count
            try store.appendArchive(Array(all[10..<20]), life: Self.life)
            let whole = try Data(contentsOf: log)
            for length in [first + 1, first + 10, first + 30, whole.count - 1] {
                try whole.prefix(length).write(to: log)
                let again = SaveStore(directory: store.directory)
                #expect(try again.archivedBranches(life: Self.life) == Array(all[..<10]))
                try again.appendArchive(Array(all[20..<30]), life: Self.life)
                #expect(try again.archivedBranches(life: Self.life) == Array(all[..<10] + all[20..<30]))
            }
            // Nor does damage in the middle, wherever it is.
            for place in [0, 5, 9, 100] {
                var damaged = whole
                damaged[place] ^= 0xFF
                try damaged.write(to: log)
                try store.appendArchive(Array(all[20..<30]), life: Self.life)
                #expect(try store.archivedBranches(life: Self.life) == Array(all[10..<30]))
            }
        }
    }

    @Test func theArchiveLogIsBounded() throws {
        var limits = SaveStore.Limits()
        limits.archive = 40_000
        try withStore(limits) { store in
            let all = records(1..<1001)
            for start in stride(from: 0, to: 1000, by: 20) {
                try store.appendArchive(Array(all[start..<start + 20]), life: Self.life)
                let size = try names(store.directory).reduce(0) {
                    $0 + (try Data(contentsOf: store.directory.appendingPathComponent($1)).count)
                }
                #expect(size <= limits.archive)
            }
            let kept = try store.archivedBranches(life: Self.life)
            #expect(kept.count > 80 && kept == Array(all.suffix(kept.count)))
        }
    }

    /// They have the same branches, as far as IDs go.
    @Test func livesOfTheSameSeedAreToldApart() throws {
        try withStore { store in
            let all = records(1..<20)
            try store.appendArchive(Array(all[..<15]), life: Self.life)
            try store.appendArchive(Array(all[5...]), life: Self.other)
            #expect(try store.archivedBranches(life: Self.life) == Array(all[..<15]))
            #expect(try store.archivedBranches(life: Self.other) == Array(all[5...]))
            #expect(try store.archivedBranches(life: UUID()) == [])
        }
    }

    /// Many records go in batches, and a log made to delay is read about as fast as another.
    @Test func theLogIsReadInAShortTimeWhateverIsInIt() throws {
        try withStore { store in
            let all = records(1..<4097), log = store.directory.appendingPathComponent("archive.log")
            try store.appendArchive(all, life: Self.life)
            #expect(try store.archivedBranches(life: Self.life) == all)
            var batches = 0
            let whole = try [UInt8](Data(contentsOf: log))
            #expect(try ArchiveLog.scan(whole) { _ in batches += 1 } <= whole.count && batches == 5)

            // Batches everywhere, each of the greatest length and with a wrong checksum.
            let head: [UInt8] = Array(whole[..<4]) + [0, 0, 0x10, 0] + [UInt8](repeating: 7, count: 8)
            let hostile = (0..<200_000).flatMap { _ in head }
            batches = 0
            let checked = try ArchiveLog.scan(hostile + whole) { _ in batches += 1 }
            #expect(checked < 4 * hostile.count + 8 << 20, "\(checked)")
        }
    }
}
