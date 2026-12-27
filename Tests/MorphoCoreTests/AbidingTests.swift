import Foundation
import Testing
import TestLives
import simd
@testable import MorphoCore

private extension Organism {
    var outlinesInTheLight: [SIMD4<Float>] { branches.filter { $0.dusk < 1 }.flatMap { outline(of: $0) }.filter { $0.w > 0 } }
}

/// What has grown stays, see `Succession.dusk`.
struct AbidingTests {
    /// Nothing dies of hunger or age and nothing draws in. What goes has gone dark first, whole, and in its full form.
    @Test(arguments: [1, 7] as [UInt64]) func whatHasGrownStays(seed: UInt64) {
        let organism = Organism(seed: seed, config: .endless)
        struct Known { var length = 0.0, radius = 0.0, dusk = 0.0, isBeside = true }
        var known: [BranchID: Known] = [:], shrunk = 0, vanished = 0, gone = 0, lead: Set<BranchID> = [organism.root.id]
        while organism.time < 4000 {
            organism.advance(ticks: 100)
            var present: [BranchID: Known] = [:]
            for branch in organism.branches where branch.length > 0 {
                // The front goes along the limb from which all others hang, but only where it is dark.
                let isBeside = branch.rear < -Branch.duskReach, s = 0.3 * branch.length
                let now = Known(length: branch.length, radius: branch.tissueRadius(at: s), dusk: branch.dusk, isBeside: isBeside)
                if let last = known[branch.id], isBeside, branch.length == last.length, now.radius < 0.97 * last.radius { shrunk += 1 }
                if let last = known[branch.id], branch.length < last.length || branch.dusk < last.dusk { shrunk += 1 }
                present[branch.id] = now
            }
            for (id, last) in known where present[id] == nil {
                gone += 1
                if last.dusk < 0.95 { vanished += 1 }
            }
            known = present
            lead.insert(organism.root.id)
        }
        #expect(shrunk == 0 && vanished == 0, "\(shrunk) shrunk, \(vanished) vanished")
        // The lead has passed on, and what is oldest is let go: else no computer could hold it.
        #expect(gone > 100 && lead.count > 1)
        #expect(organism.branches.count < organism.config.maxRetained)
    }

    /// It grows outward from where it came from, and no limb is a trunk.
    @Test(arguments: [3, 7] as [UInt64]) func theBodyGrowsOutward(seed: UInt64) {
        let organism = Organism(seed: seed, config: .endless)
        var reaches: [Double] = []
        for age in [500.0, 1000, 2000, 4000] {
            while organism.time < age { organism.step() }
            reaches.append(organism.branches.filter { $0.isLeading && $0.dusk == 0 }.map { simd_length($0.sample(at: $0.length).position) }.max()!)
        }
        #expect(zip(reaches, reaches.dropFirst()).allSatisfy { $1 > 1.3 * $0 }, "\(reaches)")
        let volumes = organism.branches.filter { $0.dusk == 0 }.map { limb in
            stride(from: max(limb.rear, 0), to: limb.length, by: 0.5).reduce(0) { $0 + pow(limb.tissueRadius(at: $1), 2) }
        }
        #expect(volumes.max()! < 0.2 * volumes.reduce(0, +))
        // Fresh ground is clothed as well.
        let fresh = organism.branches.filter { $0.isLeading && $0.dusk == 0 && time(organism, since: $0) > 900 }
        #expect(!fresh.isEmpty && fresh.allSatisfy { $0.children.count >= 5 })
    }

    private func time(_ organism: Organism, since limb: Branch) -> Double { organism.time - limb.bornAt }

    /// The body between two passings of the lead: rich in limbs, no wider than its water allows, and with nothing that hangs free.
    @Test(arguments: [396_631_521, 1] as [UInt64]) func theBodyIsRichAndHoldsTogether(seed: UInt64) {
        let organism = Organism(seed: seed, config: .endless)
        var living: [Int] = [], width: Float = 0, sheets: [Int] = [], stoutest = 0.0
        while organism.time < 4500 {
            organism.advance(ticks: 500)
            var heads: Set<BranchID> = []
            for branch in organism.branches where branch.isLiving && branch.dusk == 0 && branch.length > 0 {
                var head = branch
                while let mother = head.mother { head = mother }
                heads.insert(head.id)
                let radii = branch.nodeRadii
                guard let first = radii.firstIndex(where: { $0 > 0.03 }), let last = radii.lastIndex(where: { $0 > 0.03 }) else { continue }
                #expect(!radii[first...last].contains { $0 < 0.01 }, "limb \(branch.id) is broken at \(organism.time)")
                // The seed and what the front has come near to are thinner than what they hold, but there it is night.
                guard let mother = branch.mother, branch.attachS > organism.nightfall(on: mother)! + Branch.duskReach else { continue }
                let base = branch.surfaceRadius(at: 0)
                if base > 0.03 { stoutest = max(stoutest, base / mother.surfaceRadius(at: branch.attachS)) }
            }
            #expect(heads.count == 1, "the living hang on \(heads.sorted()) at \(organism.time)")
            guard organism.time > 1500 else { continue }
            living.append(organism.stats.living)
            sheets.append(organism.membranes.count + organism.fans.count)
            let places = organism.outlinesInTheLight
            for k in 0..<3 { width = max(width, places.map { $0[k] }.max()! - places.map { $0[k] }.min()!) }
        }
        #expect(stoutest < 1.25, "a limb is \(stoutest) times as stout as what holds it")
        // Places 200 apart share their water, see `Environment`. No more than the outermost tips may do so.
        #expect(width < 240)
        #expect(living.min()! > 1400 && sheets.min()! > 60, "\(living) \(sheets)")
    }

