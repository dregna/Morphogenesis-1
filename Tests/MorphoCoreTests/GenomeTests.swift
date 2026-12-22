import Foundation
import Testing
@testable import MorphoCore

/// Swift Testing has a `Trait` of its own.
private typealias GeneticTrait = MorphoCore.Trait

@Suite struct GenomeTests {
    private static let notYetConsumed: Set<GeneticTrait> = [
        .energyCollection, .maintenanceCost, .membraneFormation, .membraneElasticity,
        .regenerationTendency, .longevity,
    ]

    @Test func thereAreTwentyTraitsAndTheFounderLiesWithinTheirRanges() {
        #expect(GeneticTrait.allCases.count == 20)
        let founder = Genome()
        for trait in GeneticTrait.allCases {
            #expect(trait.range.contains(founder[trait]))
            #expect(trait.range.lowerBound > 0)
            #expect(trait.mutationDeviation > 0 && trait.mutationDeviation <= 0.1)
        }
    }

    @Test(arguments: [1.0, 5])
    func traitsStayInRangeOverTenThousandGenerations(intensity: Double) {
        var random = RandomStream(seed: 4, label: "test")
        var genome = Genome()
        var lowest = genome, highest = genome
        var outside = 0
        for _ in 0..<10_000 {
            genome = genome.inherited(using: &random, intensity: intensity).0
            for trait in GeneticTrait.allCases {
                if !trait.range.contains(genome[trait]) { outside += 1 }
                lowest[trait] = min(lowest[trait], genome[trait])
                highest[trait] = max(highest[trait], genome[trait])
            }
        }
        #expect(outside == 0)
        // They wander through a good part of the range, not around the founder's value.
        for trait in GeneticTrait.allCases {
            let range = trait.range.upperBound - trait.range.lowerBound
            #expect(highest[trait] - lowest[trait] > range / 2, "\(trait)")
        }
    }

    @Test func mutationsAreSmallAndAccountForEveryDifference() {
        var random = RandomStream(seed: 5, label: "test")
        let parent = Genome()
        var count = 0
        for _ in 0..<500 {
            let (child, mutations) = parent.inherited(using: &random, intensity: 1)
            count += mutations.count
            var rebuilt = parent
            for mutation in mutations {
                #expect(mutation.from == parent[mutation.trait])
                #expect(mutation.to != mutation.from)
                #expect(abs(mutation.to - mutation.from) <= 3 * mutation.trait.mutationDeviation + 1e-12)
                rebuilt[mutation.trait] = mutation.to
            }
            #expect(rebuilt == child)
        }
        #expect(count > 1000 && count < 4000)
    }

    @Test func atZeroIntensityTheCopyIsExact() {
        var random = RandomStream(seed: 6, label: "test")
        var parent = Genome()
        parent[.torsion] = 1.3
        let (child, mutations) = parent.inherited(using: &random, intensity: 0)
        #expect(child == parent)
        #expect(mutations.isEmpty)
    }

    @Test func mutationsPersistDownTheLineage() {
        let organism = Organism(seed: 2, config: .standard)
        organism.advance(ticks: 2250)
        #expect(organism.root.genome == Genome())
        for child in organism.branches.dropFirst() {
            var expected = organism.branch(id: child.parent!)!.genome
            for mutation in child.mutations { expected[mutation.trait] = mutation.to }
            #expect(child.genome == expected)
        }
        // The history of a late branch leads from the founder to its own genome.
        let last = organism.branches.max { ($0.generation, $0.id) < ($1.generation, $1.id) }!
        #expect(last.generation >= 5)
        let history = organism.mutationHistory(of: last.id)
        var genome = Genome()
        for (_, mutation) in history {
            #expect(genome[mutation.trait] == mutation.from)
            genome[mutation.trait] = mutation.to
        }
        #expect(genome == last.genome)
        #expect(Set(history.map(\.branch)).count > 2)
    }

    @Test func theReferenceLawNeverMutates() {
        let organism = Organism(seed: 2, config: .referenceLaw)
        organism.advance(ticks: 2000)
        #expect(organism.branches.count > 50)
        #expect(organism.branches.allSatisfy { $0.genome == Genome() && $0.mutations.isEmpty })
    }

    /// Everything about a childless-to-young organism's shape that a trait could alter.
    private func form(_ genome: Genome, steering: Bool) -> [Double] {
        var config = SimConfig.standard
        config.mutationIntensity = 0
        if !steering { config.steeringStrength = 0 }
        let organism = Organism(seed: 3, config: config, founder: genome)
        organism.advance(ticks: 1100)
        return organism.branches.flatMap { branch -> [Double] in
            let tip = branch.sample(at: branch.length)
            return [tip.position.x, tip.position.y, tip.position.z, branch.length, branch.radius]
        }
    }

    @Test(arguments: GeneticTrait.allCases)
    fileprivate func everyFormTraitShapesTheOrganism(trait: GeneticTrait) {
        // This one changes how descendants vary, not this branch.
        guard trait != .mutationProbability else { return }
        var genome = Genome()
        genome[trait] = trait.range.upperBound
        let changes = form(genome, steering: true) != form(Genome(), steering: true)
        #expect(changes == !Self.notYetConsumed.contains(trait))
    }

    @Test func mutationProbabilityIsItselfInherited() {
        func mutations(_ probability: Double) -> Int {
            var random = RandomStream(seed: 7, label: "test")
            var genome = Genome()
            genome[.mutationProbability] = probability
            return (0..<500).reduce(0) { sum, _ in sum + genome.inherited(using: &random, intensity: 1).1.count }
        }
        #expect(Double(mutations(2)) > 3 * Double(mutations(0.5)))
    }

    @Test func genomesSurviveCoding() throws {
        var genome = Genome()
        genome[.torsion] = 1.2345678901234567
        #expect(try JSONDecoder().decode(Genome.self, from: JSONEncoder().encode(genome)) == genome)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Genome.self, from: Data("[1, 2]".utf8)) }
        let wild = try JSONEncoder().encode([Double](repeating: 50, count: 20))
        let decoded = try JSONDecoder().decode(Genome.self, from: wild)
        for trait in GeneticTrait.allCases { #expect(decoded[trait] == trait.range.upperBound) }
    }
}
