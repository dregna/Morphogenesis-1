import Foundation
import Testing
import simd
@testable import MorphoCore

/// What observers are told, and what a saved state is checked against.
@Suite struct StateTests {
    private static let small: SimConfig = {
        var config = SimConfig.standard
        config.yolk = 170
        config.environmentSupply = 4
        config.maxLiving = 1200
        config.maxActiveTips = 300
        config.maxRetained = 2400
        return config
    }()

    private static func grown(seed: UInt64 = 1) -> Organism {
        let organism = Organism(seed: seed, config: small)
        organism.advance(ticks: 7000)
        return organism
    }

    // MARK: Observers

    /// Everything about a branch that changes in single events.
    private struct Snapshot: Equatable {
        var children: [BranchID], scars: [Scar], supports: [Int?]
        var state: LifeState, diedAt: Double?, fusedTo: BranchID?, isEngulfed: Bool
        var velocity: Double, closingLength: Double?, milestoneCount: Int

        init(_ branch: Branch) {
            (children, scars, supports) = (branch.children, branch.scars, branch.taper.supports.map(\.child))
            (state, diedAt, fusedTo, isEngulfed) = (branch.state, branch.diedAt, branch.fusedTo, branch.isEngulfed)
            (velocity, closingLength, milestoneCount) = (branch.velocity, branch.closingLength, branch.milestoneCount)
        }

        func differences(from other: Snapshot) -> [String] {
            [("children", children != other.children), ("scars", scars != other.scars),
             ("supports", supports != other.supports), ("state", state != other.state),
             ("diedAt", diedAt != other.diedAt), ("fusedTo", fusedTo != other.fusedTo),
             ("isEngulfed", isEngulfed != other.isEngulfed), ("velocity", velocity != other.velocity),
             ("closingLength", closingLength != other.closingLength),
             ("milestoneCount", milestoneCount != other.milestoneCount)].filter(\.1).map(\.0)
        }
    }

    private func watch(_ organism: Organism, _ seen: inout [String: Int], _ missed: inout [String: Int]) {
        var known = Dictionary(uniqueKeysWithValues: organism.branches.map { ($0.id, Snapshot($0)) })
        for _ in 0..<3000 {
            let revision = organism.revision
            organism.step()
            let reported = Set(organism.changedBranches(since: revision))
            for branch in organism.branches {
                let now = Snapshot(branch)
                if let before = known[branch.id], before != now {
                    for name in now.differences(from: before) {
                        seen[name, default: 0] += 1
                        if !reported.contains(branch.id) { missed[name, default: 0] += 1 }
                    }
                }
                known[branch.id] = now
            }
        }
    }

    @Test func everyEventIsReportedInTheStepInWhichItHappens() {
        // Some events are rare, and no one life can be counted on to have them all.
        var seen: [String: Int] = [:], missed: [String: Int] = [:]
        let names = ["children", "scars", "supports", "state", "diedAt", "fusedTo", "isEngulfed", "closingLength"]
        for seed in 1...8 as ClosedRange<UInt64> where !names.allSatisfy({ seen[$0] != nil }) { watch(Self.grown(seed: seed), &seen, &missed) }
        #expect(missed.isEmpty, "\(missed) of \(seen)")
        for name in names {
            #expect(seen[name, default: 0] > 0, "\(name)")
        }
    }

    // MARK: Digest

    /// Whether `change` shows in the digest of the organism.
    private func isNoticed(_ change: (Organism) -> Void) -> Bool {
        let organism = Organism(seed: 1, config: Self.small)
        organism.advance(ticks: 1200)
        let before = organism.stateDigest()
        change(organism)
        return organism.stateDigest() != before
    }

    @Test func theDigestTellsWhereTheEnvironmentIsEmpty() {
        func digest(emptying place: SIMD3<Double>) -> UInt64 {
            let organism = Organism(seed: 1, config: .standard)
            organism.economy.environment.take(10, at: place)
            return organism.stateDigest()
        }
        #expect(digest(emptying: SIMD3(2, 2, 2)) == digest(emptying: SIMD3(2, 2, 2)))
        #expect(digest(emptying: SIMD3(2, 2, 2)) != digest(emptying: SIMD3(22, 2, 2)))
        func digest(asking place: SIMD3<Double>) -> UInt64 {
            let organism = Organism(seed: 1, config: .standard)
            organism.economy.environment.compete([.init(collector: 0, place: place, rate: 0.5)])
            return organism.stateDigest()
        }
        #expect(digest(asking: SIMD3(2, 2, 2)) != digest(asking: SIMD3(22, 2, 2)))
    }

