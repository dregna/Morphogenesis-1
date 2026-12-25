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
    public var isRegeneration: Bool { childOrdinal >= Branch.regenerationOrdinal }

    init(_ branch: Branch, at time: Double) {
        id = branch.id
        parent = branch.forebear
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

    func write(to writer: inout ByteWriter) {
        writer.put(id)
        writer.put(parent)
        for value in [childOrdinal, generation, lineage, milestones] { writer.put(value) }
        for value in [bornAt, diedAt, retiredAt, scale, length, radius, attachS] { writer.put(value) }
        writer.put(base)
        writer.put(tip)
        Mutation.write(mutations, to: &writer)
    }

    init(reading reader: inout ByteReader) throws {
        id = try reader.int(in: Plausible.ids, "branch")
        parent = try reader.optionalInt(in: Plausible.ids, "branch")
        childOrdinal = try reader.int(in: 0...Plausible.count, "ordinal")
        generation = try reader.int(in: 0...Plausible.count, "generation")
        lineage = try reader.int(in: Plausible.ids, "branch")
        milestones = try reader.int(in: 0...Plausible.count, "milestones")
        (bornAt, diedAt, retiredAt) = (try reader.double(), try reader.double(), try reader.double())
        (scale, length) = (try reader.double(), try reader.double())
        (radius, attachS) = (try reader.double(), try reader.double())
        (base, tip) = (try reader.vector3(), try reader.vector3())
        mutations = try Mutation.list(reading: &reader)
    }

    static func write(_ records: [ArchivedBranch], to writer: inout ByteWriter) {
        writer.put(records.count)
        for record in records { record.write(to: &writer) }
    }

    static func list(reading reader: inout ByteReader) throws -> [ArchivedBranch] {
        try (0..<reader.count(ofSize: 153, "records")).map { _ in try ArchivedBranch(reading: &reader) }
    }
}

/// Records waiting to be written elsewhere. If nobody drains it, the oldest are dropped
/// and counted.
///
/// Nothing in life depends on it: a branch retires only after all its children have, or has been released by them. In a life
/// with one trunk every ancestor of a retained branch is therefore itself retained; in one without a centre, see `Succession`,
/// the line of forebears of what lives goes on here.
struct ArchiveQueue: Equatable {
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

    mutating func drain() -> [ArchivedBranch] {
        defer { records = [] }
        return records
    }

    init() {}

    func write(to writer: inout ByteWriter) {
        ArchivedBranch.write(records, to: &writer)
        writer.put(total)
        writer.put(dropped)
    }

    init(reading reader: inout ByteReader) throws {
        records = try ArchivedBranch.list(reading: &reader)
        total = try reader.int(in: records.count...Plausible.count, "records in all")
        dropped = try reader.int(in: 0...total - records.count, "records dropped")
    }
}
