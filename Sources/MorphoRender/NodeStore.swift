import Metal
import MorphoCore
import simd

/// Everything about the limbs that is on the GPU, and what the processor has to know in order to
/// choose what to draw.
///
/// Every limb has one run of node slots, whose size is a power of two. A limb that outgrows its
/// run moves to a larger one, which happens only a few times in its life, and a limb that is gone
/// leaves its run to others. Places, which never change, are apart from radii, which often do.
final class NodeStore {
    /// Nodes are stored relative to the origin of their page of slots, so that they are exact
    /// wherever they are.
    static let nodesPerPage = 32
    /// Origins are multiples of this. Up to 8,192 units from the origin of the scene, which stays near the body, 32-bit floats represent
    /// all of these exactly, and also their differences.
    static let originGrid = 1.0 / 1024

    static func origin(near point: SIMD3<Double>) -> SIMD4<Float> {
        SIMD4(SIMD3<Float>((point / originGrid).rounded(.toNearestOrAwayFromZero) * originGrid), 0)
    }

    struct Limb {
        let id: BranchID
        /// Its index in the buffer of records.
        let index: Int
        var record: LimbRecord
        var bounds: LimbBounds
        var collar: Collar
        /// The limb whose energy it takes over, see `EnergyFlow.swift`, and how that was before it changed.
        fileprivate var hostID: BranchID?
        fileprivate(set) var former: FormerFlow?
        /// How many slots it asked for.
        fileprivate var nodeSlots = 0

        /// Where it ends at the time of a frame, in units of its node spacing.
        func tip(at frame: FrameUniforms) -> Float {
            let progress = frame.progress(since: record.lengthTick, over: record.lengthTicks)
            return (record.lengthBefore + (record.length - record.lengthBefore) * progress) / record.spacing
        }

        func life(at frame: FrameUniforms) -> LimbLife { record.lifeBefore.mixed(with: record.life, frame.progress(since: record.lifeTick, over: record.lifeTicks)) }

        func root(at frame: FrameUniforms) -> LimbRoot {
            LimbRoot(record.rootBefore, record.root, frame.progress(since: record.rootTick, over: record.rootTicks))
        }
    }

    /// In ascending order of ID, so that the order of drawing does not depend on the past.
    private(set) var limbs: ContiguousArray<Limb> = []
    private var indices: [BranchID: Int] = [:]
    private var vacantIndices: [Int] = []
    private var usedIndices = 0
    /// Places in `limbs`, every host before what rises from it.
    private(set) var fromTheRoot: [Int] = []
    /// Node spacings of all limbs, by their indices.
    private(set) var spacings: [Float] = []
    private(set) var origin = SceneOrigin()
    /// Of the latest delta.
    private var tick: Int32 = 0
    /// All indices of limbs are below this.
    var indexCount: Int { usedIndices }
    private(set) var nodeSlots = SlotPool(smallest: NodeStore.nodesPerPage, capacity: 1 << 15)

    let shapes: GPUBuffer<NodeShape>
    let girths: GPUBuffer<NodeGirth>
    let origins: GPUBuffer<SIMD4<Float>>
    let records: GPUBuffer<LimbRecord>
    let staging: StagingArea

    init(device: MTLDevice) throws {
        staging = StagingArea(device: device)
        shapes = try GPUBuffer(device: device, capacity: nodeSlots.capacity, label: "node shapes")
        girths = try GPUBuffer(device: device, capacity: nodeSlots.capacity, label: "node girths")
        origins = try GPUBuffer(device: device, capacity: nodeSlots.capacity / Self.nodesPerPage, label: "page origins")
        records = try GPUBuffer(device: device, capacity: 1 << 10, label: "limbs")
    }

    /// Bytes in all buffers of nodes and limbs.
    var bufferBytes: Int {
        [shapes.buffer, girths.buffer, origins.buffer, records.buffer].reduce(0) { $0 + $1.length }
    }

    func limb(_ id: BranchID) -> Limb? {
        let place = limbs.partitioningPoint { $0.id >= id }
        return place < limbs.count && limbs[place].id == id ? limbs[place] : nil
    }

