import Foundation
import Testing
@testable import MorphoCore

/// Saving, loading, and going on as if nothing had happened.
///
/// Where much is compared, `Bool(a == b)` keeps a failure from listing every difference, which
/// can take hours.
@Suite struct PersistenceTests {
    /// Fixed, so that the same state gives the same bytes.
    static let date = Date(timeIntervalSinceReferenceDate: 800_000_000.125)
    static let life = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    static func bytes(of organism: Organism, camera: Data? = nil, render: Data? = nil) -> Data {
        SaveFile(organism: organism, life: life, camera: camera, render: render).encode(savedAt: date)
    }

    /// What a life that is grown for other tests leaves here: files saved on the way, while it
    /// went straight on, and how it was later.
    struct Record {
        /// All that is saved, and the digest, which covers a little more.
        struct Mark: Equatable {
            let digest: UInt64, state: UInt64

            init(_ organism: Organism) {
                digest = organism.stateDigest()
                state = SaveContainer.checksum(organism.frozen().encode())
            }
        }

        private(set) var files: [Int: Data] = [:]
        private(set) var marks: [Int: Mark] = [:]
        private var wanted: Set<Int> = []

        /// Four of the sixteen steps of a turn for each of four seeds: on the yolk, just after it, and
        /// in the midst of life.
        static func isDue(_ tick: Int, seed: UInt64) -> Bool {
            [608, 2400, 9600, 16_000].contains { ($0..<$0 + 16).contains(tick) } && tick % 4 == Int(seed) % 4
        }

        mutating func look(at organism: Organism) {
            let tick = organism.tick
            if Self.isDue(tick, seed: organism.config.seed) {
                files[tick] = bytes(of: organism)
                for later in [0, 1, 40, 300] { wanted.insert(tick + later) }
            }
            if wanted.contains(tick) { marks[tick] = Mark(organism) }
        }
    }

