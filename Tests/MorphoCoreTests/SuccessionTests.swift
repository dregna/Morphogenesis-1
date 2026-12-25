import Foundation
@testable import MorphoCore
import simd
import Testing

/// Lives without a centre, see `Succession`. They are in the making: this holds the prototype to what the design promises.
struct SuccessionTests {
    /// Lives by earlier rules know nothing of any of this.
    @Test func earlierRulesHaveNoSuccession() throws {
        for config in [SimConfig(), .standard] {
            #expect(config.succession == nil)
            let text = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
            #expect(!text.contains("succession"))
        }
        let copy = try JSONDecoder().decode(SimConfig.self, from: JSONEncoder().encode(SimConfig.endless))
        #expect(copy == .endless)
    }

    /// Digests taken with the code from before there was a succession.
    @Test(arguments: [(SimConfig(), 0x1fd0_06f1_18c7_aad4), (SimConfig.standard, 0xbcfa_1a60_688b_5ef0)] as [(SimConfig, UInt64)])
    func earlierLivesAreTheSameToTheBit(config: SimConfig, digest: UInt64) {
        let organism = Organism(seed: 396_631_521, config: config)
        organism.advance(ticks: 10_000)
        #expect(organism.stateDigest() == digest)
    }

    /// Their state is not in the format yet, so they must be refused and not saved wrongly.
    @Test func suchLivesAreNotSavedYet() {
        #expect(throws: SaveError.self) { try SimConfig.endless.validate() }
    }

    @Test func thereIsFoodEverywhere() {
        let environment = Environment(config: .endless), bounded = Environment(config: .standard)
        var richest = 0.0
        for k in 0..<200 {
            let far = SIMD3(1e5 + 7 * Double(k), -3e4, 2e5)
            richest = max(richest, environment.availability(at: far, time: 0))
            #expect(bounded.availability(at: far, time: 0) == 0)
        }
        #expect(richest > 0.5)
    }

    @Test func linesOfHeirsDoNotDriftAway() {
        var genome = Genome(), random = RandomStream(seed: 5, label: "growth"), furthest = 0.0
        for _ in 0..<5000 {
            genome = genome.inheritedByHeir(using: &random, intensity: 1).0
            furthest = max(furthest, Trait.allCases.map { abs(genome[$0] - 1) }.max()!)
        }
        #expect(furthest > 0.05 && furthest < 0.35)
    }

    /// One life, watched closely while the lead passes on several times.
    @Test func theLeadPassesOnAndTheOldWithers() {
        let organism = Organism(seed: 1, config: .endless), config = organism.config
        var leads: [BranchID] = [0], milestones: [BranchID: Int] = [:], heirs = 0
        var before: [BranchID: [Double]] = [:]
        while organism.time < 3600 {
            let known = organism.branches.last!.id
            organism.advance(ticks: config.economyInterval)
            let root = organism.root
            if root.id != leads.last { leads.append(root.id) }

            var radii: [BranchID: [Double]] = [:], heads: Set<BranchID> = []
            for branch in organism.branches {
                if branch.isLiving {
                    // All that live hang together: whichever way one goes back, it ends at the same limb.
                    var head = branch
                    while let mother = head.mother { head = mother }
                    heads.insert(head.id)
                    if let mother = branch.mother { #expect(mother.isLiving || branch.succeeds, "limb \(branch.id) lives on what is dead") }
                    // No tissue is there without that on which it stands.
                    if let mother = branch.mother, !branch.succeeds { #expect(mother.rear < branch.attachS) }
                }
                if branch.id > known, let mother = branch.mother {
                    #expect(simd_distance(branch.base.position, mother.sample(at: branch.attachS).position) < 1e-9)
                    if branch.isLeading {
                        heirs += 1
                        #expect(branch.scale == config.heirScale(ofParent: mother.scale))
                        // Only need opens a centre on another limb that is to lead.
                        #expect(mother.isLeading || branch.isRegeneration)
                        if !branch.isRegeneration {
                            let unit = config.expressed(by: mother.genome).fibonacciUnit * mother.scale
                            #expect(abs(branch.attachS - unit * Fibonacci.value(5 + branch.childOrdinal)) < 1e-9)
                            #expect(5 + branch.childOrdinal >= config.succession!.heirIndex)
                        }
                    }
                }
                milestones[branch.id] = max(milestones[branch.id] ?? 0, branch.milestoneCount)
                guard branch.isLeading else { continue }
                // Tissue narrows gradually.
                let now = stride(from: 0, through: branch.length, by: 2).map { branch.surfaceRadius(at: $0) }
                if let old = before[branch.id] {
                    for (a, b) in zip(old, now) { #expect(b > a - 0.35, "limb \(branch.id) leaps from \(a) to \(b)") }
                }
                radii[branch.id] = now
            }
            #expect(heads.count == 1, "the living hang on \(heads.sorted()) at \(organism.time)")
            before = radii
        }
        #expect(leads.count >= 4)
        #expect(leads == leads.sorted())
        #expect(organism.branch(id: 0) == nil, "nothing is left of the beginning")
        #expect(heirs >= leads.count)
        #expect(milestones[0]! >= 7)
        #expect(organism.stats.living > 500)
        #expect(organism.root.nodes[0].birth > 0)
    }

    /// With hardly any axes in the lead the last one once starved, old and alone, and bore no heir: after 3600 s one limb was left.
    @Test func theLastAxisIsNotTheEnd() {
        var config = SimConfig.endless
        config.succession!.leaders = 2
        let organism = Organism(seed: 1, config: config)
        organism.advance(ticks: 36_000)
        #expect(organism.stats.living > 500 && organism.soundLeaders > 0)
    }

    @Test func theSameSeedGivesTheSameLife() {
        let lives = (0..<2).map { _ in Organism(seed: 3, config: .endless) }
        for life in lives { life.advance(ticks: 20_000) }
        #expect(lives[0].stateDigest() == lives[1].stateDigest())
    }
}
