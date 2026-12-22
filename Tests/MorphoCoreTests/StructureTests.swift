import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct StructureTests {
    private func grown(ticks: Int, seed: UInt64 = 1) -> Organism {
        let organism = Organism(seed: seed, config: .standard)
        organism.advance(ticks: ticks)
        return organism
    }

    @Test func limbsTaperContinuouslyFromBaseToTip() {
        let organism = grown(ticks: 2500)
        for branch in organism.branches where branch.length > 0 {
            let step = branch.length / 400
            var previous = branch.radius
            for k in 1...400 {
                let radius = branch.taper.radius(at: Double(k) * step)
                #expect(radius <= previous)
                // No shoulder: over 1/400 of its length a limb loses little of its base.
                #expect(previous - radius < 0.05 * branch.radius)
                previous = radius
            }
            let tip = SimConfig.standard.growthRadius * branch.genome[.structuralThickness] * branch.scale
            #expect(abs(previous - tip) < 1e-9)
        }
    }

    @Test func radiiNeverShrinkAndGrowGradually() {
        let organism = grown(ticks: 1500)
        let stations = organism.branches.map { branch in (0...4).map { branch.length * Double($0) / 4 } }
        func radii() -> [[Double]] {
            zip(organism.branches, stations).map { branch, stations in stations.map { branch.taper.radius(at: $0) } }
        }
        var before = radii()
        let first = before
        for _ in 0..<800 {
            organism.step()
            let after = radii()
            for (branch, (old, new)) in zip(organism.branches, zip(before, after)) {
                for (a, b) in zip(old, new) {
                    #expect(b >= a * (1 - 1e-12))
                    #expect(b - a < 0.05 * branch.radius)
                }
            }
            before = after
        }
        #expect(before[0][0] > 1.5 * first[0][0])
    }

    @Test func parentsCarryTheirChildren() {
        let organism = grown(ticks: 2600)
        for child in organism.branches.dropFirst() {
            let parent = organism.branch(id: child.parent!)!
            // A little less where the parent has not yet had its turn to adapt.
            #expect(parent.taper.radius(at: child.attachS) > 0.93 * child.radius)
        }
        // The hierarchy is plain to see.
        let medians = (0...4).map { generation in
            organism.branches.filter { $0.generation == generation }.map(\.radius).sorted()
        }.map { $0[$0.count / 2] }
        for (parent, child) in zip(medians, medians.dropFirst()) { #expect(parent > 1.5 * child) }
    }

    @Test func ageAndEnergyFlowThickenALimbAtRest() {
        func radius(flow: Double) -> (before: Double, after: Double) {
            var config = SimConfig.standard
            config.fibonacciUnit = 1000
            let organism = Organism(seed: 1, config: config)
            organism.advance(ticks: 1000)
            organism.setVelocity(0, of: organism.root)
            organism.root.energyFlow = flow
            let before = organism.root.radius
            organism.advance(ticks: 3000)
            return (before, organism.root.radius)
        }
        let neutral = radius(flow: 1), rich = radius(flow: 1.5), poor = radius(flow: 0.2)
        #expect(neutral.after > 1.05 * neutral.before)
        #expect(rich.after > 1.2 * neutral.after)
        #expect(poor.after == poor.before)
    }

    // What the renderer relies on: no radius moves without a new revision, and a branch
    // whose radii hardly move is left alone.
    @Test func changesOfRadiusAreReportedAndSparing() {
        let organism = grown(ticks: 1600)
        for branch in organism.branches where branch.id > 0 { organism.setVelocity(0, of: branch) }
        organism.step()
        let resting = organism.branches.dropFirst()
        var reports = 0
        for _ in 0..<1500 {
            let radii = resting.map { [$0.radius, $0.taper.radius(at: $0.length / 2)] }
            let seen = organism.revision
            organism.step()
            let changed = Set(organism.changedBranches(since: seen))
            for (branch, old) in zip(resting, radii) {
                if [branch.radius, branch.taper.radius(at: branch.length / 2)] != old {
                    #expect(changed.contains(branch.id))
                }
                if changed.contains(branch.id) && branch.id < resting.endIndex { reports += 1 }
            }
        }
        #expect(reports > resting.count)
        #expect(reports < 60 * resting.count, "\(reports) reports for \(resting.count) branches")
    }

    // Grown freely to length 60, then with only the main limbs still growing, in place of
    // the economy that will hold the population there.
    @Test func theTrunkIsSubstantialAtLength89() {
        let organism = grown(ticks: 3000)
        let early = organism.root.radius
        while organism.root.length < 89 - 1e-6 {
            for branch in organism.branches where branch.velocity > 0 && branch.generation > 2 {
                organism.setVelocity(0, of: branch)
            }
            organism.step()
        }
        let radius = organism.root.radius
        #expect(radius > 5 && radius < 7, "trunk radius \(radius)")
        #expect(radius > 1.2 * early)
    }

    @Test func theReferenceLawKeepsAConstantRadius() {
        let organism = Organism(seed: 1, config: .referenceLaw)
        organism.advance(ticks: 1500)
        for branch in organism.branches {
            #expect(branch.nodes.allSatisfy { $0.radius == SimConfig.referenceLaw.growthRadius })
        }
    }

    // MARK: Storage

    @Test func nodesAreTheSameHoweverTheyAreRead() {
        let organism = grown(ticks: 2000)
        for branch in organism.branches {
            let list = Array(branch.nodes)
            #expect(list.count == branch.nodes.count)
            #expect(list.indices.allSatisfy { list[$0] == branch.nodes[$0] })
            #expect(branch.nodes.last == list.last)
        }
        #expect(organism.root.nodes.count > 100)
    }

    // MARK: Independence of limbs

    /// The branches by their ordinals along the ancestry, which do not depend on IDs.
    private func byAncestry(_ organism: Organism) -> [[Int]: Branch] {
        var paths: [[Int]] = [[]]
        for branch in organism.branches.dropFirst() { paths.append(paths[branch.parent!] + [branch.childOrdinal]) }
        return Dictionary(uniqueKeysWithValues: zip(paths, organism.branches))
    }

    @Test func anEventInOneLimbLeavesTheOthersAlone() {
        var config = SimConfig.standard
        config.steeringStrength = 0  // tips do sense each other, by design
        func grown(stopping: Bool) -> Organism {
            let organism = Organism(seed: 5, config: config)
            organism.advance(ticks: 300)
            if stopping { organism.setVelocity(0, of: organism.branch(id: organism.root.children[0])!) }
            organism.advance(ticks: 2000)
            return organism
        }
        let undisturbed = byAncestry(grown(stopping: false)), disturbed = byAncestry(grown(stopping: true))
        #expect(disturbed.count < undisturbed.count - 50)
        var renumbered = 0, compared = 0
        for (path, branch) in disturbed where path.first != 0 {
            let other = undisturbed[path]!
            #expect(branch.bornAt == other.bornAt)
            #expect(branch.genome == other.genome)
            if path.isEmpty {
                // The trunk carries less, but its course is the same.
                #expect(branch.nodes.map(\.position) == other.nodes.map(\.position))
            } else {
                #expect(branch.nodes == other.nodes)
            }
            compared += 1
            renumbered += branch.id == other.id ? 0 : 1
        }
        #expect(compared > 50)
        #expect(renumbered > 30)
    }

    @Test func aLongRunIsDeterministicAtAFixedTick() {
        #expect(grown(ticks: 2700, seed: 11).stateDigest() == grown(ticks: 2700, seed: 11).stateDigest())
    }
}