    func apply(_ delta: SceneDelta) throws {
        if delta.base == nil { removeAll() }
        origin = delta.origin
        // Also after a failure half way, for the limbs that are there then may still be drawn.
        defer {
            tick = SceneClock.tick(delta.tick)
            // A host is always an ancestor.
            fromTheRoot = limbs.indices.sorted { (limbs[$0].record.generation, $0) < (limbs[$1].record.generation, $1) }
            spacings = [Float](repeating: 1, count: usedIndices)
            for limb in limbs { spacings[limb.index] = limb.record.spacing }
        }
        // How those are shown that change to another host. Afterwards this one may be gone.
        let leaving = delta.limbs.filter { update in limb(update.id).map { $0.hostID != update.host } ?? false }
        var formerFlows: [BranchID: FormerFlow] = [:]
        if !leaving.isEmpty {
            var frame = FrameUniforms()
            frame.tick = tick
            let flows = flows(at: frame)
            for update in leaving { formerFlows[update.id] = FormerFlow(flow: flows[indices[update.id]!], tick: tick) }
        }
        if !delta.removed.isEmpty {
            let removed = Set(delta.removed)
            for limb in limbs where removed.contains(limb.id) { vacate(limb) }
            limbs.removeAll { removed.contains($0.id) }
        }

        // First all indices, by which limbs refer to each other.
        for update in delta.limbs where indices[update.id] == nil {
            let index = vacantIndices.popLast() ?? usedIndices
            if index == usedIndices { usedIndices += 1 }
            indices[update.id] = index
            // New limbs have the highest IDs.
            limbs.append(Limb(id: update.id, index: index, record: LimbRecord(), bounds: update.bounds!,
                              collar: update.collar))
        }
        try records.reserve(usedIndices, staging: staging)

        var place = 0
        for update in delta.limbs {
            while limbs[place].id != update.id { place += 1 }
            try take(update, into: &limbs[place])
            if let former = formerFlows[update.id] { limbs[place].former = former }
        }
        assert(zip(limbs, limbs.dropFirst()).allSatisfy { $0.id < $1.id })
    }

    private func take(_ update: LimbUpdate, into limb: inout Limb) throws {
        let old = limb.record
        limb.record = update.record
        limb.record.host = update.host.map { UInt32(indices[$0]!) } ?? LimbRecord.noLimb
        limb.hostID = update.host
        limb.collar = update.collar
        if let bounds = update.bounds { limb.bounds = bounds }

        limb.record.firstNode = old.firstNode
        let nodes = update.firstShape + update.shapes.count
        if nodes > limb.nodeSlots, limb.nodeSlots == 0 || nodeSlots.size(for: nodes) > nodeSlots.size(for: limb.nodeSlots) {
            try move(&limb, toRunFor: nodes)
        }
        limb.nodeSlots = max(limb.nodeSlots, nodes)
        let first = Int(limb.record.firstNode)
        try shapes.write(update.shapes, at: first + update.firstShape, staging: staging)
        try origins.write(update.origins, at: first / Self.nodesPerPage + update.firstShape / Self.nodesPerPage, staging: staging)
        try girths.write(update.girths, at: first, staging: staging)

        try records.write([limb.record], at: limb.index, staging: staging)
    }

    /// Gives a limb a larger run of slots, and takes along what it has.
    private func move(_ limb: inout Limb, toRunFor count: Int) throws {
        let start = nodeSlots.allocate(count)
        try shapes.reserve(nodeSlots.capacity, staging: staging)
        try girths.reserve(nodeSlots.capacity, staging: staging)
        try origins.reserve(nodeSlots.capacity / Self.nodesPerPage, staging: staging)
        if limb.nodeSlots > 0 {
            let old = Int(limb.record.firstNode), oldCount = nodeSlots.size(for: limb.nodeSlots)
            staging.move(shapes, from: old, to: start, count: oldCount)
            staging.move(girths, from: old, to: start, count: oldCount)
            staging.move(origins, from: old / Self.nodesPerPage, to: start / Self.nodesPerPage,
                         count: oldCount / Self.nodesPerPage)
            // The copies are made in order, so whatever comes to lie there later does no harm.
            nodeSlots.release(old, count: limb.nodeSlots)
        }
        limb.record.firstNode = UInt32(start)
        limb.nodeSlots = count
    }

    private func vacate(_ limb: Limb) {
        nodeSlots.release(Int(limb.record.firstNode), count: limb.nodeSlots)
        vacantIndices.append(limb.index)
        indices[limb.id] = nil
    }

    /// Also what an update that failed half way has left.
    private func removeAll() {
        nodeSlots = SlotPool(smallest: Self.nodesPerPage, capacity: nodeSlots.capacity)
        indices = [:]
        limbs = []
        (fromTheRoot, spacings) = ([], [])
        vacantIndices = []
        usedIndices = 0
    }
}

extension StagingArea {
    /// Copies elements to another place in the same buffer.
    func move<Element>(_ target: GPUBuffer<Element>, from old: Int, to new: Int, count: Int) {
        let stride = MemoryLayout<Element>.stride
        copy(from: target.buffer, at: old * stride, to: target.buffer, at: new * stride, length: count * stride)
    }
}

extension ContiguousArray {
    /// As `Array.partitioningIndex`.
    func partitioningPoint(where predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if predicate(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

extension FrameUniforms {
    /// The shaders do the same.
    func ticks(since tick: Int32) -> Float { Float(self.tick &- tick) + tickFraction }

    /// How much of a change is over that began at `tick`. The shaders do the same.
    func progress(since tick: Int32, over ticks: Float) -> Float {
        ticks > 0 ? min(max(self.ticks(since: tick) / ticks, 0), 1) : 1
    }
}

extension LimbRoot {
    /// On the way from one to the other.
    init(_ from: LimbRoot, _ to: LimbRoot, _ t: Float) {
        self.init(exit: from.exit + (to.exit - from.exit) * t, end: from.end + (to.end - from.end) * t,
                  seat: from.seat + (to.seat - from.seat) * t, width: from.width + (to.width - from.width) * t)
    }
}
