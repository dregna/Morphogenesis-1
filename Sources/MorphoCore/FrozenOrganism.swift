/// An organism's whole state at one moment, sharing nothing with it that can change.
///
/// To make one only what branches hold is copied, and their long centrelines not even that:
/// arrays are shared until the organism next writes to them. The rest of the work is in
/// `encode`, which any thread may do. `Organism.init(reading:)` is its counterpart.
struct FrozenOrganism {
    private let config: SimConfig
    private let counters: [Int]
    private let retirements: [(revision: Int, ids: [BranchID])]
    private let economy: Economy
    private let events: EventLog
    private let archive: ArchiveQueue
    private let membranes: [Membrane]
    private let fans: [Fan]
    private let lines: [Centreline]
    private let limbs: [UInt8]
    /// How branches are sensed, which lags behind what they are.
    private let radii: [UInt8]

    init(config: SimConfig, counters: [Int], retirements: [(revision: Int, ids: [BranchID])], economy: Economy,
         events: EventLog, archive: ArchiveQueue, membranes: [Membrane], fans: [Fan], branches: [Branch],
         tissue: SpatialHash) {
        (self.config, self.counters, self.retirements, self.economy) = (config, counters, retirements, economy)
        (self.events, self.archive, self.membranes, self.fans) = (events, archive, membranes, fans)
        lines = branches.map(\.line)
        var limbs = ByteWriter(), radii = ByteWriter()
        limbs.reserve(1000 * branches.count)
        for branch in branches {
            branch.write(to: &limbs)
            for handle in branch.tissueHandles { radii.put(Float(tissue.radius(of: handle))) }
        }
        (self.limbs, self.radii) = (limbs.bytes, radii.bytes)
    }

    /// Throws if this is a life that `init(reading:)` would refuse because of its configuration.
    func validate() throws { try config.validate() }

    func encode() -> [UInt8] {
        var writer = ByteWriter()
        config.write(to: &writer)
        counters.forEach { writer.put($0) }
        writer.put(retirements.count)
        for (revision, ids) in retirements {
            writer.put(revision)
            writer.put(ids.count)
            ids.forEach { writer.put($0) }
        }
        economy.write(to: &writer)
        events.write(to: &writer)
        archive.write(to: &writer)
        writer.put(lines.count)
        lines.forEach { $0.write(to: &writer) }
        writer.put(raw: limbs)
        writer.put(raw: radii)
        writer.put(membranes.count)
        membranes.forEach { $0.write(to: &writer) }
        writer.put(fans.count)
        fans.forEach { $0.write(to: &writer) }
        return writer.bytes
    }
}
