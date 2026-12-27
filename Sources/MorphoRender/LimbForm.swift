import MorphoCore
import simd

/// What `SceneBuilder` remembers of a limb: its form as last sent, and what it needs in order to
/// see where limbs touch.
final class LimbForm {
    let id: BranchID
    /// The limb on which it stands. Nil for the first of all, and from when that limb has withered away beneath it.
    var mother: BranchID?
    /// In ascending order.
    var children: [LimbForm] = []
    /// The update in which its rooting was last to be looked at, see `SceneBuilder.addTouched`.
    var touchedIn = -1
    let spacing: Double
    private let timeStep: Double
    /// From where `bounds`, `origins` and the collar are seen, and the way through the body is measured. `positions` are in the world.
    let origin: SceneOrigin
    /// Node of the mother at or before the attachment.
    let attachNode: Int

    /// A node before the first, all nodes, the one ahead of the tip, and one more after it.
    private(set) var positions: [SIMD3<Double>] = []
    private(set) var shapes: [NodeShape] = []
    private(set) var origins: [SIMD4<Float>] = []
    private(set) var girths: [NodeGirth] = []
    private(set) var bounds: LimbBounds
    /// The radius at every node, rounded to a step of about 2%. How limbs rise from each other is
    /// worked out from these, so that it need not be done anew at every slight change, and yet
    /// depends on nothing but the present state.
    private(set) var roundedGirths: [Float] = []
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

    // How it lives, from `lifeTick` on.
    private var lifeBefore = LimbLife(), life = LimbLife()
    private var lifeTick: Int?
    private static let lifeEase = 30
    private var endLength: Float = 0
    /// Where the front of withering stands on it, see `Organism.witheringFront`.
    var front = -Float(Branch.witheringReach)
    var room = EndRoom()
    /// See `Organism.nightfall`.
    var night = LimbLife().night
    /// As last sent.
    var ending: Float { life.ending }

    // What the latest update has changed.
    private(set) var firstNewShape = 0
    private(set) var hasNewGirths = false
    private(set) var changedLeaves: [Int] = []

    /// Steps of `roundedGirths` per doubling, and by how much at most they exceed the radii.
    private static let steps: Float = 32
    static let excess: Float = 1.011
    /// Over this many ticks at least a limb takes on new radii, and a new collar, which change in steps.
    private static let ease = 16

    init(_ branch: Branch, timeStep: Double, origin: SceneOrigin = SceneOrigin()) {
        self.origin = origin
        id = branch.id
        self.timeStep = timeStep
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
        updateShapes(from: branch, tick: tick)
        updateGirths(from: branch, tick: tick, previousTick: previousTick, child: child)
        changedLeaves = []
        guard hasNewGirths || count != known else { return }
        bounds = LimbBounds(positions: positions, girths: girths.map { max($0.before, $0.now) }, spacing: spacing, origin: origin.place)

        // By the radii that hold in the end, or this would depend on when updates were made.
        for node in 0...count {
            let girth = girths[node + 1].now
            let rounded = girth > 1e-7 ? exp2((log2(girth) * Self.steps).rounded() / Self.steps) : 0
            let leaf = min(node, count - 1) / LimbBounds.leafCells
            if node >= roundedGirths.count {
                roundedGirths.append(rounded)
            } else if roundedGirths[node] == rounded, node < known {
                continue
            }
            roundedGirths[node] = rounded
            if changedLeaves.last != leaf { changedLeaves.append(leaf) }
        }
    }