    /// As in the lives before: a body goes on as well far away, but for what rounding tips over.
    @Test func aLifeGoesOnAsWellFarAway() throws {
        let shift = SIMD3<Double>(59, -27, 5) * 51_200
        let grown = Organism(seed: 1, config: .endless)
        grown.advance(ticks: 17_000)
        let file = PersistenceTests.bytes(of: grown), lives = try (0..<2).map { _ in try SaveFile.decode(file).organism }
        lives[1].move(by: shift)
        for life in lives { life.advance(ticks: 1000) }
        #expect(lives[0].branches.map(\.id) == lives[1].branches.map(\.id))
        #expect(lives[0].membranes.map(\.id) == lives[1].membranes.map(\.id) && lives[0].fans.map(\.id) == lives[1].fans.map(\.id))
        let strays = zip(lives[0].branches, lives[1].branches).map { simd_distance($0.sample(at: $0.length).position + shift, $1.sample(at: $1.length).position) }.sorted()
        #expect(strays.filter { $0 > 1e-3 }.count <= strays.count / 200 && strays.last! < 0.05)
    }

    /// How many limbs one on a leading axis bears is worked out anew when a life is loaded, and bears on its future.
    @Test func itGoesOnTheSameFromASave() throws {
        let organism = Organism(seed: 7, config: .endless)
        organism.advance(ticks: 30_000)
        let copy = try SaveFile.decode(SaveFile(organism: organism, life: UUID()).encode()).organism
        #expect(copy.families == organism.families && organism.families.values.max()! > 60)
        for life in [organism, copy] { life.advance(ticks: 1500) }
        #expect(copy.stateDigest() == organism.stateDigest())
    }

    /// Of the young nothing is dark. It comes little by little, also when the lead has passed on early, and whoever draws it is told. No sheet stands in the dark.
    @Test(arguments: [1, 396_631_521] as [UInt64]) func duskComesFromBehind(seed: UInt64) throws {
        let organism = Organism(seed: seed, config: .endless)
        organism.advance(ticks: 18_000)
        #expect(try #require(organism.nightfall(on: organism.root)) == -Branch.duskReach)
        #expect(organism.branches.allSatisfy { $0.dusk == 0 })
        var told: [BranchID: Double] = [:], steepest = 0.0, untold = 0.0, sheets = 0
        for branch in organism.branches { told[branch.id] = organism.nightfall(on: branch)! }
        while organism.time < 3600 {
            let tick = organism.tick
            organism.advance(ticks: 16)
            for id in organism.changedBranches(since: tick) {
                guard let branch = organism.branch(id: id) else { continue }
                let night = organism.nightfall(on: branch)!
                if let last = told[branch.id], night > -Branch.duskReach { steepest = max(steepest, night - max(last, -Branch.duskReach)) }
                told[branch.id] = night
            }
            for branch in organism.branches {
                let night = organism.nightfall(on: branch)!
                if night > -Branch.duskReach { untold = max(untold, night - max(told[branch.id] ?? night, -Branch.duskReach)) }
            }
            for fan in organism.fans where fan.vitality > 0.5 {
                let branch = organism.branch(id: fan.branch)!
                if fan.root.start - organism.nightfall(on: branch)! < 0.35 * Branch.duskReach { sheets += 1 }
            }
        }
        #expect(steepest < 1 && untold < 1, "\(steepest), \(untold)")
        #expect(sheets == 0)
        let old = Organism(seed: 1, config: .brokenEndless)
        #expect(old.nightfall(on: old.root) == nil)
    }

    /// A body that is full, and in which nothing leads any more, still bears an heir. Nothing dies of hunger that could make room.
    @Test func aFullBodyGoesOn() {
        var config = SimConfig.endless
        config.maxLiving = 250
        config.maxRetained = 1000
        let organism = Organism(seed: 2, config: config)
        organism.advance(ticks: 20_000)
        let births = organism.events.count(of: .branch), reach = organism.branches.count
        organism.advance(ticks: 60_000)
        #expect(organism.events.count(of: .branch) > births + 100 && organism.stats.living > 20, "\(births), \(reach), \(organism.stats.living)")
        #expect(organism.branch(id: 0) == nil)
    }
}
