import simd

/// A branch's course on a lattice of equal arc-length spacing, stored compactly: the
/// bend of every cell, and a full position and frame only every 16 nodes. The nodes
/// between are rebuilt by following the bends, with the same operations and therefore
/// the same bits every time.
struct Centreline: Equatable {
    /// Where the curve is, and how it is oriented.
    struct Station: Equatable {
        var position: SIMD3<Double>
        var frame: Frame
    }

    /// Nodes per stored station.
    static let stride = 16

    let spacing: Double
    private(set) var count = 1
    private var stations: [Station]
    /// Birth time of every stored station's node.
    private var stationBirths: [Double]
    /// Time by which each node is younger than its station.
    private var delays: [Float] = [0]
    /// `bends[k]` is the constant curvature vector between nodes k and k + 1.
    private var bends: [SIMD2<Float>]
    /// The last node.
    private(set) var last: Station

    init(origin: Station, birth: Double, spacing: Double, bend: SIMD2<Double>) {
        self.spacing = spacing
        stations = [origin]
        stationBirths = [birth]
        bends = [SIMD2<Float>(bend)]
        last = origin
    }

    /// The same course elsewhere. For tests.
    mutating func move(by shift: SIMD3<Double>) {
        for index in stations.indices { stations[index].position += shift }
        last.position += shift
    }

    var origin: Station { stations[0] }
    var lastBend: SIMD2<Double> { SIMD2<Double>(bends[count - 1]) }

    /// Completes the cell beyond the last node and gives the next cell its bend.
    mutating func append(birth: Double, bend: SIMD2<Double>) {
        last = following(last, cell: count - 1, for: spacing)
        if count % Self.stride == 0 {
            stations.append(last)
            stationBirths.append(birth)
            delays.append(0)
        } else {
            delays.append(Float(birth - stationBirths[count / Self.stride]))
        }
        bends.append(SIMD2<Float>(bend))
        count += 1
    }

    func birth(_ node: Int) -> Double {
        stationBirths[node / Self.stride] + Double(delays[node])
    }

    func station(_ node: Int) -> Station {
        node == count - 1 ? last : followed(to: node)
    }

    /// The station at a node, from the last one stored before it.
    private func followed(to node: Int) -> Station {
        var station = stations[node / Self.stride]
        for cell in (node / Self.stride * Self.stride)..<node {
            station = following(station, cell: cell, for: spacing)
        }
        return station
    }

    /// The station at distance `ds` into a cell that starts at `station`.
    func following(_ station: Station, cell: Int, for ds: Double) -> Station {
        let step = station.frame.bent(by: SIMD2<Double>(bends[cell]), ds: ds)
        return Station(position: station.position + step.displacement, frame: step.frame)
    }

    /// The bend of the cell that contains `s`.
    func bend(at s: Double) -> SIMD2<Double> { SIMD2<Double>(bends[node(at: s)]) }

    /// A stored position at or shortly before `s`: cheap, for where exactness is no matter.
    func landmark(near s: Double) -> SIMD3<Double> {
        stations[min(Int(s / spacing) / Self.stride, stations.count - 1)].position
    }

    /// The last node at or before `s`.
    func node(at s: Double) -> Int {
        let node = min(Int(s / spacing), count - 1)
        // The division may round across a node.
        if Double(node) * spacing > s { return node - 1 }
        return node + 1 < count && Double(node + 1) * spacing <= s ? node + 1 : node
    }

    func digest(into digest: inout StateDigest) {
        digest.add(spacing)
        digest.add(count)
        for bend in bends {
            digest.add(Double(bend.x))
            digest.add(Double(bend.y))
        }
        for node in 0..<count { digest.add(birth(node)) }
        for station in stations + [last] {
            digest.add(station.position)
            digest.add(station.frame.tangent)
            digest.add(station.frame.normal)
            digest.add(station.frame.binormal)
        }
    }

    func write(to writer: inout ByteWriter) {
        writer.put(spacing)
        writer.put(count)
        for station in stations {
            writer.put(station.position)
            station.frame.write(to: &writer)
        }
        stationBirths.forEach { writer.put($0) }
        // Each by itself, as like next to like takes less room when compressed.
        delays.forEach { writer.put($0) }
        bends.forEach { writer.put($0.x) }
        bends.forEach { writer.put($0.y) }
    }

    init(reading reader: inout ByteReader) throws {
        spacing = try reader.double(in: 1e-6...1e3, "lattice spacing")
        count = try reader.count(ofSize: 12, "nodes")
        try reader.require(count >= 1, "a branch without nodes")
        try reader.require(count <= Plausible.nodes, "number of nodes \(count)")
        let marks = 0..<(count - 1) / Self.stride + 1
        stations = try marks.map { _ in
            let position = try reader.vector3()
            try reader.require(simd_reduce_max(simd_abs(position)) <= Plausible.distance, "position")
            return Station(position: position, frame: try Frame(reading: &reader))
        }
        stationBirths = try marks.map { _ in try reader.double() }
        delays = try (0..<count).map { _ in try reader.float() }
        bends = try (0..<count).map { _ in SIMD2(try reader.float(), 0) }
        for cell in bends.indices { bends[cell].y = try reader.float() }
        // What one cell turns stays far below a radian in life.
        let sharpest = Float(100 / spacing)
        try reader.require(bends.allSatisfy { simd_reduce_max(simd_abs($0)) <= sharpest }, "bend")
        // By the same operations as when it grew.
        last = stations[0]
        last = followed(to: count - 1)
    }
}

/// The nodes of a branch, rebuilt as they are read. Iterating is cheapest: a single
/// subscript may have to follow up to 15 cells.
public struct NodeList: RandomAccessCollection, Equatable {
    let line: Centreline
    let surface: Surface

    public var startIndex: Int { 0 }
    public var endIndex: Int { line.count }

    public subscript(index: Int) -> Node {
        node(index, line.station(index))
    }

    private func node(_ index: Int, _ station: Centreline.Station) -> Node {
        let s = Double(index) * line.spacing
        return Node(position: station.position, frame: station.frame, s: s,
                    radius: surface.radius(at: s), birth: line.birth(index))
    }

    public func makeIterator() -> Iterator {
        Iterator(list: self)
    }

    public struct Iterator: IteratorProtocol {
        private let list: NodeList
        private var index = 0
        private var station: Centreline.Station

        init(list: NodeList) {
            self.list = list
            station = list.line.origin
        }

        public mutating func next() -> Node? {
            guard index < list.line.count else { return nil }
            defer { index += 1 }
            if index > 0 { station = list.line.following(station, cell: index - 1, for: list.line.spacing) }
            return list.node(index, station)
        }
    }
}
