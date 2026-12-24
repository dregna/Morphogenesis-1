import Foundation
import Testing
import simd
@testable import MorphoCore

/// The trunk by the organism's own principles: it goes on, ever more slowly, and is slender when young.
@Suite struct FounderTests {
    /// How a trunk stands to its best limb at some age.
    private struct Look { var time, length, thickness, ratio, childLength: Double }

    /// The first 150 s of four lives, by the rules of now and by those of before.
    private static let youths = Shared { await parallel(8) { youth(seed: UInt64($0 % 4 + 1), config: $0 < 4 ? .standard : SimConfig()) } }

    private static func youth(seed: UInt64, config: SimConfig) -> [Look] {
        let organism = Organism(seed: seed, config: config)
        return [15.0, 25, 40, 60, 100, 150].map { time in
            while organism.time < time { organism.step() }
            let root = organism.root, best = organism.branches.filter { $0.parent == root.id && $0.isLiving }.max { $0.radius < $1.radius }
            return Look(time: time, length: root.length, thickness: 2 * root.radius, ratio: root.radius / (best?.radius ?? .nan), childLength: best?.length ?? 0)
        }
    }

    @Test(arguments: 0..<4) func theSeedlingIsSlender(life: Int) async {
        let now = await Self.youths.value[life], before = await Self.youths.value[life + 4]
        for (look, old) in zip(now, before) where look.time <= 60 {
            #expect(look.length / look.thickness > 18, "\(look)")
            #expect(look.thickness < 0.62 * old.thickness, "\(look), before \(old)")
            #expect(look.length == old.length)
        }
        // Its body comes with age, and gradually.
        for (a, b) in zip(now, now.dropFirst()) { #expect(b.thickness > a.thickness) }
    }

    @Test(arguments: 0..<4) func theTrunkIsToItsFirstLimbAsTheLawHasIt(life: Int) async {
        let looks = await Self.youths.value[life].filter { $0.childLength > 1.5 }
        #expect(looks.count >= 4)
        for look in looks { #expect(abs(look.ratio - Golden.phi) < 0.25, "\(look)") }
    }

    /// Lives of 20,000 s, in a small organism.
    private struct Life {
        /// Limbs borne at milestones, by their ordinals; the others came by regeneration.
        var lawful: [Int: Double] = [:], milestones = 0
        var clock: [(time: Double, length: Double)] = [], isGrowing = false, farthest = 0.0, outermost = 0.0, thickness = 0.0
    }

    private static let long = Shared {
        await parallel(4) { index -> Life in
            var config = SimConfig.standard
            (config.yolk, config.environmentSupply) = (170, 2.5)
            (config.maxLiving, config.maxActiveTips, config.maxRetained) = (500, 150, 1200)
            let organism = Organism(seed: UInt64(index + 1), config: config)
            var life = Life()
            while organism.tick < 200_000 {
                for _ in 0..<50 {
                    organism.advance(ticks: 100)
                    for branch in organism.branches where branch.parent == 0 && !branch.isRegeneration { life.lawful[branch.childOrdinal] = branch.attachS }
                }
                let root = organism.root
                life.clock.append((organism.time, root.length))
                life.farthest = max(life.farthest, simd_length(root.sample(at: root.length).position))
                for branch in organism.branches where branch.parent == root.id && branch.isLiving { life.outermost = max(life.outermost, branch.attachS) }
            }
            life.milestones = organism.root.milestoneCount
            life.isGrowing = organism.root.isGrowing
            life.thickness = 2 * organism.root.radius
            return life
        }
    }

    @Test(arguments: 0..<4) func theFounderGrowsForAsLongAsItLives(life: Int) async {
        let life = await Self.long.value[life], last = life.clock.last!
        #expect(last.time >= 20_000 && life.isGrowing)
        #expect(last.length > 144)
        for (a, b) in zip(life.clock, life.clock.dropFirst()) { #expect(b.length > a.length, "at \(a.time)") }
        // A limb for every milestone, each at its lawful place, none left out and none twice.
        let lawful: [Double] = [5, 8, 13, 21, 34, 55, 89, 144]
        #expect(life.milestones == lawful.count && life.lawful.keys.sorted() == Array(lawful.indices))
        for (ordinal, place) in lawful.enumerated() { #expect(abs((life.lawful[ordinal] ?? .nan) - place) < 1e-9, "\(ordinal): \(life.lawful[ordinal] ?? .nan)") }
        // It bears life far out, and stays with its body.
        #expect(life.outermost > 89)
        #expect(life.farthest < 95)
        #expect(last.length / life.thickness > 8)
    }

    /// The trunk at one time: how many times as stout as its stoutest limb, its share of all volume, its longest bare stretch, and how
    /// near it comes to running through itself: the most that thickness (as a radius) times curvature is anywhere, 1 where it does.
    private struct Age { var time, ratio, share, length, bare, fold: Double }

    private static let ageSeeds: [UInt64] = [1, 3, 5]

    /// Curvature of the centreline at every node but the last.
    private static func bends(of branch: Branch) -> [Double] {
        let nodes = Array(branch.nodes)
        return zip(nodes, nodes.dropFirst()).map { asin(min(simd_length(simd_cross($0.frame.tangent, $1.frame.tangent)), 1)) / ($1.s - $0.s) }
    }

    /// Seeds 1, 3 and 5 at full size from 1000 s to 6000 s, by the rules of now and then by those of before.
    private static let ages = Shared {
        await parallel(6) { index -> [Age] in
            let organism = Organism(seed: ageSeeds[index % 3], config: index < 3 ? .standard : SimConfig())
            organism.advance(ticks: 10_000)
            return (0...20).map { look in
                if look > 0 { organism.advance(ticks: 2500) }
                let root = organism.root, limbs = organism.branches.filter { $0.parent == root.id && $0.isLiving }
                func volume(_ branch: Branch) -> Double { branch.radius * branch.radius * branch.length }
                let stoutest = root.nodeRadii.max()!, places = [0] + limbs.map(\.attachS).sorted() + [root.length]
                return Age(time: organism.time, ratio: stoutest / (limbs.map(\.radius).max() ?? .nan), share: volume(root) / organism.branches.reduce(0) { $0 + volume($1) },
                           length: root.length, bare: zip(places, places.dropFirst()).map { $1 - $0 }.max()!,
                           fold: zip(bends(of: root), root.nodeRadii).map { $0 * $1 }.max()!)
            }
        }
    }

    private func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

    /// The old trunk is on the whole less than φ times as stout as its stoutest limb and never near twice, and has less of all volume than by
    /// the rules of before. (The ratio is highest later, about 1.6 at 20,000 s, which takes too long for a test.)
    /// For a while a first limb may be the stouter one, if it is borne at 8 lengths, where the trunk still narrows to its horn.
    @Test(arguments: 0..<3) func theOldTrunkIsInProportion(life: Int) async {
        let ages = await Self.ages.value[life], before = await Self.ages.value[life + 3]
        for age in ages { #expect(age.ratio < 1.8 && age.ratio > 0.8, "\(age)") }
        #expect(mean(ages.map(\.ratio)) < Golden.phi)
        #expect(mean(ages.map(\.share)) < 0.9 * mean(before.map(\.share)), "before \(mean(before.map(\.share)))")
    }

    /// Its longest bare stretch is under 25 lengths on average over its ages. Where a limb dies there is a wider gap until others have
    /// come, but never one of 40.
    @Test(arguments: 0..<3) func theTrunkIsNeverABarePole(life: Int) async {
        let ages = await Self.ages.value[life]
        #expect(mean(ages.map(\.bare)) < 25, "\(mean(ages.map(\.bare)))")
        for age in ages { #expect(age.bare < 40, "\(age)") }
    }

    /// Nowhere does it bend so tightly that its skin would run through itself, and it never will: a bend stays as it was laid down,
    /// while the trunk goes on widening, but to no more than a radius of 17.5, see below. Near the base its horn is narrower for good. (Seeds 1 to 24 for 4000 s, and three at full size with the girth that they have.)
    @Test func itsBendsAreWideEnoughForItsLaterGirth() async {
        for life in 0..<3 { for age in await Self.ages.value[life] { #expect(age.fold < 0.45, "seed \(Self.ageSeeds[life]) at \(age)") } }
        let folds = await Self.travels.value.map(\.fold)
        #expect(folds.max()! < 1, "\(folds)")
    }

    /// However long it is and whatever it bears, it levels off within its bends. Up to a radius of 12, which it does not reach within a
    /// day, that changes nothing; and it never shrinks.
    @Test func itsGirthLevelsOffWithinItsBends() {
        let config = SimConfig.standard, bend = 1 / Branch.tightestBend(parent: nil, at: 1000, config)
        var founder = Taper(scale: 1, config: config, reach: config.founderReach), other = Taper(scale: 1, config: config)
        #expect(bend == 18)
        (founder.length, other.length) = (1000, 1000)
        founder.addSupport(for: 0, attachS: 500)
        other.addSupport(for: 0, attachS: 500)
        var last = 0.0
        for load in stride(from: 1.0, through: 100, by: 0.5) {
            _ = founder.strengthen(consolidation: 1) { _ in pow(load, config.pipeExponent) }
            _ = other.strengthen(consolidation: 1) { _ in pow(load, config.pipeExponent) }
            let radius = founder.radius(at: 400)
            #expect(radius >= last && radius <= 0.98 * bend, "\(load)")
            last = radius
        }
        #expect(last > 0.9 * bend && other.radius(at: 400) > 90)
        // All along it, and falling toward the tip.
        let along = stride(from: 0.0, to: 1000, by: 5).map { founder.radius(at: $0) }
        #expect(zip(along, along.dropFirst()).allSatisfy { $0 >= $1 - 1e-9 })
    }

    /// Beyond 95 units from the origin there is no food, and nothing that it bears there lives. So it turns home well before, also when it
    /// has gone straight out. (Seeds 1 to 24; it is the third that went out to 104 at full size, and stayed bare from there on.)
    @Test func theTrunkStaysWhereThereIsFood() async {
        let farthest = await Self.travels.value.map(\.farthest)
        #expect(farthest.max()! < 80, "\(farthest)")
    }

    /// How far from the origin the trunk goes in 4000 s, and the most that its greatest girth ever times its curvature is, in small organisms.
    private static let travels = Shared {
        await parallel(24) { index -> (farthest: Double, fold: Double) in
            var config = SimConfig.standard
            (config.yolk, config.environmentSupply) = (170, 2.5)
            (config.maxLiving, config.maxActiveTips, config.maxRetained) = (500, 150, 1200)
            let organism = Organism(seed: UInt64(index + 1), config: config)
            organism.advance(ticks: 40_000)
            let root = organism.root
            return (root.nodes.map { simd_length($0.position) }.max()!,
                    zip(bends(of: root), root.nodes).map { $0 * min(17.5, root.taper.tipRadius + Surface.hornSlope * $1.s) }.max()!)
        }
    }

    /// dL/dt = v (reach / L)³ at best.
    @Test(arguments: 0..<4) func itsLengthHasABound(life: Int) async {
        let config = SimConfig.standard, reach = config.founderReach!
        for (time, length) in await Self.long.value[life].clock {
            #expect(length < 1.01 * pow(pow(reach, 4) + 4 * pow(reach, 3) * config.growthVelocity * time, 0.25))
        }
        // Also over a year.
        var length = reach
        for _ in 0..<365 * 24 { length += config.founderPace(atLength: length) * config.growthVelocity * 3600 }
        #expect(length < 1500)
    }

    /// With the rules of before, which saved lives keep, it ends as it did, and its file says nothing of the new ones.
    @Test func aLifeOfBeforeKeepsItsRules() throws {
        let organism = Organism(seed: 1, config: SimConfig())
        organism.advance(ticks: 10_000)
        #expect(!organism.root.isGrowing)
        #expect(abs(organism.root.length - 107.7) < 0.05)
        let file = PersistenceTests.bytes(of: organism)
        for name in ["founderReach", "youthfulSubstance", "youth"] { #expect(file.range(of: Data(name.utf8)) == nil) }
    }
}
