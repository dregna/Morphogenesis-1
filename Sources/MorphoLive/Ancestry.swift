import Foundation
import MorphoCore

/// One limb on the way from another back to the seed.
public struct Ancestor: Equatable, Sendable {
    public let id: BranchID, parent: BranchID?
    public let generation: Int, childOrdinal: Int, lineage: BranchID
    public let isRegeneration: Bool
    /// How far along its parent it left it, and when.
    public let attachedAt: Double, bornAt: Double, diedAt: Double?
    public let length: Double, radius: Double, scale: Double
    /// Fibonacci milestones it has reached.
    public let milestones: Int
    /// What has changed in it against its parent, in words.
    public let changes: [String]
    /// What it is doing, or that it is gone.
    public let state: String

    /// From this branch as far back as there are limbs. In a life without a centre what bore a limb may have withered away since: then the last of the line
    /// has a parent all the same, and only the records know it.
    static func line(of branch: BranchID, in organism: Organism) -> [Ancestor] {
        var line: [Ancestor] = [], next = organism.branch(id: branch)
        while let limb = next {
            line.append(Ancestor(limb))
            next = limb.forebear.flatMap { organism.branch(id: $0) }
        }
        return line
    }

    /// The same for one that is gone, as far as the records of it reach. The rest of the way may still be there.
    static func line(of branch: BranchID, in records: [ArchivedBranch]) -> [Ancestor] {
        let known = Dictionary(records.map { ($0.id, $0) }) { first, _ in first }
        var line: [Ancestor] = [], next = known[branch]
        while let limb = next, line.count <= known.count {
            line.append(Ancestor(limb))
            next = limb.parent.flatMap { known[$0] }
        }
        return line
    }

    private init(_ limb: Branch) {
        (id, parent, generation, childOrdinal, lineage, isRegeneration) = (limb.id, limb.forebear, limb.generation, limb.childOrdinal, limb.lineage, limb.isRegeneration)
        (attachedAt, bornAt, diedAt) = (limb.attachS, limb.bornAt, limb.diedAt)
        (length, radius, scale, milestones) = (limb.length, limb.radius, limb.scale, limb.milestoneCount)
        (changes, state) = (Self.words(for: limb.mutations), limb.isLiving ? "\(limb.state)" : "dead")
    }

    private init(_ limb: ArchivedBranch) {
        (id, parent, generation, childOrdinal, lineage) = (limb.id, limb.parent, limb.generation, limb.childOrdinal, limb.lineage)
        isRegeneration = limb.isRegeneration
        (attachedAt, bornAt, diedAt) = (limb.attachS, limb.bornAt, limb.diedAt)
        (length, radius, scale, milestones) = (limb.length, limb.radius, limb.scale, limb.milestones)
        (changes, state) = (Self.words(for: limb.mutations), "gone")
    }

    private static func words(for mutations: [Mutation]) -> [String] {
        mutations.map { "\(ResearchText.words("\($0.trait)")) " + String(format: "%.3g → %.3g", $0.from, $0.to) }
    }
}

extension LifeKeeper {
    /// The way from a limb back to the seed: from the organism, and where limbs are gone from the records of its life, in turn.
    /// It ends early where there is no record yet: these are written with the next save. `then` is called on some other queue.
    public func trace(_ branch: BranchID, of runner: SimulationRunner, then: @escaping ([Ancestor]) -> Void) {
        runner.trace(branch) { [self] line in
            if let last = line.last, last.parent == nil { return then(line) }
            records(of: runner.life) { records in
                func goOn(_ line: [Ancestor], from next: BranchID) {
                    let gone = Ancestor.line(of: next, in: records), line = line + gone
                    guard !gone.isEmpty, let parent = gone.last?.parent else { return then(line) }
                    runner.trace(parent) { there in
                        guard let last = there.last, let parent = last.parent else { return then(line + there) }
                        goOn(line + there, from: parent)
                    }
                }
                goOn(line, from: line.last?.parent ?? branch)
            }
        }
    }
}
