import Foundation
import Testing
@testable import MorphoCore

/// Whatever has happened to a file, loading it either gives the life that was saved or says why not.
@Suite struct SaveDamageTests {
    /// A little life with everything in it: webs, a frill, fans of both kinds, dead and decaying
    /// limbs, a regrown one. Also what the fixture of format version 1 was made from.
    static func little() -> Organism {
        var config = SimConfig.standard
        config.yolk = 15
        config.environmentSupply = 0.5
        config.maxLiving = 120
        config.maxActiveTips = 40
        config.maxRetained = 240
        config.latticeSpacing = 0.2
        config.membraneThreshold = 0.45
        config.fanThreshold = 0.45
        config.regenerationRate = 0.03
        config.lifespan = 1200
        config.decayTime = 400
        let organism = Organism(seed: 4, config: config)
        organism.advance(ticks: 4507)
        return organism
    }

    private static let organism = Shared { little() }
    private static let file = Shared {
        PersistenceTests.bytes(of: await organism.value, camera: Data(repeating: 7, count: 300), render: Data([1, 2, 3]))
    }

    /// What decoding fails with; nil if it succeeds.
    private func failure(_ data: Data) -> SaveError? {
        do {
            _ = try SaveFile.decode(data)
            return nil
        } catch {
            guard let error = error as? SaveError else {
                Issue.record("not a SaveError: \(error)")
                return nil
            }
            return error
        }
    }

