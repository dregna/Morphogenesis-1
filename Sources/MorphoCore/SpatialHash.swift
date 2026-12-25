import simd

/// Finds the tissue near a point. Tissue is a set of balls on the branches' centrelines,
/// kept in grids of doubling cell size, each ball in the finest grid whose cells are at
/// least as wide as it is. A search therefore meets a massive trunk by its surface
/// without having to look at every twig within the trunk's radius.
///
/// `query` returns entries in order of branch and node, so what they report depends only
/// on which balls are present, not on the history of insertions.
///
/// Places are kept in single precision, as seen from the middle of the block of space in which they lie, so that they are as
/// exact however far away a life has gone. All that stays within 2048 units of the origin lies in the block about it.
struct SpatialHash {
    struct Entry: Equatable {
        /// From the middle of its block.
        fileprivate var x, y, z: Float
        fileprivate(set) var radius: Float
        /// The branch, and in the lowest bits the node, so that these order entries by the one and then by the other.
        fileprivate var name: Int64
        fileprivate var block: Block
        var position: SIMD3<Double> { SIMD3(Double(x), Double(y), Double(z)) + block.middle }
        var branch: BranchID { Int(name >> Self.nodeBits) }
        var node: Int { Int(name) & (Self.nodeLimit - 1) }

        /// They leave room for a trillion branches: at ten times the usual rate of births, enough for nearly four hundred years.
        private static let nodeBits = 23
        /// No limb comes near so many nodes.
        static let nodeLimit = 1 << nodeBits
        /// Fans go by names below zero.
        private static let branchLimit = 1 << (63 - nodeBits)

        fileprivate static func name(branch: BranchID, node: Int) -> Int64 {
            precondition((0..<nodeLimit).contains(node), "node out of range")
            precondition((-branchLimit..<branchLimit).contains(branch), "branch out of range")
            return Int64(branch) << nodeBits | Int64(node)
        }
    }

    /// A cube of space 4096 units wide, by its number in each direction, 21 bits each. They suffice for four billion units.
    fileprivate struct Block: Equatable {
        private static let width = 4096.0
        private var packed: UInt64

        init(around point: SIMD3<Double>) {
            let place = (point / Self.width).rounded(.toNearestOrAwayFromZero)
            func bits(_ value: Double) -> UInt64 { UInt64(bitPattern: Int64(value)) & 0x1F_FFFF }
            packed = bits(place.x) << 42 | bits(place.y) << 21 | bits(place.z)
        }

        var middle: SIMD3<Double> {
            if packed == 0 { return .zero }
            func number(_ shift: UInt64) -> Double { Double(Int64(bitPattern: packed << shift) >> 43) }
            return SIMD3(number(1), number(22), number(43)) * Self.width
        }
    }

    /// Stable until the entry is removed.
    typealias Handle = Int32

    private struct Slot {
        var entry: Entry
        /// Grid level and cell, packed.
        var key: UInt64
        /// Next slot in the same bucket, or in the free list.
        var next: Handle
    }

    /// Cell size of the finest grid.
    private let cellSize: Double
    private var slots: [Slot] = []
    private var firstFree: Handle = -1
    /// First slot of each bucket; the count is a power of two.
    private var buckets = [Handle](repeating: -1, count: 64)
    /// Number of entries at each level.
    private var population: [Int] = []
    private(set) var count = 0

    init(cellSize: Double = 0.25) {
        self.cellSize = cellSize
    }

    mutating func insert(position: SIMD3<Double>, radius: Double, branch: BranchID, node: Int) -> Handle {
        // Sparse, so that the cells a search visits, most of them empty, seldom share a bucket
        // with others.
        if count == buckets.count / 4 { rehash() }
        let block = Block(around: position), place = SIMD3<Float>(position - block.middle)
        let entry = Entry(x: place.x, y: place.y, z: place.z, radius: Float(radius),
                          name: Entry.name(branch: branch, node: node), block: block)
        let slot = Slot(entry: entry, key: 0, next: -1)
        let handle: Handle
        if firstFree >= 0 {
            handle = firstFree
            firstFree = slots[Int(handle)].next
            slots[Int(handle)] = slot
        } else {
            handle = Handle(slots.count)
            slots.append(slot)
        }
        link(handle, level: level(radius: entry.radius))
        return handle
    }

    mutating func remove(_ handle: Handle) {
        unlink(handle)
        slots[Int(handle)].next = firstFree
        firstFree = handle
    }

    mutating func setRadius(_ radius: Double, of handle: Handle) {
        let radius = Float(radius)
        let old = slots[Int(handle)].entry.radius
        guard radius != old else { return }
        let (from, to) = (level(radius: old), level(radius: radius))
        if from != to { unlink(handle) }
        slots[Int(handle)].entry.radius = radius
        if from != to { link(handle, level: to) }
    }

    func radius(of handle: Handle) -> Double { Double(slots[Int(handle)].entry.radius) }

    func position(of handle: Handle) -> SIMD3<Double> { slots[Int(handle)].entry.position }

    /// The entries whose surface is at most `reach` from `point` (or that contain it),
    /// ascending by branch and node.
    func query(_ point: SIMD3<Double>, reach: Double) -> [Entry] {
        var result: [Entry] = []
        collect(around: point, reach: reach, into: &result)
        return result.sorted { $0.name < $1.name }
    }