    @Test(arguments: [1, 2, 3, 4])
    func aLoadedLifeGoesOnLikeOneThatWasNeverSaved(seed: Int) async throws {
        let record = await FanTests.record(seed: seed), ticks = record.files.keys.sorted()
        #expect(ticks.count == 16)
        let sound = try await parallel(ticks.count) { index -> Result<[Bool], Error> in
            Result {
                let organism = try SaveFile.decode(record.files[ticks[index]]!).organism
                return [0, 1, 40, 300].map { later in
                    organism.advance(ticks: ticks[index] + later - organism.tick)
                    return Record.Mark(organism) == record.marks[ticks[index] + later]
                }
            }
        }.map { try $0.get() }
        for (tick, marks) in zip(ticks, sound) { #expect(marks == [true, true, true, true], "saved at \(tick)") }
    }

    /// The saved states between them hold everything that a save can meet.
    @Test func theSavedLivesHaveSeenEverything() async throws {
        var seen: Set<String> = []
        for seed in 1...4 {
            for (_, file) in await FanTests.record(seed: seed).files {
                let organism = try SaveFile.decode(file).organism
                for (what, holds) in [
                    ("yolk", organism.economy.yolk > 0), ("hunger", organism.economy.yolk <= 0),
                    ("side fan", organism.fans.contains { $0.place == .side }),
                    ("end fan", organism.fans.contains { $0.place == .end }),
                    ("web", organism.membranes.contains { $0.kind == .web }),
                    ("frill", organism.membranes.contains { $0.kind == .frill }),
                    ("fading", organism.fans.contains { f in !organism.branch(id: f.branch)!.bearsMembranes }),
                    ("torn", organism.fans.contains(where: \.isTorn) || organism.membranes.contains(where: \.isTorn)),
                    ("stalled", organism.fans.contains { $0.ribs.contains(where: \.isStalled) }),
                    ("regeneration", organism.branches.contains { $0.isRegeneration && $0.isGrowing }),
                    ("newborn", organism.branches.contains { $0.state == .embryonic }),
                    ("closing", organism.branches.contains { $0.closingLength != nil && $0.isGrowing && !$0.endsOpen }),
                    ("running out", organism.branches.contains { $0.endsOpen && $0.isGrowing }),
                    ("fused", organism.branches.contains { $0.fusedTo != nil }),
                    ("engulfed", organism.branches.contains(where: \.isEngulfed)),
                    ("collapsing", organism.branches.contains(where: \.isCollapsing)),
                    ("decaying", organism.branches.contains { $0.decay > 0 }),
                    ("scarred", organism.branches.contains { !$0.scars.isEmpty }),
                    ("mutated", organism.branches.contains { !$0.mutations.isEmpty }),
                    ("just stopped", organism.branches.contains { $0.velocity == 0 && $0.previousLength != $0.length }),
                    ("archived", organism.stats.archived > 0),
                ] where holds { seen.insert(what) }
            }
        }
        let missing = Set(["yolk", "hunger", "side fan", "end fan", "web", "frill", "fading", "torn", "stalled",
                           "regeneration", "newborn", "closing", "running out", "fused", "engulfed", "collapsing",
                           "decaying", "scarred", "mutated", "just stopped", "archived"]).subtracting(seen)
        #expect(missing.isEmpty, "\(missing.sorted())")
    }

    /// The standard organism, which `LongevityTests` lets grow on.
    @Test func theStandardLifeGoesOnFromItsFile() async throws {
        let (file, later) = await LongevityTests.elderRecord()
        let organism = try SaveFile.decode(file).organism
        #expect(organism.config == { var config = SimConfig.standard; config.seed = 1; return config }())
        organism.advance(ticks: 400)
        #expect(Record.Mark(organism) == later)
    }

    @Test func theFirstStepsGoOnToo() throws {
        for config in [SimConfig.standard, .referenceLaw] {
            let organism = Organism(seed: .max, config: config)
            for _ in 0..<40 {
                let copy = try SaveFile.decode(Self.bytes(of: organism)).organism
                #expect(copy.stateDigest() == organism.stateDigest())
                organism.advance(ticks: 7)
                copy.advance(ticks: 7)
                #expect(Record.Mark(copy) == Record.Mark(organism))
            }
        }
    }

    @Test func theSameStateGivesTheSameBytes() async throws {
        for (_, file) in await FanTests.record(seed: 2).files {
            let loaded = try SaveFile.decode(file)
            #expect(Bool(loaded.encode(savedAt: Self.date) == file))
            #expect(Bool(loaded.encode(savedAt: Self.date) == file))
        }
    }

    /// Nobody's state but the observers'.
    @Test func whatOnlyObserversSeeIsSavedToo() async throws {
        let original = await FanTests.first()
        let copy = try SaveFile.decode(Self.bytes(of: original)).organism
        #expect(Bool(copy.archive == original.archive))
        #expect(original.archive.count > 0 && copy.stats == original.stats)
        #expect(Bool(copy.events.recent == original.events.recent))
        #expect(BioEvent.Kind.allCases.allSatisfy { copy.events.count(of: $0) == original.events.count(of: $0) })
        #expect(copy.revision == original.revision)
        for past in [0, 1, 50, 500, 5000] {
            let since = max(0, original.revision - past)
            #expect(Bool(copy.changedBranches(since: since) == original.changedBranches(since: since)))
            #expect(Bool(copy.changedMembranes(since: since) == original.changedMembranes(since: since)))
            #expect(Bool(copy.changedFans(since: since) == original.changedFans(since: since)))
            #expect(Bool(copy.retiredBranches(since: since) == original.retiredBranches(since: since)))
        }
        for (a, b) in zip(copy.branches, original.branches) {
            #expect(a.reported == b.reported && a.scars == b.scars && a.mutations == b.mutations && a.children == b.children
                        && a.membranes == b.membranes && a.fans == b.fans)
        }
        #expect(Bool(copy.membranes.map(\.reported) == original.membranes.map(\.reported)))
        #expect(Bool(copy.fans.map(\.reported) == original.fans.map(\.reported)))
        #expect(copy.branches.allSatisfy { ($0.mother?.id) == $0.parent })
    }

    /// Whoever saves holds the organism up only while it is frozen; it may grow on while the file is made.
    @Test func aFrozenSaveStaysAsItWas() {
        let organism = Organism(seed: 3, config: .standard)
        organism.advance(ticks: 1200)
        let expected = Self.bytes(of: organism)
        let frozen = SaveFile(organism: organism, life: Self.life).frozen(savedAt: Self.date)
        organism.advance(ticks: 300)
        #expect(Bool(frozen.encode() == expected))
    }

    @Test func passengersAndNotesComeBack() throws {
        let organism = Organism(seed: 7, config: .standard)
        organism.advance(ticks: 50)
        let camera = Data((0..<500).map { UInt8(truncatingIfNeeded: $0 * $0) }), render = Data()
        let file = SaveFile(organism: organism, life: Self.life, camera: camera, render: render)
        // The organism may have gone on since the file was thought of.
        organism.advance(ticks: 1)
        let frozen = file.frozen(savedAt: Self.date, note: "ÿ first light"), copy = try SaveFile.decode(frozen.encode())
        let meta = try #require(copy.meta)
        #expect(file.meta == nil && meta == frozen.meta)
        #expect(copy.camera == camera && copy.render == render && copy.life == Self.life && meta.life == Self.life)
        #expect(meta.savedAt == Self.date && meta.note == "ÿ first light" && meta.sequence == nil)
        #expect(meta.seed == 7 && meta.tick == 51 && copy.organism.tick == 51 && meta.age == organism.time)
        #expect(meta.living == 1 && meta.retained == 1)
        let bare = try SaveFile.decode(Self.bytes(of: organism))
        #expect(bare.camera == nil && bare.render == nil)
        #expect(try SaveFile.meta(of: frozen.encode()) == meta)
    }

