import MorphoCore
import simd

/// What `SceneBuilder` remembers of a limb: its form as last sent, and what it needs in order to
/// see where limbs touch.
final class LimbForm {
    let id: BranchID
    let mother: BranchID?
    /// In ascending order.
    var children: [BranchID] = []
    let spacing: Double
    /// Node of the mother at or before the attachment.
    let attachNode: Int

    /// A node before the first, all nodes, the one ahead of the tip, and one more after it.
    private(set) var positions: [SIMD3<Double>] = []
    private(set) var shapes: [NodeShape] = []
    private(set) var origins: [SIMD4<Float>] = []
    private(set) var girths: [NodeGirth] = []
    private(set) var bounds: LimbBounds
    /// For every leaf of `bounds` its girth, rounded up to a step of about 4%. What limbs share
    /// with each other is worked out from these, so that it need not be done anew at every
    /// slight change, and yet depends on nothing but the present state.
    private(set) var coarseGirths: [Float] = []
    var largestGirth: Float { coarseGirths.max() ?? 0 }
    /// Nodes laid down.
    private(set) var count = 0
    private(set) var length = 0.0
    private var lengthBefore = 0.0, lengthTicks = 0
    private var girthTick = 0, girthTicks = 0
    /// Children that are stouter than this limb is where they sit.
    private(set) var stoutChildren: [BranchID] = []

    private(set) var rooting = Rooting()
    private var rootBefore = LimbRoot()
    private var rootTick = 0, rootTicks = 0

    // What the latest update has changed.
    private(set) var firstNewShape = 0
    private(set) var hasNewGirths = false
    private(set) var changedLeaves: [Int] = []

    /// Steps of `coarseGirths` per doubling.
    private static let coarseSteps: Float = 16
    static let coarseExcess: Float = 1.0443
    /// Over this many ticks at least a limb takes on new radii, and a new collar, which change in steps.
    private static let ease = 16

    init(_ branch: Branch) {
        id = branch.id
        mother = branch.parent
        spacing = branch.nodeSpacing
        attachNode = branch.attachNode
        bounds = LimbBounds(positions: Array(repeating: .zero, count: 4), girths: [0, 0, 0, 0], spacing: 1)
    }

    /// Takes over the present form. `previousTick` is that of the update before; nil if the limb
    /// is to appear as it is, without a transition.
    func update(from branch: Branch, tick: Int, previousTick: Int?, child: (BranchID) -> Branch) {
        let formerLength = length
        length = branch.length
        lengthBefore = previousTick == nil ? length : formerLength
        lengthTicks = previousTick.map { tick - $0 } ?? 0

        let known = count
        updateShapes(from: branch)
        updateGirths(from: branch, tick: tick, previousTick: previousTick, child: child)
        changedLeaves = []
        guard hasNewGirths || count != known else { return }
        bounds = LimbBounds(positions: positions, girths: girths.map { max($0.before, $0.now) }, spacing: spacing)

        // By the radii that hold in the end, or this would depend on when updates were made.
        let leaves = (count + LimbBounds.leafCells - 1) / LimbBounds.leafCells
        for leaf in 0..<leaves {
            let first = leaf * LimbBounds.leafCells + 1
            let girth = girths[first...min(first + LimbBounds.leafCells, count + 1)].reduce(0) { max($0, $1.now) }
            let coarse = girth > 1e-7 ? exp2((log2(girth) * Self.coarseSteps).rounded(.up) / Self.coarseSteps) : 0
            let isNew = leaf >= coarseGirths.count
            if isNew { coarseGirths.append(coarse) }
            if isNew || coarse != coarseGirths[leaf] || count != known && first + LimbBounds.leafCells > known {
                coarseGirths[leaf] = coarse
                changedLeaves.append(leaf)
            }
        }
    }

