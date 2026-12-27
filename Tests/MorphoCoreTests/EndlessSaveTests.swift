import Foundation
import TestLives
import Testing
@testable import MorphoCore

/// Lives without a centre, saved in the middle of what is new about them: limbs that outlast the one that bore them.
@Suite struct EndlessSaveTests {
    typealias Mark = PersistenceTests.Record.Mark

    /// What a passing goes through, by what can be seen of it from outside.
    enum Stage: String, CaseIterable {
        /// A side of a fork has been told that it will give way.
        case resigned
        /// The lead has passed on, and the heir still stands on the axis that bore it.
        case passing
        /// Nothing is left of the founder: the heir, whose parent is gone, stands alone.
        case without
        /// Another passing, after the founder's.
        case again
        /// A great limb that has given way withers from its tip while it still lives, for the sake of what lives on it.
        case wasting

        static func all(of organism: Organism) -> Set<Stage> {
            var stages: Set<Stage> = []
            if organism.branches.contains(where: \.hasResigned) { stages.insert(.resigned) }
            if organism.branches.contains(where: { $0.isLiving && $0.decay > 0.02 && $0.scale > 0.5 && !$0.children.isEmpty }) { stages.insert(.wasting) }
            let isPassing = organism.branches.contains { limb in limb.successor.map(limb.children.contains) ?? false }
            if isPassing { stages.insert(.passing) }
            if organism.branches[0].id != 0 {
                stages.insert(.without)
                if isPassing { stages.insert(.again) }
            }
            return stages
        }
    }

    struct Record {
        var files: [(tick: Int, stage: Stage, data: Data)] = []
        var marks: [Int: Mark] = [:]
        let end: Mark
    }
    static let end = 26_000

    /// Goes straight on, and is saved on the way.
    static let record = Shared { () -> Record in
        let organism = Organism(seed: 1, config: .hastyEndless)
        var files: [(tick: Int, stage: Stage, data: Data)] = [], marks: [Int: Mark] = [:], wanted: Set<Int> = []
        while organism.tick < end {
            organism.advance(ticks: 1)
            // At no particular place in the turn of the economy.
            if organism.tick % 7 == 0 {
                for stage in Stage.all(of: organism).sorted(by: { $0.rawValue < $1.rawValue }) where !files.contains(where: { $0.stage == stage }) {
                    files.append((organism.tick, stage, PersistenceTests.bytes(of: organism)))
                    for later in [0, 1, 40, 300] { wanted.insert(organism.tick + later) }
                }
            }
            if wanted.contains(organism.tick) { marks[organism.tick] = Mark(organism) }
        }
        return Record(files: files, marks: marks, end: Mark(organism))
    }