    /// Looks at the stored properties themselves, so that one that is added later and not saved
    /// is found. What is left out here is explained; everything else must come back.
    @Test func everyStoredPropertyComesBack() async throws {
        func differences(_ a: Any, _ b: Any, except: Set<String>) -> [String] {
            let (own, other) = (Mirror(reflecting: a).children, Mirror(reflecting: b).children)
            #expect(own.count == other.count && own.count > except.count)
            return zip(own, other).compactMap { x, y in
                except.contains(x.label!) || "\(x.value)" == "\(y.value)" ? nil : x.label
            }
        }
        for original in [SaveDamageTests.little(), await FanTests.first()] {
            let copy = try SaveFile.decode(Self.bytes(of: original)).organism
            var wrong: Set<String> = []
            // Lists of branches are compared below. The hashes hold the same balls, in other places,
            // and the ring of the event log begins elsewhere.
            wrong.formUnion(differences(original, copy, except: ["branches", "growing", "structureTurns", "tissue", "veil",
                                                                 "membranes", "fans", "events"]))
            #expect(Bool(copy.events.recent == original.events.recent))
            func ids(_ organism: Organism, _ name: String) -> String {
                let list = Mirror(reflecting: organism).children.first { $0.label == name }!.value
                return "\((list as? [Branch])?.map(\.id) ?? [])\((list as? [[Branch]])?.map { $0.map(\.id) } ?? [])"
            }
            for name in ["branches", "growing", "structureTurns"] where ids(original, name) != ids(copy, name) { wrong.insert(name) }
            #expect(ids(original, "structureTurns").count > 100 && ids(original, "growing").count > 10)
            func balls(_ hash: SpatialHash) -> [SpatialHash.Entry] { hash.query(.zero, reach: 1e5) }
            #expect(Bool(balls(original.tissue) == balls(copy.tissue)) && balls(original.tissue).count == original.tissue.count)
            #expect(Bool(balls(original.veil) == balls(copy.veil)) && balls(original.veil).count == original.veil.count)
            #expect(original.veil.count > 0)
            // The mother is compared by ID, the ledger below, and handles only say where a ball is.
            for (a, b) in zip(original.branches, copy.branches) {
                wrong.formUnion(differences(a, b, except: ["mother", "ledger", "tissueHandles"]))
                // The rest of a ledger is used up within a stage of the economy.
                if (a.ledger.settledLength, a.ledger.livingChildren, a.ledger.invested)
                    != (b.ledger.settledLength, b.ledger.livingChildren, b.ledger.invested) { wrong.insert("ledger") }
                #expect(a.tissueHandles.count == b.tissueHandles.count)
            }
            #expect(original.membranes.count == copy.membranes.count && original.fans.count == copy.fans.count)
            // `hungAt` is the size at the last turn, and zero for one that has had none.
            for (a, b) in zip(original.membranes, copy.membranes) {
                wrong.formUnion(differences(a, b, except: ["handles", "hungAt"]))
                #expect(b.hungAt == a.size && (a.hungAt == a.size || a.age == 0))
            }
            for (a, b) in zip(original.fans, copy.fans) {
                wrong.formUnion(differences(a, b, except: a.placed.isEmpty ? ["handles", "placed"] : ["handles"]))
            }
            #expect(wrong.isEmpty, "\(wrong.sorted())")
        }
    }