    private func updateShapes(from branch: Branch) {
        let nodes = branch.nodes
        firstNewShape = shapes.count
        guard nodes.count != count else { return }
        // The former node ahead is the first of the new ones.
        firstNewShape = count == 0 ? 0 : count + 1
        let fresh: [Node] = nodes.count - count < 4 ? (count..<nodes.count).map { nodes[$0] } : Array(nodes.dropFirst(count))
        let last = fresh[fresh.count - 1], ahead = branch.nodeAhead
        positions.removeLast(min(2, positions.count))
        shapes.removeSubrange(firstNewShape...)
        let start = shapes.count
        var frames: [Frame] = [], births: [Double] = []
        func add(_ position: SIMD3<Double>, _ node: Node, birth: Double) {
            positions.append(position)
            frames.append(node.frame)
            births.append(birth)
        }
        // The mirror image of the next node continues an arc exactly.
        if count == 0 {
            let next = fresh.count > 1 ? fresh[1] : ahead
            add(Self.mirrored(next.position, at: fresh[0]), fresh[0], birth: fresh[0].birth)
        }
        for node in fresh { add(node.position, node, birth: node.birth) }
        add(ahead.position, ahead, birth: last.birth)
        add(Self.mirrored(last.position, at: ahead), ahead, birth: last.birth)
        count = nodes.count

        let page = NodeStore.nodesPerPage
        origins.removeSubrange(min((start + page - 1) / page, origins.count)...)
        for (index, frame) in zip(start..., frames) {
            if index % page == 0 { origins.append(NodeStore.origin(near: positions[index])) }
            let origin = SIMD3<Double>(origins[index / page].x.asDouble, origins[index / page].y.asDouble,
                                       origins[index / page].z.asDouble)
            let local = SIMD3<Float>(positions[index] - origin)
            shapes.append(NodeShape(x: local.x, y: local.y, z: local.z, normal: Octahedral.pack(frame.normal),
                                    birth: Float(births[index - start])))
        }
    }

    private static func mirrored(_ point: SIMD3<Double>, at node: Node) -> SIMD3<Double> {
        point - 2 * simd_dot(point - node.position, node.frame.tangent) * node.frame.tangent
    }

    private func updateGirths(from branch: Branch, tick: Int, previousTick: Int?, child: (BranchID) -> Branch) {
        var radii = branch.nodeRadii.map { Float($0) }
        radii.append(Float(branch.nodeAhead.radius))
        carryStoutChildren(&radii, branch: branch, child: child)
        radii.append(max(0, 2 * radii[count] - radii[count - 1]))
        radii.insert(max(0, 2 * radii[0] - radii[1]), at: 0)

        hasNewGirths = girths.count != radii.count || zip(girths, radii).contains { $0.now != $1 }
        guard hasNewGirths else { return }
        if let previousTick, !girths.isEmpty {
            // From what was to be seen at the time of the previous update.
            let passed = girthTicks > 0 ? min(max(Float(previousTick - girthTick) / Float(girthTicks), 0), 1) : 1
            girths = radii.indices.map { index in
                guard index < girths.count else { return NodeGirth(before: radii[index], now: radii[index]) }
                let old = girths[index]
                return NodeGirth(before: old.before + (old.now - old.before) * passed, now: radii[index])
            }
            girthTick = previousTick
            girthTicks = max(tick - previousTick, Self.ease)
        } else {
            girths = radii.map { NodeGirth(before: $0, now: $0) }
            girthTicks = 0
        }
    }

    /// A limb that stopped where it bore a child ends in a fine tip, while the child may have
    /// become as stout as the limb is further back. The child is then the limb's continuation:
    /// the limb keeps the child's girth up to there and ends inside it.
    private func carryStoutChildren(_ radii: inout [Float], branch: Branch, child: (BranchID) -> Branch) {
        stoutChildren = []
        for id in branch.children {
            let child = child(id)
            let girth = child.tissueRadius(at: 0)
            guard girth > branch.tissueRadius(at: child.attachS) else { continue }
            stoutChildren.append(id)
            for index in radii.indices {
                let behind = child.attachS - Double(index) * spacing
                let x = min(behind > 0 ? behind / (4 * girth) : -behind / (1.5 * girth), 1)
                let lack = girth * (1 - x * x * (3 - 2 * x)) - Double(radii[index])
                // Sets in gently as the child outgrows its limb.
                if lack > 0 { radii[index] += Float(lack * lack / (lack + 0.05 * girth)) }
            }
        }
    }