    /// The same without sorting, replacing the contents of `result`. The order depends on
    /// the history of the hash, so nothing biological may follow from it.
    ///
    /// With `opaque`, the search goes from the thickest tissue to the finest and ends at
    /// the first level at which one ball contains everything within reach. Levels that hold
    /// nothing thicker than `finest` are passed over; the result may still contain finer balls.
    func collect(around point: SIMD3<Double>, reach: Double, opaque: Bool = false, finest: Double = 0,
                 into result: inout [Entry]) {
        result.removeAll(keepingCapacity: true)
        let block = Block(around: point), centre = SIMD3<Float>(point - block.middle)
        let extent = Float(reach)
        var engulfed = false
        func consider(_ entry: Entry) {
            let limit = extent + entry.radius
            let way = entry.block == block ? SIMD3(entry.x, entry.y, entry.z) - centre : SIMD3<Float>(entry.position - point)
            let square = simd_length_squared(way)
            guard limit >= 0, square <= limit * limit else { return }
            result.append(entry)
            let depth = entry.radius - extent
            if depth >= 0, square <= depth * depth { engulfed = true }
        }
        slots.withUnsafeBufferPointer { slots in
            buckets.withUnsafeBufferPointer { buckets in
                for level in population.indices.reversed() where population[level] > 0 {
                    if opaque && engulfed { return }
                    let size = cellSize * Double(1 << level)
                    if size / 2 <= finest { return }
                    // No ball at this level is wider than its cells.
                    let margin = max(0, reach + size / 2) + 1e-3
                    let low = ((point - margin) / size).rounded(.down)
                    let high = ((point + margin) / size).rounded(.down)
                    let span = high - low + 1
                    if span.x * span.y * span.z > Double(slots.count) {
                        // More cells than entries: look at the entries instead.
                        for slot in slots where slot.key >> 60 == UInt64(level + 1) { consider(slot.entry) }
                        continue
                    }
                    /// Square of the distance to cell `index` along one axis.
                    func gap(_ index: Int, _ coordinate: Double) -> Double {
                        let start = Double(index) * size
                        let gap = max(start - coordinate, coordinate - start - size, 0)
                        return gap * gap
                    }
                    for x in Int(low.x)...Int(high.x) {
                        let gapX = gap(x, point.x)
                        for y in Int(low.y)...Int(high.y) {
                            let gapXY = gapX + gap(y, point.y)
                            for z in Int(low.z)...Int(high.z)
                            where gapXY + gap(z, point.z) <= margin * margin {
                                let key = Self.key(level: level, x, y, z)
                                var handle = buckets[Self.bucket(key, of: buckets.count)]
                                while handle >= 0 {
                                    if slots[Int(handle)].key == key { consider(slots[Int(handle)].entry) }
                                    handle = slots[Int(handle)].next
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Buckets

    private func level(radius: Float) -> Int {
        var level = 0
        while Double(radius) > cellSize * Double(1 << level) / 2 { level += 1 }
        return level
    }

    /// The level plus one in the top four bits, so that zero marks a free slot, and 20
    /// bits for each coordinate.
    private static func key(level: Int, _ x: Int, _ y: Int, _ z: Int) -> UInt64 {
        func bits(_ value: Int) -> UInt64 { UInt64(bitPattern: Int64(value)) & 0xF_FFFF }
        return UInt64(level + 1) << 60 | bits(x) << 40 | bits(y) << 20 | bits(z)
    }

    private static func bucket(_ key: UInt64, of count: Int) -> Int {
        let mixed = (key ^ (key >> 29)) &* 0x9E37_79B9_7F4A_7C15
        return Int(truncatingIfNeeded: mixed >> 32) & (count - 1)
    }

    private mutating func link(_ handle: Handle, level: Int) {
        while population.count <= level { population.append(0) }
        population[level] += 1
        count += 1
        let cell = (slots[Int(handle)].entry.position / (cellSize * Double(1 << level))).rounded(.down)
        let key = Self.key(level: level, Int(cell.x), Int(cell.y), Int(cell.z))
        let bucket = Self.bucket(key, of: buckets.count)
        slots[Int(handle)].key = key
        slots[Int(handle)].next = buckets[bucket]
        buckets[bucket] = handle
    }

    private mutating func unlink(_ handle: Handle) {
        let slot = slots[Int(handle)]
        precondition(slot.key != 0, "no such entry")
        population[Int(slot.key >> 60) - 1] -= 1
        count -= 1
        let bucket = Self.bucket(slot.key, of: buckets.count)
        if buckets[bucket] == handle {
            buckets[bucket] = slot.next
        } else {
            var previous = Int(buckets[bucket])
            while slots[previous].next != handle { previous = Int(slots[previous].next) }
            slots[previous].next = slot.next
        }
        slots[Int(handle)].key = 0
    }

    private mutating func rehash() {
        buckets = [Handle](repeating: -1, count: buckets.count * 2)
        for index in slots.indices where slots[index].key != 0 {
            let bucket = Self.bucket(slots[index].key, of: buckets.count)
            slots[index].next = buckets[bucket]
            buckets[bucket] = Handle(index)
        }
    }
}