    /// The numbers and names that files are made of. If this fails, do not adjust it, unless to
    /// add something that is new: every save would be read wrongly.
    @Test func whatIsSavedByNumberKeepsItsNumber() {
        func names<T: CaseIterable>(_ type: T.Type) -> [String] { type.allCases.map { "\($0)" } }
        #expect(names(Trait.self) == [
            "growthVelocity", "branchingTendency", "thresholdScale", "goldenAngleAdherence", "spiralCurvature",
            "spiralOrientation", "torsion", "directionalPersistence", "departureAngle", "structuralThickness",
            "taperingCoefficient", "symmetryTendency", "spatialSensitivity", "energyCollection", "maintenanceCost",
            "membraneFormation", "membraneElasticity", "mutationProbability", "regenerationTendency", "longevity"])
        #expect(names(BioEvent.Kind.self) == ["branch", "mutation", "regeneration", "collapse", "lineage", "dormancy",
                                              "awakening", "fusion", "membrane", "death", "fan", "passing"])
        #expect(names(BioEvent.MembraneChange.Change.self) == ["formed", "torn", "lost"])
        #expect(names(LifeState.self) == ["embryonic", "growing", "exploratory", "mature", "structural", "dormant",
                                          "senescent", "dead", "decaying", "regenerating"])
        #expect(names(Fan.Place.self) == ["side", "end"] && names(Membrane.Kind.self) == ["web", "frill"])
        for numbers in [Trait.allCases.map(\.rawValue), BioEvent.Kind.allCases.map(\.rawValue),
                        BioEvent.MembraneChange.Change.allCases.map(\.rawValue), LifeState.allCases.map { Int($0.rawValue) },
                        Fan.Place.allCases.map(\.rawValue), Membrane.Kind.allCases.map(\.rawValue)] {
            #expect(numbers == Array(numbers.indices))
        }
        // One more needs a new version of the format. The second line is for version 1 alone, for ever.
        #expect(Trait.count(inVersion: SaveFile.formatVersion) == Trait.allCases.count)
        #expect(Trait.count(inVersion: 1) == 20 && BioEvent.Kind.count(inVersion: 1) == 11)
        #expect(BioEvent.Kind.count(inVersion: SaveFile.formatVersion) == BioEvent.Kind.allCases.count)
        #expect(SaveStore.Kind.allCases.map(\.rawValue) == ["Saves", "Autosaves", "Snapshots"])
    }

    // MARK: Older files

    /// `Fixtures/version-1.morpho` was written by the first version of the format, from
    /// `SaveDamageTests.little()`. It stands for all files out there: never write it anew. If it
    /// no longer loads, the loading is at fault; for another format add another file.
    ///
    /// The digests are another matter. The first changes if `stateDigest` comes to cover more or
    /// a branch keeps something else, the second also with every change of the biology. When
    /// such a change is meant, put in the values that the failure prints. Both may also differ
    /// in the last bit on another kind of processor or with another mathematical library, as
    /// `exp`, `sin` and `pow` are not rounded alike everywhere. They are from x86_64.
    @Test func aFileOfTheFirstVersionStillLoads() throws {
        let url = try #require(Bundle.module.url(forResource: "version-1", withExtension: "morpho", subdirectory: "Fixtures"))
        let file = try SaveFile.decode(Data(contentsOf: url)), organism = file.organism
        let meta = try #require(file.meta)
        #expect(meta.note == "format 1" && meta.savedAt == Self.date && meta.living == 49 && file.life == Self.life)
        #expect(file.camera == Data("camera of version 1".utf8) && file.render == Data([1, 2, 3]))
        #expect(organism.tick == 4507 && organism.branches.count == 109 && organism.stats.archived == 50)
        #expect(organism.membranes.count == 9 && organism.fans.count == 6)
        #expect(Set(organism.fans.map(\.place)).count == 2 && Set(organism.membranes.map(\.kind)).count == 2)
        #expect(organism.stateDigest() == 0x1143_87a0_f195_8a98, "\(String(organism.stateDigest(), radix: 16))")
        organism.advance(ticks: 1000)
        #expect(organism.stateDigest() == 0x74e4_dd69_f373_fe6f, "\(String(organism.stateDigest(), radix: 16))")
    }

    // MARK: Catching up

    @Test func catchingUpIsOrdinaryGrowth() {
        func young() -> Organism {
            let organism = Organism(seed: 4, config: FanTests.small)
            organism.advance(ticks: 1500)
            return organism
        }
        let straight = young(), steady = young(), halting = young()
        straight.advance(ticks: 1000)

        var reports: [Int] = []
        let steps = steady.catchUp(ticks: 1000) { done, total in
            #expect(total == 1000)
            reports.append(done)
            return true
        }
        #expect(steps == 1000)
        #expect(reports.first == 0 && reports.last == 1000 && zip(reports, reports.dropFirst()).allSatisfy(<))
        #expect(reports.count > 20)
        #expect(steady.stateDigest() == straight.stateDigest())

        // Stopped three times, and taken up again where it stood.
        var done = 0
        for limit in [100, 333, 700] {
            let now = halting.catchUp(ticks: 1000 - done) { now, _ in done + now < limit }
            done += now
            #expect(done >= limit && done < limit + 50 && halting.tick == 1500 + done)
        }
        #expect(halting.catchUp(ticks: 1000 - done) { _, _ in true } == 1000 - done)
        #expect(halting.stateDigest() == straight.stateDigest())
        #expect(halting.catchUp(ticks: 10) { _, _ in false } == 0)
        #expect(halting.catchUp(ticks: -5) { _, _ in true } == 0)
        #expect(halting.stateDigest() == straight.stateDigest())
    }
}
