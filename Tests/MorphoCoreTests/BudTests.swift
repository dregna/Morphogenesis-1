import Foundation
import Testing
import simd
@testable import MorphoCore

/// Growth without end, and what stops it.
@Suite struct BudTests {
    /// A small body whose first milestones come so early that limbs in want bear more limbs in want: before there were
    /// buds it had 40 000 living limbs and more by 400 s, and went on.
    private static func rampant(_ change: (inout SimConfig) -> Void) -> SimConfig {
        var config = SimConfig.standard
        config.yolk = 60
        config.environmentSupply = 2.5
        config.maxLiving = 700
        config.maxActiveTips = 200
        config.maxRetained = 1500
        change(&config)
        return config
    }
    private static let settings: [SimConfig] = [rampant { $0.firstThresholdIndex = 4 }, rampant { $0.fibonacciUnit = 0.6 },
                                                rampant { $0.firstThresholdIndex = 3 }]

    private struct Life {
        var stats: [OrganismStats] = [], mostBuds = 0
        /// Limbs that did not bear a child at each of their milestones, or not at the lawful place.
        var unlawful = 0
        var organism: Organism
    }

    private static let lives = Shared {
        await parallel(settings.count) { index in
            let organism = Organism(seed: 1, config: settings[index])
            var life = Life(organism: organism), born: [BranchID: [Double]] = [:], known = 0
            while organism.tick < 24_000 {
                organism.advance(ticks: 10)
                // A bud that withers is gone at once, and may be known from the archive only.
                let gone = organism.drainArchive().filter { $0.id > known && !$0.isRegeneration }.map { ($0.id, $0.parent!, $0.attachS) }
                let here = organism.branches.filter { $0.id > known && !$0.isRegeneration }.map { ($0.id, $0.parent!, $0.attachS) }
                for (_, mother, place) in (gone + here).sorted(by: { $0.0 < $1.0 }) { born[mother, default: []].append(place) }
                known = max(known, organism.branches.last!.id, gone.last?.0 ?? 0)
                let stats = organism.stats
                life.mostBuds = max(life.mostBuds, stats.buds)
                life.stats.append(stats)
                // It never ends if there is no end to growth.
                if stats.living > 20_000 { break }
            }
            for branch in organism.branches {
                let unit = settings[index].expressed(by: branch.genome).fibonacciUnit * branch.scale
                let lawful = (0..<branch.milestoneCount).map { unit * Fibonacci.value(settings[index].firstThresholdIndex + $0) }
                let there = born[branch.id] ?? []
                if there.count != lawful.count || zip(there, lawful).contains(where: { abs($0 - $1) > 1e-6 }) { life.unlawful += 1 }
            }
            return life
        }
    }

    /// Resting buds count among the living. With a budget as small as this one they can pile up until the total is about twice the budget or more: in
    /// eight seeds it was up to 1950 of 700 in the first burst, and 1394 after 900 s. They have no tissue, and wither if they are not fed. So the
    /// total is held to a wide bound at all times, and after the first burst all but the buds, living or present, to the budget.
    @Test(arguments: 0..<3) func wantDoesNotBreedWithoutEnd(index: Int) async {
        let life = await Self.lives.value[index], config = Self.settings[index]
        #expect(life.stats.map(\.living).max()! < 3 * config.maxLiving, "\(life.stats.map(\.living).max()!)")
        #expect(life.stats.map(\.retained).max()! < 3 * config.maxRetained)
        #expect(life.stats.last!.age > 2399)
        // The first burst goes furthest. Later on all but the buds stay within the budget.
        let later = life.stats.filter { $0.age > 800 }
        let awake = later.map { $0.living - $0.buds }.max()!, present = later.map { $0.retained - $0.buds }.max()!
        #expect(awake < config.maxLiving, "\(awake)")
        #expect(present < config.maxRetained, "\(present)")
        #expect(life.mostBuds > 0)
    }

    /// Buds are counted among the living, and now and then many of them rest at once. What has begun to grow keeps to the budget at all times.
    @Test(arguments: 0..<3) func whatIsAwakeKeepsToTheBudget(index: Int) async {
        let life = await Self.lives.value[index], most = life.stats.map { $0.living - $0.buds }.max()!
        #expect(most < 11 * Self.settings[index].maxLiving / 10, "\(most)")
        #expect(most > Self.settings[index].maxLiving / 2)
    }

    @Test(arguments: 0..<3) func newGrowthGoesOnAtTheLimit(index: Int) async {
        let life = await Self.lives.value[index].stats
        for start in stride(from: 800, to: 2400, by: 200) {
            let before = life[start - 1], after = life[min(start + 199, life.count - 1)]
            #expect(after.births > before.births && after.deaths > before.deaths)
            #expect(life[start..<min(start + 200, life.count)].contains { $0.active > 0 })
        }
    }

    @Test(arguments: 0..<3) func everyMilestoneStillBearsItsChild(index: Int) async {
        let life = await Self.lives.value[index]
        #expect(life.organism.branches.count > 100)
        #expect(life.unlawful == 0)
    }