    private func updateShapes(from branch: Branch, tick: Int) {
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
            if index % page == 0 { origins.append(NodeStore.origin(near: positions[index] - self.origin.place)) }
            let origin = SIMD3<Double>(origins[index / page].x.asDouble, origins[index / page].y.asDouble,
                                       origins[index / page].z.asDouble)
            let local = SIMD3<Float>(positions[index] - self.origin.place - origin)
            shapes.append(NodeShape(x: local.x, y: local.y, z: local.z, normal: Octahedral.pack(frame.normal),
                                    birthTick: SceneClock.tick(ofBirth: births[index - start], timeStep: timeStep, now: tick)))
        }
    }

    private static func mirrored(_ point: SIMD3<Double>, at node: Node) -> SIMD3<Double> {
        point - 2 * simd_dot(point - node.position, node.frame.tangent) * node.frame.tangent
    }

    private func updateGirths(from branch: Branch, tick: Int, previousTick: Int?, child: (BranchID) -> Branch) {
        var radii = branch.nodeRadii.map { Float($0) }
        radii.append(Float(branch.nodeAhead.radius))
        if front > -Float(Branch.witheringReach) {
            // An end that withers stands as a hollow wall, see `Branch.standingRadius`.
            let far = Double(front) + Branch.wallReach
            for index in radii.indices {
                let s = Double(index) * spacing
                guard s < far else { break }
                // The wall goes over into the tissue, or the skin would have a step where it ends.
                let x = min((far - s) / Self.wallEnd, 1)
                radii[index] += (Float(branch.standingRadius(at: s)) - radii[index]) * Float(x * x * (3 - 2 * x))
            }
        }
        if branch.isHeirOfItsMother, branch.parent != nil {
            // Its base keeps within the collar, or it would come through that with a hard edge, being as stout as the limb that bears it. With the collar it is
            // given up as the break comes near, see `mergedAt` in the shaders.
            let girth = branch.standingRadius(at: 0), most = Double(room.mostRoom), x = min(max((-Double(front) - 0.45 * most) / max(0.5 * most, 1e-6), 0), 1)
            let slim = most > 0 ? Self.slimness * x * x * (3 - 2 * x) : Self.slimness
            for index in radii.indices {
                let y = Double(index) * spacing / (Self.slimPart * girth)
                guard y < 1 else { break }
                radii[index] *= Float(1 - slim * (1 - y * y * (3 - 2 * y)))
            }
        }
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

    /// Over this length at its end the hollow wall of a withered limb goes over into sound tissue.
    private static let wallEnd = 12.0
    /// By how much of its girth an heir is slimmer at its base, and for how many girths from there on.
    private static let slimness = 0.3, slimPart = 3.0

    /// A limb that stopped where it bore a child ends in a fine tip, while the child may have
    /// become as stout as the limb is further back. The child is then the limb's continuation:
    /// the limb keeps the child's girth up to there and ends inside it.
    private func carryStoutChildren(_ radii: inout [Float], branch: Branch, child: (BranchID) -> Branch) {
        stoutChildren = []
        for id in branch.children {
            let child = child(id)
            let girth = child.standingRadius(at: 0)
            guard girth > branch.standingRadius(at: child.attachS) else { continue }
            stoutChildren.append(id)
            for index in radii.indices {
                let behind = child.attachS - Double(index) * spacing
                let x = min(behind > 0 ? behind / (4 * girth) : -behind / (1.5 * girth), 1)
                let share = behind < 0 ? 1 + (child.shareBeyondJoint - 1) * min(-behind / 1.5, 1) : 1
                let lack = share * girth * (1 - x * x * (3 - 2 * x)) - Double(radii[index])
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

    /// Of the axis, taken over some nodes to either side.
    func direction(at node: Int, over reach: Int) -> SIMD3<Double> {
        simd_normalize(positions[min(node + reach, count) + 1] - positions[max(min(node, count) - reach, 0) + 1])
    }

    /// How much longer or shorter the skin is than the axis, on the side of `point`, because the axis
    /// is bent: 1 where it is straight, and 0 or less where the skin folds into itself.
    func openness(at node: Int, toward point: SIMD3<Double>) -> Double {
        let reach = max(1, min(Int(roundedGirth(at: node) / (2 * spacing)), node, count - node))
        guard node >= reach, node + reach <= count else { return 1 }
        let here = positions[node + 1], length = Double(reach) * spacing
        let bend = (positions[node - reach + 1] + positions[node + reach + 1] - 2 * here) / (length * length)
        return 1 - simd_dot(point - here, bend)
    }

    func roundedGirth(at node: Int) -> Double { Double(roundedGirths[min(max(node, 0), count)]) }

    /// The nearest place of the limb to `point`, by its rounded girths, and the distance from its
    /// surface there; nil if that is more than `limit`. `u` is a node.
    func nearest(to point: SIMD3<Double>, within limit: Double) -> (u: Int, distance: Double)? {
        let target = SIMD3<Float>(point - origin.place)
        var best: (u: Int, distance: Double)?
        func least(_ stretch: Stretch) -> Double {
            Double(simd_distance(stretch.center, target) - stretch.reach - stretch.girth * Self.excess) - 1e-4
        }
        func visit(_ level: Int, _ index: Int) {
            guard least(bounds[level, index]) <= best?.distance ?? limit else { return }
            if level == 0 {
                let first = index * LimbBounds.leafCells
                for node in first...min(first + LimbBounds.leafCells, count) {
                    let distance = simd_distance(positions[node + 1], point) - Double(roundedGirths[node])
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

    /// The organism takes stock every few seconds, and tells of small changes later or not at all. So
    /// that nothing leaps, a limb goes over to its present state from the one in which it is shown.
    private func updateLife(from branch: Branch, start: Int, ending: Float) {
        let now = LimbLife(glow: Float(branch.glow), vigor: Float(branch.vigor), damage: Float(branch.damage), porosity: Float(branch.porosity),
                           decay: Float(branch.decay - branch.dusk), growing: [.embryonic, .growing, .exploratory].contains(branch.state) ? 1 : 0, ending: ending, front: front, foot: room.foot, fork: room.fork, dusk: Float(branch.dusk), night: night, roomA: room.first, roomB: room.second)
        if let lifeTick {
            let share = min(Double(start - lifeTick) / Double(Self.lifeEase), 1)
            lifeBefore = lifeBefore.mixed(with: life, Float(share))
        } else {
            lifeBefore = now
        }
        (life, lifeTick) = (now, start)
    }

    /// `ending` says how far it has given up its own end for that of a fan, which it does over the last `endLength`.
    func record(of branch: Branch, tick: Int, ending: (share: Float, length: Float)) -> LimbRecord {
        updateLife(from: branch, start: tick - lengthTicks, ending: ending.share)
        var record = LimbRecord()
        record.nodeCount = UInt32(count)
        record.spacing = Float(spacing)
        record.lengthBefore = Float(lengthBefore)
        record.length = Float(length)
        // What is long over takes no time, for its beginning gets out of reach of the GPU's clock.
        func change(since start: Int, over ticks: Int) -> (Int32, Float) {
            tick - start < SceneClock.oldest ? (SceneClock.tick(start), Float(ticks)) : (0, 0)
        }
        (record.lengthTick, record.lengthTicks) = change(since: tick - lengthTicks, over: lengthTicks)
        (record.girthTick, record.girthTicks) = change(since: girthTick, over: girthTicks)
        (record.rootTick, record.rootTicks) = change(since: rootTick, over: rootTicks)
        record.rootBefore = rootBefore
        record.root = rooting.shape
        // Kept while the end comes back.
        if ending.length > 0 { endLength = ending.length }
        record.endLength = endLength
        record.bornTick = SceneClock.tick(ofBirth: branch.bornAt, timeStep: timeStep, now: tick)
        record.pathDistance = Float(branch.pathDistanceAtBase - origin.path)
        record.scale = Float(branch.scale)
        record.state = UInt32(branch.state.rawValue)
        record.generation = UInt32(clamping: branch.generation)
        (record.lifeTick, record.lifeTicks) = (SceneClock.tick(tick - lengthTicks), Float(Self.lifeEase))
        (record.lifeBefore, record.life) = (lifeBefore, life)
        record.seed = UInt32(truncatingIfNeeded: (UInt64(truncatingIfNeeded: id) &+ 1) &* 0x9E37_79B9_7F4A_7C15 >> 32)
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
