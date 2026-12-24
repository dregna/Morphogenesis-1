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
        var clock: [(time: Double, length: Double)] = [], borne: [Double] = [], isGrowing = false, farthest = 0.0, outermost = 0.0, thickness = 0.0
    }

    private static let long = Shared {
        await parallel(4) { index -> Life in
            var config = SimConfig.standard
            (config.yolk, config.environmentSupply) = (170, 2.5)
            (config.maxLiving, config.maxActiveTips, config.maxRetained) = (500, 150, 1200)
            let organism = Organism(seed: UInt64(index + 1), config: config)
            var life = Life()
            while organism.tick < 200_000 {
                organism.advance(ticks: 5000)
                let root = organism.root
                life.clock.append((organism.time, root.length))
                life.farthest = max(life.farthest, simd_length(root.sample(at: root.length).position))
                for branch in organism.branches where branch.parent == root.id && branch.isLiving { life.outermost = max(life.outermost, branch.attachS) }
            }
            life.borne = organism.root.taper.supports.map(\.attachS)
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
        // Its limbs of the lengths 89 and 144, each at its lawful place.
        for milestone in [89.0, 144] { #expect(life.borne.contains { abs($0 - milestone) < 0.3 }, "\(milestone) in \(life.borne)") }
        // It bears life far out, and stays with its body.
        #expect(life.outermost > 89)
        #expect(life.farthest < 95)
        #expect(last.length / life.thickness > 8)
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