    /// Returns whether there is anything new.
    func take(_ new: Rooting, tick: Int, previousTick: Int?) -> Bool {
        guard new != rooting else { return false }
        if let previousTick {
            if rooting.host == new.host {
                let passed = rootTicks > 0 ? min(max(Float(previousTick - rootTick) / Float(rootTicks), 0), 1) : 1
                rootBefore = LimbRoot(rootBefore, rooting.shape, passed)
            } else {
                // Rises from nothing.
                rootBefore = new.shape
                rootBefore.width = 0
            }
            rootTick = previousTick
            rootTicks = max(tick - previousTick, Self.ease)
        } else {
            rootBefore = new.shape
        }
        rooting = new
        return true
    }

    /// By the coarse girths, which are what others see of the limb.
    func coarseGirth(at node: Int) -> Double {
        Double(coarseGirths[min(max(node, 0) / LimbBounds.leafCells, coarseGirths.count - 1)])
    }

    /// The nearest place of the limb to `point`, by its coarse girths, and the distance from its
    /// surface there; nil if that is more than `limit`. `u` is a node.
    func nearest(to point: SIMD3<Double>, within limit: Double) -> (u: Int, distance: Double)? {
        let target = SIMD3<Float>(point)
        var best: (u: Int, distance: Double)?
        func least(_ stretch: Stretch) -> Double {
            Double(simd_distance(stretch.center, target) - stretch.reach - stretch.girth * Self.coarseExcess) - 1e-4
        }
        func visit(_ level: Int, _ index: Int) {
            guard least(bounds[level, index]) <= best?.distance ?? limit else { return }
            if level == 0 {
                let first = index * LimbBounds.leafCells, girth = Double(coarseGirths[index])
                for node in first...min(first + LimbBounds.leafCells, count) {
                    let distance = simd_distance(positions[node + 1], point) - girth
                    if distance <= limit, distance < best?.distance ?? .infinity { best = (node, distance) }
                }
                return
            }
            let first = 2 * index, second = first + 1
            guard second < bounds.count(at: level - 1) else { return visit(level - 1, first) }
            if least(bounds[level - 1, first]) <= least(bounds[level - 1, second]) {
                visit(level - 1, first)
                visit(level - 1, second)
            } else {
                visit(level - 1, second)
                visit(level - 1, first)
            }
        }
        visit(bounds.top, 0)
        return best
    }

    func record(of branch: Branch, tick: Int) -> LimbRecord {
        var record = LimbRecord()
        record.nodeCount = UInt32(count)
        record.spacing = Float(spacing)
        record.lengthBefore = Float(lengthBefore)
        record.length = Float(length)
        record.lengthTick = Int32(tick - lengthTicks)
        record.lengthTicks = Float(lengthTicks)
        record.girthTick = Int32(girthTick)
        record.girthTicks = Float(girthTicks)
        record.rootTick = Int32(rootTick)
        record.rootTicks = Float(rootTicks)
        record.rootBefore = rootBefore
        record.root = rooting.shape
        record.bornAt = Float(branch.bornAt)
        record.pathDistance = Float(branch.pathDistanceAtBase)
        record.scale = Float(branch.scale)
        record.state = UInt32(branch.state.rawValue)
        record.generation = UInt32(branch.generation)
        record.glow = Float(branch.glow)
        record.vigor = Float(branch.vigor)
        record.damage = Float(branch.damage)
        record.porosity = Float(branch.porosity)
        record.decay = Float(branch.decay)
        record.pulsePhase = Float(branch.pulsePhase)
        record.pulseVelocity = Float(branch.pulseVelocity)
        return record
    }
}

private extension Float {
    var asDouble: Double { Double(self) }
}

/// Unit vectors in 32 bits.
enum Octahedral {
    static func pack(_ vector: SIMD3<Double>) -> UInt32 {
        let n = vector / (abs(vector.x) + abs(vector.y) + abs(vector.z))
        var e = SIMD2(n.x, n.y)
        if n.z < 0 { e = SIMD2((1 - abs(n.y)) * (n.x >= 0 ? 1 : -1), (1 - abs(n.x)) * (n.y >= 0 ? 1 : -1)) }
        func snorm(_ value: Double) -> UInt32 { UInt32(UInt16(bitPattern: Int16((value * 32767).rounded()))) }
        return snorm(e.x) | snorm(e.y) << 16
    }
}