    @Test func everyFlippedByteIsNoticed() async {
        let file = await Self.file.value
        #expect(failure(file) == nil)
        // All of the header, and places in all four sections.
        let places = Array(0..<200) + Array(stride(from: 200, to: file.count, by: 463)) + Array(file.count - 40..<file.count)
        var wrong: [Int] = []
        for place in places {
            for change: UInt8 in [0x01, 0xFF] {
                var damaged = file
                damaged[place] ^= change
                let error = failure(damaged)
                // Only a changed version number can look like something else than damage.
                let isVersion = (8..<12).contains(place)
                if case .corrupt? = error { continue }
                if isVersion, case .newerVersion? = error { continue }
                wrong.append(place)
            }
        }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test func aFileThatEndsEarlyIsIncomplete() async {
        let file = await Self.file.value
        let lengths = Array(0..<200) + Array(stride(from: 200, to: file.count, by: 311)) + [file.count - 1]
        for length in lengths { #expect(failure(file.prefix(length)) == .truncated, "\(length)") }
        #expect(failure(file + Data([0])) == .corrupt("length of the file"))
        // A slice counts from elsewhere.
        #expect(failure((Data([9, 9]) + file).dropFirst(2)) == nil)
    }

    @Test func otherFilesAreRefused() async {
        let file = await Self.file.value
        #expect(failure(Data("seed: 1, or something of that kind".utf8)) == .corrupt("not a save file"))
        #expect(failure(Data(repeating: 0, count: 100_000)) == .corrupt("not a save file"))
        for version: UInt8 in [UInt8(SaveFile.formatVersion) + 1, 200] {
            var later = file
            later[8] = version
            #expect(failure(later) == .newerVersion(Int(version)))
            // Whatever comes after those twelve bytes in a later version.
            #expect(failure(later.prefix(12) + Data(repeating: 0xAA, count: 1000)) == .newerVersion(Int(version)))
        }
        var before = file
        before[8] = 0
        #expect(failure(before) == .corrupt("format version 0"))
    }

    /// With sound checksums around content that is not.
    private func failure(content: [UInt8]) async -> SaveError? {
        var (_, container) = try! SaveContainer.decode(await Self.file.value)
        let index = container.sections.firstIndex { $0.name == FrozenSave.organismName }!
        container.sections[index].content = content
        return failure(container.encode())
    }

    @Test func missingSectionsAreNoticed() async throws {
        let (_, container) = try SaveContainer.decode(await Self.file.value)
        #expect(container.sections.count == 4)
        for name in [FrozenSave.metaName, FrozenSave.organismName] {
            let rest = SaveContainer(sections: container.sections.filter { $0.name != name })
            #expect(failure(rest.encode()) != nil)
        }
        #expect(failure(SaveContainer(sections: container.sections + container.sections.suffix(1)).encode())
                    == .corrupt("a section twice"))
        #expect(failure(SaveContainer(sections: []).encode()) == .corrupt("no organism"))
        for length in [0, 1, 7, 8, 100, 5000] {
            #expect(await failure(content: Array(container[FrozenSave.organismName]!.prefix(length))) != nil)
        }
        #expect(await failure(content: container[FrozenSave.organismName]! + [0]) == .corrupt("1 bytes left over"))
    }

    /// Wherever a count or a size may be, something enormous there is neither believed nor
    /// waited for.
    @Test func enormousNumbersAreNotBelieved() async throws {
        let content = try SaveContainer.decode(await Self.file.value).container[FrozenSave.organismName]!
        let start = Date(), enormous: [UInt64] = [.max, 1 << 62, 1 << 33, 0x7FF0_0000_0000_0000, 0x7FF8_0000_0000_0000]
        for place in Array(0..<16) + Array(stride(from: 3000, to: content.count - 8, by: content.count / 150)) {
            for value in enormous {
                var hostile = content
                withUnsafeBytes(of: value.littleEndian) { hostile.replaceSubrange(place..<place + 8, with: $0) }
                let error = await failure(content: hostile)
                // The first is the length of the configuration. Further on some may do no harm, as a number.
                if place < 8 { #expect(error != nil) }
            }
        }
        #expect(Date().timeIntervalSince(start) < 60)

        // In the table of sections: how many, and how long the first is, stored and in full.
        let file = await Self.file.value, table = 24 + 4 * 28
        for (place, size) in [(12, 4), (16, 8), (28, 8), (36, 8)] {
            for value in enormous + [1 << 29, 17] {
                var hostile = file
                withUnsafeBytes(of: value.littleEndian) { hostile.replaceSubrange(place..<place + size, with: $0.prefix(size)) }
                withUnsafeBytes(of: SaveContainer.checksum([UInt8](hostile[..<table])).littleEndian) {
                    hostile.replaceSubrange(table..<table + 8, with: $0)
                }
                #expect(failure(hostile) != nil, "\(value) at \(place)")
            }
        }
        var reader = ByteReader([UInt8](repeating: 0xFF, count: 7) + [0x7F] + [UInt8](repeating: 0, count: 100), version: 1)
        #expect(throws: SaveError.self) { try reader.count(ofSize: 1, "things") }
    }

    /// Where a life's own counters stand in its section: tick, next branch, revision, next web, next fan.
    private func countersStart(_ organism: Organism) -> Int {
        var writer = ByteWriter()
        organism.config.write(to: &writer)
        return writer.bytes.count
    }

    /// Names are given out for as long as a life lasts, some nine in a second. After centuries of that it is saved and goes on as before.
    @Test func aLifeWithATrillionNamesGivenOutIsSavedAndGoesOn() async throws {
        let (_, container) = try SaveContainer.decode(await Self.file.value), start = countersStart(await Self.organism.value)
        func decoded(names: Int, ticks: Int? = nil) throws -> Organism {
            var changed = container
            let index = changed.sections.firstIndex { $0.name == FrozenSave.organismName }!
            for place in [1, 3, 4] { withUnsafeBytes(of: names.littleEndian) { changed.sections[index].content.replaceSubrange(start + 8 * place..<start + 8 * place + 8, with: $0) } }
            return try SaveFile.decode(changed.encode()).organism
        }
        let old = try decoded(names: 1 << 38)
        old.advance(ticks: 1500)
        #expect(old.branches.last!.id > 1 << 38 && old.branches.count > 20, "\(old.branches.last!.id)")
        let copy = try SaveFile.decode(PersistenceTests.bytes(of: old)).organism
        for life in [old, copy] { life.advance(ticks: 1000) }
        #expect(copy.stateDigest() == old.stateDigest())
        #expect(throws: SaveError.corrupt("next branch \(1 << 39 + 1)")) { try decoded(names: 1 << 39 + 1) }
    }

    /// Sections are compressed, so a small file may say that a limb has millions of nodes, and hold them. No limb comes near that, and it is refused
    /// before it is asked to find a place for them.
    @Test func aLimbOfMillionsOfNodesIsRefused() throws {
        for count in [(1 << 20) + 1, SpatialHash.Entry.nodeLimit + 1] {
            var writer = ByteWriter()
            writer.put(0.2)
            writer.put(count)
            var reader = ByteReader(writer.bytes + [UInt8](repeating: 0, count: 12 * count), version: SaveFile.formatVersion)
            #expect(throws: SaveError.corrupt("number of nodes \(count)")) { try Centreline(reading: &reader) }
        }
    }

    /// Where a limb stood on one that is gone is no longer compared with that, and yet it is no place that could not be.
    @Test func aLimbThatStoodNowhereIsRefused() async throws {
        let data = try #require(await EndlessSaveTests.record.value.files.first { $0.stage == .without }).data
        let content = try SaveContainer.decode(data).container[FrozenSave.organismName]!, orphan = try SaveFile.decode(data).organism.branches[0]
        #expect(orphan.parent == nil && orphan.attachNode > 0)
        var pattern = ByteWriter()
        pattern.put(orphan.attachS)
        pattern.put(orphan.attachNode)
        let place = try #require((0..<content.count - 16).first { content[$0..<$0 + 16].elementsEqual(pattern.bytes) }) + 8
        var changed = content
        withUnsafeBytes(of: (1 << 30).littleEndian) { changed.replaceSubrange(place..<place + 8, with: $0) }
        var reader = ByteReader(changed, version: SaveFile.formatVersion)
        #expect(throws: SaveError.corrupt("attachment \(1 << 30)")) { try Organism(reading: &reader) }
    }

    /// What this program does not know is left alone, however large it says it is.
    @Test func unknownSectionsAreNotRead() async throws {
        let (_, container) = try SaveContainer.decode(await Self.file.value), known = container.sections.count
        let more = SaveContainer(sections: container.sections + [.init(name: SaveContainer.name("MORE"), content: [1, 2, 3])])
        var file = more.encode()
        #expect(failure(file) == nil)
        file[file.count - 1] ^= 0xFF
        #expect(failure(file) == nil)
        #expect(throws: SaveError.self) { try SaveContainer.decode(file) }

        /// Changes the length that a section says it has.
        func claim(_ size: Int, section: Int) -> Data {
            var claimed = file
            let place = 24 + 28 * section + 12, table = 24 + 28 * (known + 1)
            withUnsafeBytes(of: size.littleEndian) { claimed.replaceSubrange(place..<place + 8, with: $0) }
            withUnsafeBytes(of: SaveContainer.checksum([UInt8](claimed[..<table])).littleEndian) {
                claimed.replaceSubrange(table..<table + 8, with: $0)
            }
            return claimed
        }
        #expect(failure(claim(1 << 40, section: known)) == nil)
        // The sections that are read have so much room together, not each.
        #expect(SaveContainer.longest <= 1 << 28)
        let last = known - 1
        #expect(failure(claim(SaveContainer.longest, section: last)) == .corrupt("length \(SaveContainer.longest)"))
    }

    /// What passes for sound is sound enough to live on.
    @Test func whatIsAcceptedCanLive() async throws {
        let content = try SaveContainer.decode(await Self.file.value).container[FrozenSave.organismName]!
        var random = RandomStream(seed: 1, label: "damage"), accepted = 0
        for _ in 0..<300 {
            var changed = content
            for _ in 0..<2 {
                changed[Int(random.next() % UInt64(content.count))] = UInt8(truncatingIfNeeded: random.next())
            }
            var reader = ByteReader(changed, version: SaveFile.formatVersion)
            guard let organism = try? Organism(reading: &reader) else { continue }
            accepted += 1
            organism.advance(ticks: 32)
        }
        #expect(accepted > 50, "\(accepted)")
    }

    @Test func everyFieldOfTheConfigurationIsChecked() throws {
        try SimConfig.standard.validate()
        try SimConfig.referenceLaw.validate()
        let fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(SimConfig.standard)) as? [String: Any])
        #expect(fields.count > 90)
        for (name, value) in fields where name != "seed" && name != "energyLimited" {
            for bad in [-1e300, 1e300] where !(value is Int) || bad.magnitude < 1e18 {
                var changed = fields
                changed[name] = bad
                guard let config = try? JSONDecoder().decode(SimConfig.self, from: JSONSerialization.data(withJSONObject: changed))
                else { continue }
                #expect(throws: SaveError.corrupt("configuration: \(name)")) { try config.validate() }
            }
        }
        func refuses(_ change: (inout SimConfig) -> Void) -> Bool {
            var config = SimConfig.standard
            change(&config)
            return (try? config.validate()) == nil
        }
        #expect(refuses { $0.timeStep = 0 } && refuses { $0.latticeSpacing = 0 } && refuses { $0.fibonacciUnit = 0 })
        #expect(refuses { $0.firstThresholdIndex = 0 } && refuses { $0.firstThresholdIndex = 1 << 40 })
        #expect(refuses { $0.structureInterval = 0 } && refuses { $0.economyInterval = 0 } && refuses { $0.maxLiving = 0 })
        #expect(refuses { $0.minimumScale = 0 } && refuses { $0.torsion = .nan } && refuses { $0.sectionRoll = .infinity })
        #expect(refuses { $0.maxFans = -1 })
        #expect(refuses { $0.youth = nil } && refuses { $0.youthfulSubstance = nil } && !refuses { ($0.youth, $0.youthfulSubstance) = (nil, nil) })
    }

    @Test func aClockThatWouldNeverEndIsRefused() throws {
        for unit in [0, -1, 1e-300, .nan, .infinity] {
            var writer = ByteWriter()
            writer.put(unit)
            writer.put(5)
            writer.put(0)
            var reader = ByteReader(writer.bytes, version: 1)
            #expect(throws: SaveError.self) { try FibonacciClock(reading: &reader) }
        }
        for unit in [0.05, 0.731, 1] {
            var clock = FibonacciClock(unit: unit)
            for length in [1.0, 5, 700] {
                _ = clock.crossings(from: 0, to: length)
                var writer = ByteWriter()
                clock.write(to: &writer)
                var reader = ByteReader(writer.bytes, version: 1)
                #expect(try FibonacciClock(reading: &reader) == clock)
            }
        }
    }
}
