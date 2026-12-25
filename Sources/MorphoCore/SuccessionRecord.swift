/// What a save holds of a limb for the sake of the succession, apart from what every limb has. It is written only in lives that
/// have one, since version 2 of the format.
///
/// To add a field: raise `SaveFile.formatVersion`, put it last in all three places here, read it by `ByteReader.version` with the
/// value that suits earlier files, and take it up in `Branch.init(reading:)`.
struct SuccessionRecord {
    var forebear: BranchID?
    var generation: Int
    var isLeading: Bool
    var rank: Int
    var axisDistance: Double
    /// They came from the mother, who may be gone.
    var founderDistance: Double
    var membraneAffinity: Double
    var rear: Double
    var successor: BranchID?
    var stump: Double?
    var haste: Double
    var hasResigned: Bool

    init(_ branch: Branch) {
        (forebear, generation, isLeading) = (branch.forebear, branch.generation, branch.isLeading)
        (rank, axisDistance, founderDistance) = (branch.rank, branch.axisDistance, branch.founderDistance)
        (membraneAffinity, rear) = (branch.membraneAffinity, branch.rear)
        (successor, stump, haste, hasResigned) = (branch.successor, branch.stump, branch.haste, branch.hasResigned)
    }

    func write(to writer: inout ByteWriter) {
        writer.put(forebear)
        writer.put(generation)
        writer.put(isLeading)
        writer.put(rank)
        writer.put(axisDistance)
        writer.put(founderDistance)
        writer.put(membraneAffinity)
        writer.put(rear)
        writer.put(successor)
        writer.put(stump)
        writer.put(haste)
        writer.put(hasResigned)
    }

    init(reading reader: inout ByteReader) throws {
        forebear = try reader.optionalInt(in: Plausible.ids, "branch")
        generation = try reader.int(in: 0...Plausible.count, "generation")
        isLeading = try reader.bool()
        rank = try reader.int(in: 0...Plausible.chain, "rank")
        axisDistance = try reader.double(in: 0...ByteReader.largest, "distance")
        founderDistance = try reader.double(in: 0...ByteReader.largest, "distance")
        membraneAffinity = try reader.double(in: -1000...1000, "affinity")
        rear = try reader.double()
        successor = try reader.optionalInt(in: Plausible.ids, "branch")
        stump = try reader.optionalDouble()
        haste = try reader.double(in: 1e-3...1e3, "haste")
        hasResigned = try reader.bool()
    }
}