    @Test func aLifeSavedInTheMiddleOfAPassingGoesOnToTheBit() async throws {
        let record = await Self.record.value
        #expect(Set(record.files.map(\.stage)) == Set(Stage.allCases))
        let sound = try await parallel(record.files.count) { index -> Result<[Bool], Error> in
            Result {
                let (tick, _, data) = record.files[index], organism = try SaveFile.decode(data).organism
                var same = [0, 1, 40, 300].map { later in
                    organism.advance(ticks: tick + later - organism.tick)
                    return Mark(organism) == record.marks[tick + later]
                }
                // Over all passings that are still to come.
                organism.advance(ticks: Self.end - organism.tick)
                same.append(Mark(organism) == record.end)
                return same
            }
        }.map { try $0.get() }
        for (file, marks) in zip(record.files, sound) { #expect(marks == [true, true, true, true, true], "\(file.stage) at \(file.tick)") }
    }

    /// Every stored property of every limb, so that one which is added and not saved is found.
    @Test func everyStoredPropertyOfItsLimbsComesBack() async throws {
        for (_, stage, data) in await Self.record.value.files {
            // What grows on from a file has properties that no file has been read into.
            let grown = try SaveFile.decode(data).organism
            grown.advance(ticks: 200)
            let copy = try SaveFile.decode(PersistenceTests.bytes(of: grown)).organism
            var wrong: Set<String> = []
            for (a, b) in zip(grown.branches, copy.branches) {
                for (x, y) in zip(Mirror(reflecting: a).children, Mirror(reflecting: b).children)
                where !["mother", "ledger", "tissueHandles"].contains(x.label!) && "\(x.value)" != "\(y.value)" { wrong.insert(x.label!) }
                #expect(b.mother?.id == a.mother?.id && b.parent == a.parent)
            }
            #expect(wrong.isEmpty, "\(stage): \(wrong.sorted())")
            #expect(Bool(PersistenceTests.bytes(of: copy) == PersistenceTests.bytes(of: grown)))
            #expect(copy.events.count(of: .passing) == grown.events.count(of: .passing) && grown.root.id == copy.root.id)
        }
    }

    /// Damage behind a sound checksum is refused or can be lived with, and never ends the program.
    @Test func damagedLivesAreRefusedOrLiveOn() async throws {
        for (_, stage, data) in await Self.record.value.files where stage == .passing || stage == .without {
            let content = try SaveContainer.decode(data).container[FrozenSave.organismName]!
            var random = RandomStream(seed: 2, label: "damage"), accepted = 0, refused = 0
            for round in 0..<120 {
                var changed = content
                for _ in 0..<(1 + round % 3) {
                    changed[Int(random.next() % UInt64(content.count))] = UInt8(truncatingIfNeeded: random.next())
                }
                var reader = ByteReader(changed, version: SaveFile.formatVersion)
                guard let organism = try? Organism(reading: &reader) else { refused += 1; continue }
                accepted += 1
                organism.advance(ticks: 32)
            }
            #expect(accepted > 10 && refused > 0, "\(accepted) of \(accepted + refused)")
            var early = ByteReader(content, version: 1)
            #expect(throws: SaveError.corrupt("configuration: succession")) { try Organism(reading: &early) }
        }
    }

    /// Each field of what is new, put out of joint by itself.
    @Test func aRecordThatDoesNotFitIsRefused() async throws {
        let data = try #require(await Self.record.value.files.first { $0.stage == .passing }).data
        func refuses(_ change: (Organism) -> Void) throws -> Bool {
            let organism = try SaveFile.decode(data).organism
            change(organism)
            do { _ = try SaveFile.decode(PersistenceTests.bytes(of: organism)) } catch { return error is SaveError }
            return false
        }
        #expect(try !refuses { _ in })
        func head(_ organism: Organism) -> Branch { organism.branches.first { $0.successor != nil }! }
        #expect(try refuses { head($0).stump = nil })
        #expect(try refuses { head($0).successor = nil })
        #expect(try refuses { head($0).stump = 1e5 })
        #expect(try refuses { head($0).stump! += 1 })
        #expect(try refuses { head($0).successor = 0 })
        #expect(try refuses { $0.branches[3].haste = 0 })
        #expect(try refuses { $0.branches[3].rear = .nan })
        #expect(try refuses { life in life.branches.forEach { $0.diedAt = 1 } })
    }

    @Test func theRulesOfSuchALifeAreCheckedAndComeBack() throws {
        try SimConfig.endless.validate()
        try SimConfig.hastyEndless.validate()
        let standard = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SimConfig.endless.succession!)) as! [String: Any]
        let first = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Succession())) as! [String: Any]
        #expect(standard.count == Mirror(reflecting: Succession()).children.count)
        for (name, value) in standard {
            var changed = standard
            changed[name] = (value as! NSNumber).intValue + 3
            func decode(_ fields: [String: Any]) throws -> Succession {
                try JSONDecoder().decode(Succession.self, from: JSONSerialization.data(withJSONObject: fields))
            }
            let again = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decode(changed))) as? NSDictionary
            #expect(again == changed as NSDictionary, "\(name) was not decoded")
            // A file from before there was such a setting still loads.
            changed[name] = nil
            let earlier = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decode(changed))) as? NSDictionary
            changed[name] = first[name]
            #expect(earlier == changed as NSDictionary)
            for bad in [-1, 2e9] {
                changed[name] = bad
                var config = SimConfig.endless
                config.succession = try decode(changed)
                #expect(throws: SaveError.corrupt("configuration: succession, \(name)")) { try config.validate() }
            }
        }
        var both = SimConfig.endless
        both.founderReach = 55
        #expect(throws: SaveError.self) { try both.validate() }
    }

    /// A life that has gone on for years is far away, and its limbs are of a high generation.
    @Test func aLifeOfYearsIsPlausible() throws {
        var reader = ByteReader([], version: 2)
        func record(_ generation: Int) throws -> SuccessionRecord {
            var record = SuccessionRecord(Organism(seed: 1, config: .endless).root)
            record.generation = generation
            var writer = ByteWriter()
            record.write(to: &writer)
            reader = ByteReader(writer.bytes, version: 2)
            return try SuccessionRecord(reading: &reader)
        }
        // About 2.5 generations in 1000 s, for a hundred years.
        #expect(try record(8_000_000).generation == 8_000_000)
        #expect(Plausible.distance >= 0.2 * 100 * 365 * 86_400)
    }
}

/// The form of the end that withers from behind.
@Suite struct WornEndTests {
    /// Not a smooth point, not the same on two axes, and nothing on it ever becomes thicker again.
    @Test func theWitheredEndIsAStumpAndNeverGrowsBack() {
        var config = SimConfig.brokenEndless
        config.structuralThickness = 1
        var taper = Taper(scale: 1, config: config, isLeading: true)
        taper.length = 120
        func radii(_ rear: Double, _ seed: UInt64?, isSeedling: Bool = false) -> [Double] {
            let surface = Surface(taper: taper, hasHorn: true, decay: 0, rear: rear, worn: seed, isSeedling: isSeedling)
            return stride(from: 0, through: 60, by: 0.25).map { surface.radius(at: $0) }
        }
        for isSeedling in [false, true] {
            let steps = stride(from: 0.0, through: 30, by: 0.5).map { radii($0, 7, isSeedling: isSeedling) }
            for (a, b) in zip(steps, steps.dropFirst()) { #expect(zip(a, b).allSatisfy { $0 >= $1 - 1e-9 }) }
        }
        // The seed itself is what it always was, until it withers.
        #expect(radii(0, 7, isSeedling: true) == radii(0, nil))
        // Waists: places where the end is thinner than behind them.
        let waists = [UInt64](1...12).map { seed in
            let end = radii(10, seed).dropFirst(40).prefix(60)
            return zip(end, end.dropFirst()).filter { $1 < $0 }.count
        }
        #expect(waists.filter { $0 > 0 }.count >= 6, "\(waists)")
        #expect(radii(10, 1) != radii(10, 2))
        // It falls away gradually, also where the front goes on by as much in one step as it ever does.
        for seed in [UInt64](1...12) { #expect(zip(radii(10, seed), radii(10.8, seed)).allSatisfy { $0 - $1 < 0.35 }) }
    }
}