    /// A mother with nothing, in the condition in which she bears buds.
    private func mother(crowd: Double) -> Organism {
        let organism = Organism(seed: 1, config: Self.rampant { $0.firstThresholdIndex = 4 })
        while organism.economy.yolk > 0 { organism.advance(ticks: 16) }
        organism.economy.pressure.living = crowd
        return organism
    }

    @Test func aBudRestsWakesWhenFedAndGrowsByTheLaw() throws {
        let organism = mother(crowd: 1)
        while organism.stats.buds == 0 {
            organism.step()
            organism.economy.pressure.living = 1
        }
        let bud = try #require(organism.branches.last { $0.isBud })
        #expect(bud.state == .dormant && bud.length == 0 && bud.nextBirthTime == .infinity && bud.milestoneCount == 0)
        organism.advance(ticks: 1)
        #expect(bud.length == 0 && organism.stats.active > 0)
        // It lives in the store of somebody rich.
        organism.economy.pressure.living = 0
        bud.energy = bud.capacity(organism.config)
        bud.vigor = 1
        organism.tend(bud)
        #expect(!bud.isBud && bud.state == .embryonic && bud.velocity == bud.fullVelocity)
        let start = organism.time
        for _ in 0..<20 { organism.step() }
        #expect(bud.length > 0)
        #expect(bud.length <= bud.fullVelocity * (organism.time - start) + 1e-9)
    }

    @Test func aBudThatIsNotFedWithersAndLeavesNothingBehind() throws {
        let organism = mother(crowd: 1)
        while organism.stats.buds == 0 {
            organism.step()
            organism.economy.pressure.living = 1
        }
        let bud = try #require(organism.branches.last { $0.isBud }), deaths = organism.stats.deaths
        bud.vigor = 0
        organism.tend(bud)
        #expect(!bud.isLiving && !bud.isBud && organism.stats.deaths == deaths + 1)
        organism.advance(ticks: 32)
        #expect(organism.branch(id: bud.id) == nil)
        #expect(!organism.branches.contains { $0.children.contains(bud.id) })
    }

    /// Nothing was ever there that could be torn off: the mother keeps her health, and the memory of the limbs that she has really lost.
    @Test func aBudThatWithersLeavesItsMotherAsSheWas() throws {
        let organism = mother(crowd: 1)
        while organism.stats.buds == 0 {
            organism.step()
            organism.economy.pressure.living = 1
        }
        let bud = try #require(organism.branches.last { $0.isBud }), mother = try #require(bud.mother)
        let scars = (0..<Branch.scarLimit).map { Scar(s: Double($0), direction: SIMD3(0, 1, 0), radius: 0.1, time: 1) }
        mother.scars = scars
        let damage = mother.damage
        #expect(mother.taper.supports.contains { $0.child == bud.childOrdinal })
        bud.vigor = 0
        organism.tend(bud)
        #expect(!bud.isLiving && mother.damage == damage)
        organism.decay(for: 0)
        #expect(organism.branch(id: bud.id) == nil && mother.scars == scars)
        // Its place is free again.
        #expect(!mother.children.contains(bud.id) && !mother.taper.supports.contains { $0.child == bud.childOrdinal })
        #expect(mother.taper.supports.contains { $0.child == nil && $0.attachS == bud.attachS })
    }

    /// Saved at every step for a while, among them those in which buds are born and wake.
    @Test func aCrowdedLifeGoesOnFromItsSave() throws {
        let organism = Organism(seed: 2, config: Self.settings[0])
        while organism.stats.buds < 20 { organism.advance(ticks: 1) }
        for _ in 0..<8 {
            let twin = try SaveFile.decode(SaveFile(organism: organism, life: UUID()).encode()).organism
            #expect(twin.stateDigest() == organism.stateDigest())
            twin.advance(ticks: 40)
            organism.advance(ticks: 40)
            #expect(twin.stateDigest() == organism.stateDigest())
            organism.advance(ticks: 7)
        }
    }

    /// In lives with the usual settings nothing of this ever happens, so they are what they were before there were buds.
    @Test(arguments: 0..<4) func usualLivesHaveNoBuds(index: Int) async {
        let life = await FanTests.StandardLife.all[index].value
        #expect(life.history.allSatisfy { $0.stats.buds == 0 })
        #expect(life.history.map(\.stats.living).max()! < 6 * SimConfig.standard.maxLiving / 10)
    }

    /// The most sparing settings on offer, and a seed whose body once came down to its trunk. That was in full vigour, with good places along
    /// it, but the greater part of what it had around it was barren, and so it waited for ever.
    /// That was by the rules of the first lives, which these still keep. A founder that goes on finds better ground, and it never comes to that.
    @Test func theLastLimbGrowsAgain() {
        var config = SimConfig()
        (config.firstThresholdIndex, config.fibonacciUnit, config.mutationIntensity) = (7, 1.6, 1.5)
        let organism = Organism(seed: 21, config: config)
        var fewest = Int.max, births: [Int] = []
        while organism.time < 3600 {
            organism.advance(ticks: 1000)
            births.append(organism.stats.births)
            if organism.time > 2000 { fewest = min(fewest, organism.stats.living) }
        }
        #expect(fewest < 60, "it never came to that: \(fewest)")
        #expect(births.last! > births[births.count - 11] + 100, "\(births)")
        #expect(organism.stats.living > 100)
    }
}