    @Test func theDigestCoversTheTissueAsSensed() {
        #expect(isNoticed { $0.tissue.setRadius(0.5, of: $0.branches[1].tissueHandles[1]) })
    }

    @Test func theDigestCoversScars() {
        func scar(_ direction: SIMD3<Double>, _ time: Double) -> (Organism) -> Void {
            { $0.root.scars = [Scar(s: 1, direction: direction, radius: 1, time: time)] }
        }
        func digest(_ change: (Organism) -> Void) -> UInt64 {
            let organism = Organism(seed: 1, config: .standard)
            change(organism)
            return organism.stateDigest()
        }
        #expect(digest(scar(SIMD3(1, 0, 0), 1)) != digest(scar(SIMD3(0, 1, 0), 1)))
        #expect(digest(scar(SIMD3(1, 0, 0), 1)) != digest(scar(SIMD3(1, 0, 0), 2)))
    }

    @Test func theDigestCoversMutations() {
        func digest(_ mutation: Mutation) -> UInt64 {
            let organism = Organism(seed: 1, config: .standard)
            let origin = Branch.Origin(parent: 0, mother: organism.root, lineage: 0, frame: organism.root.base.frame, identity: 1,
                                       mutations: [mutation], random: RandomStream(seed: 1, label: "growth"))
            _ = organism.emerge(origin)
            return organism.stateDigest()
        }
        let mutation = Mutation(trait: .longevity, from: 1, to: 1.1)
        #expect(digest(mutation) == digest(mutation))
        #expect(digest(mutation) != digest(Mutation(trait: .torsion, from: 1, to: 1.1)))
        #expect(digest(mutation) != digest(Mutation(trait: .longevity, from: 0.9, to: 1.1)))
        #expect(digest(mutation) != digest(Mutation(trait: .longevity, from: 1, to: 1.2)))
    }

    @Test func theDigestCoversTheRecentEvents() {
        func digest(at time: Double) -> UInt64 {
            let organism = Organism(seed: 1, config: .standard)
            organism.events.record(.awakening, time: time, branch: organism.root)
            return organism.stateDigest()
        }
        #expect(digest(at: 1) != digest(at: 2))
    }

    /// Looking must not change what is seen. In particular, whether anyone collects the
    /// archive is no part of the organism's state.
    @Test func observersLeaveTheDigestAlone() {
        let watched = Organism(seed: 1, config: Self.small), alone = Organism(seed: 1, config: Self.small)
        var drained = 0
        for _ in 0..<40 {
            watched.advance(ticks: 200)
            alone.advance(ticks: 200)
            drained += watched.drainArchive().count
            let before = watched.stateDigest()
            _ = watched.stats
            _ = watched.events.recent
            _ = watched.changedBranches(since: 0)
            _ = watched.retiredBranches(since: 0)
            _ = watched.nearestSurface(to: SIMD3(3, 3, 3), within: 5)
            for branch in watched.branches {
                _ = watched.mutationHistory(of: branch.id)
                _ = branch.sample(at: branch.length / 2)
                _ = branch.nodes.last
            }
            #expect(watched.stateDigest() == before)
        }
        #expect(drained > 500)
        #expect(watched.stats.archived == drained && alone.stats.archived == drained)
        #expect(watched.stateDigest() == alone.stateDigest())
    }

    @Test func theDigestCoversEveryFieldOfTheConfiguration() throws {
        let standard = Organism(seed: 1, config: .standard).stateDigest()
        let fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(SimConfig.standard))
            as? [String: Any])
        var missed: [String] = []
        for (key, value) in fields where key != "seed" {
            var changed = fields
            if key == "energyLimited" {
                changed[key] = false
            } else if ["firstThresholdIndex", "structureInterval", "economyInterval", "maxLiving", "maxActiveTips",
                       "maxRetained", "maxMembranes", "maxFans"].contains(key) {
                changed[key] = (value as! NSNumber).intValue + 1
            } else {
                changed[key] = (value as! NSNumber).doubleValue * 1.001 + 0.0001
            }
            let config = try JSONDecoder().decode(SimConfig.self, from: JSONSerialization.data(withJSONObject: changed))
            if Organism(seed: 1, config: config).stateDigest() == standard { missed.append(key) }
        }
        #expect(missed.isEmpty, "\(missed.sorted())")
    }
}
