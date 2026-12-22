import simd

/// A significant moment in the organism's life (SPEC §27).
public struct BioEvent: Codable, Equatable {
    public enum Kind: Int, Codable, CaseIterable {
        case branch, mutation, regeneration, collapse, lineage, dormancy, awakening, fusion, membrane, death, fan
    }

    /// What happened to a membrane or a fan.
    public struct MembraneChange: Codable, Equatable {
        public enum Change: Int, Codable, CaseIterable { case formed, torn, lost }
        /// `Membrane.id` or `Fan.id`.
        public let id: Int
        public let change: Change
    }

    /// Persistent and unique, such as "BRANCH-000184".
    public let id: String
    public let kind: Kind
    public let time: Double
    public let branch: BranchID
    public let position: SIMD3<Double>
    /// How much it matters: the scale of the branch concerned, for a mutation the
    /// largest relative change, and for a membrane or a fan its `size`.
    public let magnitude: Double
    /// For events of kind `membrane`; `branch` is then its `branchB`.
    public let membrane: MembraneChange?
    /// For events of kind `fan`; `branch` is then the limb that bears it.
    public let fan: MembraneChange?
}

/// The latest events in chronological order, and how many there ever were of each kind.
public struct EventLog {
    public static let capacity = 2048
    private var ring: [BioEvent] = []
    private var oldest = 0
    private var counts = [Int](repeating: 0, count: BioEvent.Kind.allCases.count)

    public var recent: [BioEvent] { Array(ring[oldest...] + ring[..<oldest]) }

    public func count(of kind: BioEvent.Kind) -> Int { counts[kind.rawValue] }

    mutating func record(_ kind: BioEvent.Kind, time: Double, branch: Branch, magnitude: Double? = nil,
                         at position: SIMD3<Double>? = nil, membrane: BioEvent.MembraneChange? = nil,
                         fan: BioEvent.MembraneChange? = nil) {
        counts[kind.rawValue] += 1
        let digits = String(counts[kind.rawValue])
        let padding = String(repeating: "0", count: max(0, 6 - digits.count))
        let event = BioEvent(id: "\(kind)".uppercased() + "-" + padding + digits, kind: kind, time: time,
                             branch: branch.id, position: position ?? branch.base.position,
                             magnitude: magnitude ?? branch.scale, membrane: membrane, fan: fan)
        if ring.count < Self.capacity {
            ring.append(event)
        } else {
            ring[oldest] = event
            oldest = (oldest + 1) % Self.capacity
        }
    }

    func digest(into digest: inout StateDigest) {
        counts.forEach { digest.add($0) }
        for event in recent {
            // The kind and the counts give the ID.
            digest.add(event.kind.rawValue)
            digest.add(event.time)
            digest.add(event.branch)
            digest.add(event.position)
            digest.add(event.magnitude)
            digest.add(event.membrane?.id ?? -1)
            digest.add(event.membrane?.change.rawValue ?? -1)
            digest.add(event.fan?.id ?? -1)
            digest.add(event.fan?.change.rawValue ?? -1)
        }
    }
}
