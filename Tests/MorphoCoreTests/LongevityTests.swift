import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct LongevityTests {
    // Longer runs, over more seeds: `morpho-tool grow`.
    /// Growth on the yolk is exponential, so the first peak is the one that could overshoot.
    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func theFirstBurstOfGrowthKeepsToTheBudgets(seed: UInt64) {
        let config = SimConfig.standard
        let organism = Organism(seed: seed, config: config)
        var most = (tips: 0, living: 0, retained: 0)
        while organism.time < 700 {
            organism.advance(ticks: 10)
            let stats = organism.stats
            most = (max(most.tips, stats.active), max(most.living, stats.living), max(most.retained, stats.retained))
        }
        #expect(organism.economy.yolk <= 0)
        #expect(most.tips > 500)
        #expect(most.tips <= config.maxActiveTips)
        #expect(most.living <= config.maxLiving)
        #expect(most.retained <= config.maxRetained)
    }

    @Test func theStandardOrganismLivesWithinItsBudgets() {
        let config = SimConfig.standard
        let organism = Organism(seed: 1, config: config)
        organism.advance(ticks: 10_000)
        let limbs = Set(organism.branches.filter { $0.generation == 1 }.map(\.id))
        var before = organism.stats
        for _ in 0..<5 {
            for _ in 0..<10 {
                organism.advance(ticks: 400)
                let stats = organism.stats
                #expect(stats.living < config.maxLiving)
                #expect(stats.retained < config.maxRetained)
                #expect(stats.active <= config.maxActiveTips)
            }
            let stats = organism.stats
            #expect(stats.milestones > before.milestones)
            #expect(stats.deaths > before.deaths)
            #expect(stats.living > 100)
            before = stats
        }
        // The great limbs are not those of old.
        let now = Set(organism.branches.filter { $0.generation == 1 }.map(\.id))
        #expect(!now.subtracting(limbs).isEmpty)
        #expect(!limbs.subtracting(now).isEmpty)
        #expect(before.collapses > 5)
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

    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func birthsAndDeathsContinueInEveryLaterWindow(seed: UInt64) {
        let organism = Organism(seed: seed, config: Self.small)
        organism.advance(ticks: 8000)
        var before = organism.stats
        for _ in 0..<30 {
            organism.advance(ticks: 3000)
            let stats = organism.stats
            #expect(stats.living < 700 && stats.living > 50)
            #expect(stats.retained < 1500)
            #expect(stats.milestones > before.milestones)
            #expect(stats.deaths > before.deaths)
            before = stats
        }
        #expect(before.regenerations > 20)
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

    @Test func aLongLifeIsReproducible() {
        func digest(_ seed: UInt64) -> UInt64 {
            let organism = Organism(seed: seed, config: Self.small)
            organism.advance(ticks: 20_000)
            return organism.stateDigest()
        }
        #expect(digest(9) == digest(9))
        #expect(digest(9) != digest(10))
    }
}
