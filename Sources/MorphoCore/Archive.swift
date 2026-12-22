import simd

/// What remains of a branch once its tissue is gone.
public struct ArchivedBranch: Codable, Equatable {
    public let id: BranchID
    public let parent: BranchID?
    public let childOrdinal: Int
    public let generation: Int
    public let lineage: BranchID
    public let bornAt: Double
    public let diedAt: Double
    public let retiredAt: Double
    public let scale: Double
    public let length: Double
    public let radius: Double
    /// Milestones it reached, each of which bore a child.
    public let milestones: Int
    public let attachS: Double
    public let base: SIMD3<Double>
    public let tip: SIMD3<Double>
    public let mutations: [Mutation]

    init(_ branch: Branch, at time: Double) {
        id = branch.id
        parent = branch.parent
        childOrdinal = branch.childOrdinal
        generation = branch.generation
        lineage = branch.lineage
        bornAt = branch.bornAt
        diedAt = branch.diedAt ?? time
        retiredAt = time
        scale = branch.scale
        length = branch.length
        radius = branch.radius
        milestones = branch.milestoneCount
        attachS = branch.attachS
        base = branch.base.position
        tip = branch.sample(at: branch.length).position
        mutations = branch.mutations
    }
}

/// Records waiting to be written elsewhere. If nobody drains it, the oldest are dropped
/// and counted.
///
/// Nothing in life depends on it: a branch retires only after all its children have, so
/// every ancestor of a retained branch is itself retained.
struct ArchiveQueue {
    static let capacity = 4096
    private var records: [ArchivedBranch] = []
    private(set) var total = 0
    private(set) var dropped = 0
    var count: Int { records.count }

    mutating func append(_ record: ArchivedBranch) {
        // In blocks, so that dropping does not cost a move of the whole queue each time.
        if records.count >= Self.capacity {
            records.removeFirst(Self.capacity / 4)
            dropped += Self.capacity / 4
        }
        records.append(record)
        total += 1
    }

    func digest(into digest: inout StateDigest) {
        for value in [total, dropped, records.count] { digest.add(value) }
        for record in records {
            for value in [record.id, record.parent ?? -1, record.childOrdinal, record.generation, record.lineage,
                          record.milestones, record.mutations.count] { digest.add(value) }
            for value in [record.bornAt, record.diedAt, record.retiredAt, record.scale, record.length, record.radius,
                          record.attachS] { digest.add(value) }
            digest.add(record.base)
            digest.add(record.tip)
            for mutation in record.mutations { mutation.digest(into: &digest) }
        }
    }

    mutating func drain() -> [ArchivedBranch] {
        defer { records = [] }
        return records
    }
}
