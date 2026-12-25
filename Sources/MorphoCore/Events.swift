import simd

/// A significant moment in the organism's life (SPEC §27).
public struct BioEvent: Codable, Equatable, Sendable {
    /// The numbers are in every save, and the names in the IDs: never change one or give it to
    /// another kind. A new kind comes last, with a new `SaveFile.formatVersion` and a line in
    /// `count(inVersion:)`.
    public enum Kind: Int, Codable, CaseIterable, Sendable {
        case branch = 0, mutation = 1, regeneration = 2, collapse = 3, lineage = 4, dormancy = 5, awakening = 6, fusion = 7
        case membrane = 8, death = 9, fan = 10
        /// The lead passes on: an heir is from now on what the body grows from, and the axis that bore it gives way.
        case passing = 11

        /// How many there were in this version of the save format.
        static func count(inVersion version: Int) -> Int { version < 2 ? 11 : 12 }
    }

    /// What happened to a membrane or a fan.
    public struct MembraneChange: Codable, Equatable, Sendable {
        /// The numbers are in every save: never change one.
        public enum Change: Int, Codable, CaseIterable, Sendable { case formed = 0, torn = 1, lost = 2 }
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
        let event = BioEvent(id: Self.id(of: kind, number: counts[kind.rawValue]), kind: kind, time: time,
                             branch: branch.id, position: position ?? branch.base.position,
                             magnitude: magnitude ?? branch.scale, membrane: membrane, fan: fan)
        if ring.count < Self.capacity {
            ring.append(event)
        } else {
            ring[oldest] = event
            oldest = (oldest + 1) % Self.capacity
        }
    }

    private static func id(of kind: BioEvent.Kind, number: Int) -> String {
        let digits = String(number)
        return "\(kind)".uppercased() + "-" + String(repeating: "0", count: max(0, 6 - digits.count)) + digits
    }

    init() {}

    func write(to writer: inout ByteWriter) {
        writer.put(counts.count)
        counts.forEach { writer.put($0) }
        writer.put(ring.count)
        for event in recent {
            writer.put(UInt8(event.kind.rawValue))
            writer.put(event.time)
            writer.put(event.branch)
            writer.put(event.position)
            writer.put(event.magnitude)
            for sheet in [event.membrane, event.fan] {
                writer.put(sheet?.id)
                if let sheet { writer.put(UInt8(sheet.change.rawValue)) }
            }
        }
    }

    /// The names of the events follow from the counts.
    init(reading reader: inout ByteReader) throws {
        let kinds = BioEvent.Kind.count(inVersion: reader.version)
        try reader.require(try reader.int(in: 0...100, "kinds of event") == kinds, "kinds of event")
        for kind in 0..<kinds { counts[kind] = try reader.int(in: 0...Plausible.count, "count of events") }
        var numbers = counts, events: [(kind: BioEvent.Kind, make: (String) -> BioEvent)] = []
        for _ in 0..<(try reader.count(ofSize: 51, "events")) {
            guard let kind = BioEvent.Kind(rawValue: Int(try reader.byte())) else { throw SaveError.corrupt("event") }
            let time = try reader.double(), branch = try reader.int(in: Plausible.ids, "branch")
            let position = try reader.vector3(), magnitude = try reader.double()
            func sheet() throws -> BioEvent.MembraneChange? {
                guard let id = try reader.optionalInt(in: Plausible.ids, "sheet") else { return nil }
                guard let change = BioEvent.MembraneChange.Change(rawValue: Int(try reader.byte())) else {
                    throw SaveError.corrupt("event")
                }
                return .init(id: id, change: change)
            }
            let membrane = try sheet(), fan = try sheet()
            events.append((kind, { BioEvent(id: $0, kind: kind, time: time, branch: branch, position: position,
                                            magnitude: magnitude, membrane: membrane, fan: fan) }))
        }
        try reader.require(events.count <= Self.capacity, "number of events")
        // The latest of each kind has the number of its count.
        for (kind, make) in events.reversed() {
            try reader.require(numbers[kind.rawValue] > 0, "count of events")
            ring.append(make(Self.id(of: kind, number: numbers[kind.rawValue])))
            numbers[kind.rawValue] -= 1
        }
        ring.reverse()
    }

    func digest(into digest: inout StateDigest) {
        // Lives that never pass on the lead keep the digest they always had.
        for (kind, count) in counts.enumerated() where kind != BioEvent.Kind.passing.rawValue || count > 0 { digest.add(count) }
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
