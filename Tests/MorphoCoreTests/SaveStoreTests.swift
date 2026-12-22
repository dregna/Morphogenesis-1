import Foundation
import Testing
@testable import MorphoCore

/// The store is only ever given temporary directories here.
@Suite struct SaveStoreTests {
    private struct Interruption: Error {}

    /// A store in a directory of its own, which goes when the test is over.
    private func withStore(_ limits: SaveStore.Limits = .init(), _ body: (SaveStore) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("store-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(SaveStore(directory: directory, limits: limits))
    }

    /// An organism of this many steps, saved at this time.
    private func save(ticks: Int, at time: Double = 0, note: String = "", seed: UInt64 = 1) -> FrozenSave {
        let organism = Organism(seed: seed, config: .standard)
        organism.advance(ticks: ticks)
        return SaveFile(organism: organism, savedAt: Date(timeIntervalSinceReferenceDate: time), note: note).frozen()
    }

    private func names(_ url: URL) -> [String] { SafeFile.names(in: url) }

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
            #expect(store.entries().count == 2)

            // A program that ends in the midst of it leaves its unfinished file, which nobody takes for a save.
            let remains = auto.deletingLastPathComponent().appendingPathComponent(SafeFile.unfinished + "x.morpho")
            try Data(contentsOf: auto).prefix(1000).write(to: remains)
            #expect(store.entries().count == 2)
            #expect(try store.recover()?.file.organism.tick == 31)
            _ = try store.beginSession()
            #expect(!FileManager.default.fileExists(atPath: remains.path))
            #expect(store.entries().count == 2)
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
            #expect(isNotWritten { try store.appendArchive(records(0..<1), seed: 1) })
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
            let save = SaveFile(organism: Organism(seed: 1, config: config)).frozen()
            #expect(throws: SaveError.corrupt("configuration: yolk")) { try store.save(save, named: "a") }
            #expect(throws: SaveError.corrupt("configuration: yolk")) { try store.autosave(save) }
            #expect(store.entries().isEmpty)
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
            #expect(names(folder) == ["autosave-00000006.morpho", "autosave-00000007.morpho", "autosave-00000008.morpho",
                                      "mine.morpho"])
            #expect(store.entries([.autosave]).map { try? $0.meta.get().tick } == [8, 7, 6])
            #expect(FileManager.default.fileExists(atPath: manual.path) && FileManager.default.fileExists(atPath: snapshot.path))
            // Another store in the same place, as after a restart, goes on counting.
            let next = try SaveStore(directory: store.directory, limits: limits).autosave(save(ticks: 9, at: 9))
            #expect(next.lastPathComponent == "autosave-00000009.morpho")
        }
    }

    @Test func snapshotsStaySpreadOverTheWholeLife() throws {
        var limits = SaveStore.Limits()
        limits.snapshots = 6
        try withStore(limits) { store in
            for step in 1...40 { try store.snapshot(save(ticks: step, at: Double(step))) }
            let ticks = store.entries([.snapshot]).compactMap { try? $0.meta.get().tick }.reversed().map { $0 }
            #expect(ticks.count == 6 && ticks.first == 1 && ticks.last == 40)
            let gaps = zip(ticks, ticks.dropFirst()).map { $1 - $0 }
            #expect(gaps.max()! <= 16, "\(ticks)")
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

    /// Never a fresh organism in place of a lost one.
    @Test func recoveryFailsAloudIfNothingIsSound() throws {
        try withStore { store in
            let a = try store.save(save(ticks: 10), named: "a"), b = try store.autosave(save(ticks: 10))
            try damage(a)
            try Data().write(to: b)
            #expect(throws: SaveError.nothingRecoverable(["a.morpho": .corrupt("checksum of a section"),
                                                          "autosave-00000001.morpho": .truncated])) { try store.recover() }
            // Their descriptions fail, or not, each by itself.
            #expect(store.entries().count == 2)
        }
    }

    @Test func aSessionThatBrokeOffIsNoticed() throws {
        try withStore { store in
            #expect(try store.beginSession() == false)
            #expect(try SaveStore(directory: store.directory).beginSession() == true)
            try store.endSession()
            try store.endSession()
            #expect(try store.beginSession() == false)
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
            #expect(try SaveStore.load(back).meta.note == "away" && SaveStore.load(back).organism.tick == 33)
            // Nothing damaged is passed on, in either direction.
            try damage(outside)
            #expect(throws: SaveError.corrupt("checksum of a section")) { try store.import(from: outside, named: "bad") }
            try damage(source)
            #expect(throws: SaveError.self) { try store.export(source, to: outside, replacing: true) }
            #expect(store.entries([.manual]).map(\.name).sorted() == ["back", "here"])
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
            #expect(try store.archivedBranches(seed: 1) == [])
            let all = records(1..<40)
            try store.appendArchive(Array(all[..<10]), seed: 1)
            try store.appendArchive([], seed: 1)
            try store.appendArchive(Array(all[10..<20]), seed: 2)
            // As after going back to an earlier save, some come twice.
            try store.appendArchive(Array(all[5..<15]), seed: 1)
            let again = SaveStore(directory: store.directory)
            #expect(try again.archivedBranches(seed: 1) == Array(all[..<15]))
            #expect(try again.archivedBranches(seed: 2) == Array(all[10..<20]))
        }
    }

    @Test func aCutOffRecordCostsOnlyItself() throws {
        try withStore { store in
            let all = records(1..<40), log = store.directory.appendingPathComponent("archive.log")
            try store.appendArchive(Array(all[..<10]), seed: 1)
            let first = try Data(contentsOf: log).count
            try store.appendArchive(Array(all[10..<20]), seed: 1)
            let whole = try Data(contentsOf: log)
            for length in [first + 1, first + 10, first + 30, whole.count - 1] {
                try whole.prefix(length).write(to: log)
                let again = SaveStore(directory: store.directory)
                #expect(try again.archivedBranches(seed: 1) == Array(all[..<10]))
                try again.appendArchive(Array(all[20..<30]), seed: 1)
                #expect(try again.archivedBranches(seed: 1) == Array(all[..<10] + all[20..<30]))
            }
            // Nor does damage in the middle, wherever it is.
            for place in [0, 5, 9, 100] {
                var damaged = whole
                damaged[place] ^= 0xFF
                try damaged.write(to: log)
                try store.appendArchive(Array(all[20..<30]), seed: 1)
                #expect(try store.archivedBranches(seed: 1) == Array(all[10..<30]))
            }
        }
    }

    @Test func theArchiveLogIsBounded() throws {
        var limits = SaveStore.Limits()
        limits.archive = 40_000
        try withStore(limits) { store in
            let all = records(1..<1001)
            for start in stride(from: 0, to: 1000, by: 20) {
                try store.appendArchive(Array(all[start..<start + 20]), seed: 1)
                let size = try names(store.directory).reduce(0) {
                    $0 + (try Data(contentsOf: store.directory.appendingPathComponent($1)).count)
                }
                #expect(size <= limits.archive)
            }
            let kept = try store.archivedBranches(seed: 1)
            #expect(kept.count > 80 && kept == Array(all.suffix(kept.count)))
        }
    }
}
