import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct LongevityTests {
    // Longer runs, over more seeds: `morpho-tool grow`.
    /// Growth on the yolk is exponential, so the first peak is the one that could overshoot.
    @Test(arguments: [1, 2, 3, 4])
    func theFirstBurstOfGrowthKeepsToTheBudgets(seed: Int) async {
        let config = SimConfig.standard
        let history = await FanTests.StandardLife.all[seed - 1].value.history.filter { $0.time < 700.5 }
        #expect(history.count == 700)
        var most = (tips: 0, living: 0, retained: 0)
        for (_, _, stats) in history {
            most = (max(most.tips, stats.active), max(most.living, stats.living), max(most.retained, stats.retained))
        }
        #expect(history.last!.yolk <= 0)
        #expect(most.tips > 500)
        #expect(most.tips <= config.maxActiveTips)
        #expect(most.living <= config.maxLiving)
        #expect(most.retained <= config.maxRetained)
    }

    /// The first of the shared lives as soon as it is there, which goes on to 2600 s, and its
    /// history until then. This takes longest of all, so it goes ahead. Nobody else goes on with it.
    private static let elder = Shared {
        let life = await FanTests.StandardLife.all[0].value
        var history = life.history.map(\.stats)
        let file = PersistenceTests.bytes(of: life.organism)
        var later: PersistenceTests.Record.Mark?
        while life.organism.tick < 26_000 {
            life.organism.advance(ticks: 400)
            history.append(life.organism.stats)
            if later == nil { later = .init(life.organism) }
        }
        return (life: life, history: history, file: file, later: later!)
    }

    /// Its file at the age of 1600 s, and how it was 400 steps later.
    static func elderRecord() async -> (file: Data, later: PersistenceTests.Record.Mark) {
        let elder = await elder.value
        return (elder.file, elder.later)
    }

    @Test func theStandardOrganismLivesWithinItsBudgets() async {
        let config = SimConfig.standard, (life, history, _, _) = await Self.elder.value, organism = life.organism
        for stats in history where stats.age > 1000.5 {
            #expect(stats.living < config.maxLiving)
            #expect(stats.retained < config.maxRetained)
            #expect(stats.active <= config.maxActiveTips)
        }
        let windows = stride(from: 1000.0, through: 2600, by: 400).compactMap { time in
            history.first { abs($0.age - time) < 0.5 }
        }
        #expect(windows.count == 5)
        for (before, stats) in zip(windows, windows.dropFirst()) {
            #expect(stats.milestones > before.milestones)
            #expect(stats.deaths > before.deaths)
            #expect(stats.living > 100)
        }
        // The great limbs are not those of old.
        let now = Set(organism.branches.filter { $0.generation == 1 }.map(\.id))
        #expect(!now.subtracting(life.greatLimbs).isEmpty)
        #expect(history.last!.collapses > 5)
        #expect(simd_length(organism.root.sample(at: organism.root.length).position) < 95)
    }

    /// The same biology at a smaller size, for tests of long times.
    private static let small: SimConfig = {
        var config = SimConfig.standard
        config.yolk = 170
        config.environmentSupply = 2.5
        config.maxLiving = 700
        config.maxActiveTips = 200
        config.maxRetained = 1500
        return config
    }()

    /// Four lives of 6800 s: the state after 800 s and after every 300 s from then on.
    private struct Life {
        var stats: [OrganismStats] = []
        /// The great limbs of 1100 s, and how many of them were gone by 4100 s.
        var limbs = 0, gone = 0

        static let all = Shared { await parallel(4) { Life(seed: UInt64($0 + 1)) } }

        init(seed: UInt64) {
            let organism = Organism(seed: seed, config: LongevityTests.small)
            organism.advance(ticks: 8000)
            stats.append(organism.stats)
            var great: [BranchID] = []
            for window in 1...20 {
                organism.advance(ticks: 3000)
                stats.append(organism.stats)
                if window == 1 { great = organism.branches.filter { $0.generation == 1 }.map(\.id) }
                if window == 11 { gone = great.filter { organism.branch(id: $0) == nil }.count }
            }
            limbs = great.count
        }
    }

    @Test(arguments: [1, 2, 3, 4])
    func birthsAndDeathsContinueInEveryLaterWindow(seed: Int) async {
        let life = await Life.all.value[seed - 1].stats
        #expect(life.count == 21)
        for (before, stats) in zip(life, life.dropFirst()) {
            #expect(stats.living < 700 && stats.living > 50)
            #expect(stats.retained < 1500)
            #expect(stats.milestones > before.milestones)
            #expect(stats.deaths > before.deaths)
        }
        #expect(life.last!.regenerations > 20)
    }

    /// Great limbs give way to others in time. When any one of them goes is a matter of
    /// chance, so this looks at many: of those of 1000 s, 71 to 90 % in every four of seeds
    /// 1 to 16 were gone by 4000 s, and all by 5000 s.
    @Test func greatLimbsWithdrawInTime() async {
        let lives = await Life.all.value
        let limbs = lives.reduce(0) { $0 + $1.limbs }, gone = lives.reduce(0) { $0 + $1.gone }
        #expect(limbs >= 20)
        #expect(Double(gone) > 0.4 * Double(limbs), "\(gone) of \(limbs)")
    }

    @Test func lifeReturnsAfterEveryTipIsKilled() {
        let organism = Organism(seed: 5, config: Self.small)
        organism.advance(ticks: 9000)
        // Everything but the founder gives way.
        if organism.root.isGrowing { organism.settle(organism.root) }
        for _ in 0..<2000 where organism.stats.living > 1 {
            // Whatever has sprouted meanwhile goes the same way.
            for branch in organism.branches where branch.generation == 1 && branch.isLiving { branch.isCollapsing = true }
            organism.advance(ticks: 16)
        }
        #expect(organism.stats.living == 1 && organism.root.isLiving)
        organism.advance(ticks: 20_000)
        #expect(organism.stats.living > 100)
        #expect(organism.stats.active > 0)
    }

    @Test func aLongLifeIsReproducible() async {
        let seeds: [UInt64] = [9, 9, 10]
        let digests = await parallel(3) {
            let organism = Organism(seed: seeds[$0], config: Self.small)
            organism.advance(ticks: 20_000)
            return organism.stateDigest()
        }
        #expect(digests[0] == digests[1])
        #expect(digests[0] != digests[2])
    }
}
