import Foundation
import simd

/// Persistent and monotonic: assigned in order of birth and never reused.
public typealias BranchID = Int

/// A point of a branch's centreline.
public struct Node: Codable, Equatable {
    public var position: SIMD3<Double>
    /// Parallel-transported along the branch, so it never flips or twists.
    public var frame: Frame
    /// Arc length from the base of the branch.
    public var s: Double
    public var radius: Double
    /// Simulation time at which the tip passed here.
    public var birth: Double
}

/// Developmental state (SPEC §18).
public enum LifeState: UInt8, Codable, CaseIterable {
    /// Has not yet reached its first milestone.
    case embryonic
    case growing
}

/// One growing limb with its own Fibonacci clock. Only `Organism` changes branches.
///
/// Length is a function of time, anchored where the velocity last changed, rather than a
/// running sum. Its value, the birth times and the geometry therefore do not depend on
/// how time is divided into steps.
public final class Branch {
    // Ancestry.
    public let id: BranchID
    public let parent: BranchID?
    public internal(set) var children: [BranchID] = []
    /// Position among the parent's children, from 0.
    public let childOrdinal: Int
    public let generation: Int
    /// The branch that founded this one's lineage.
    public let lineage: BranchID

    // Attachment.
    /// Arc length along the parent at which this branch begins.
    public let attachS: Double
    /// The last parent node at or before `attachS`.
    public let attachNode: Int
    /// Distance from the organism's origin to this branch's base, along the branches.
    public let pathDistanceAtBase: Double
    public let bornAt: Double

    // Development.
    /// Developmental scale: multiplies both threshold unit and velocity.
    public let scale: Double
    public private(set) var length = 0.0
    /// Length at the start of the latest step.
    public private(set) var previousLength = 0.0
    public private(set) var velocity: Double
    public private(set) var state = LifeState.embryonic
    public internal(set) var energy: Double
    public var previousThreshold: Double { clock.previousThreshold }
    public var nextThreshold: Double { clock.nextThreshold }
    private var clock: FibonacciClock
    private var anchorTime: Double
    private var anchorLength = 0.0
    /// When the current length was reached.
    private var lengthTime: Double
    /// When the next milestone is reached at the current velocity; infinite at rest.
    /// Births are scheduled by this time, which is rounded to a grid of about a nanosecond
    /// so that births that coincide by the law coincide exactly.
    private(set) var nextBirthTime = Double.infinity
    /// The same before rounding. Children are anchored here, or rounding would add up
    /// over the generations and part births that coincide.
    private var nextBirthExact = Double.infinity

    // Form.
    /// The centreline on a lattice of equal arc-length spacing. The tip usually lies
    /// beyond the last node; `sample(at:)` reaches it.
    public private(set) var nodes: [Node]
    /// Structural radius of new growth.
    public let radius: Double
    /// +1, or −1 for a branch that winds the other way.
    public var windingSense: Double { trajectory.sense }
    /// Current curvature at the tip.
    public var curvature: Double { simd_length(bends[bends.count - 1]) }
    /// Curvature that guidance adds at the tip, toward the normal and the binormal of its
    /// frame. Read once for each new lattice cell; zero leaves the pure spiral.
    var steering = SIMD2<Double>.zero
    /// `bends[k]` is the constant curvature vector between nodes k and k + 1.
    private var bends: [SIMD2<Double>]
    private let spacing: Double
    private var trajectory: Trajectory
    /// Direction of the next child about the tangent, from the normal to the binormal.
    private var nextAzimuth: Double
    /// The branch's own stream, so its form does not depend on what happens elsewhere.
    private var random: RandomStream

    /// `Organism.revision` at the latest change of geometry or attributes.
    public internal(set) var revision = 0

    /// Where and how a branch comes into being.
    struct Origin {
        var parent: BranchID?
        var childOrdinal = 0
        var generation = 0
        var lineage: BranchID
        var attachS = 0.0
        var attachNode = 0
        var pathDistance = 0.0
        /// Birth time, as scheduled and before rounding.
        var time = 0.0
        var exactTime = 0.0
        var scale = 1.0
        var sense = 1.0
        var position = SIMD3<Double>.zero
        /// The normal points straight away from the parent.
        var frame: Frame
        var random: RandomStream
    }

    init(id: BranchID, origin: Origin, config: SimConfig) {
        self.id = id
        parent = origin.parent
        childOrdinal = origin.childOrdinal
        generation = origin.generation
        lineage = origin.lineage
        attachS = origin.attachS
        attachNode = origin.attachNode
        pathDistanceAtBase = origin.pathDistance
        bornAt = origin.time
        anchorTime = origin.exactTime
        lengthTime = origin.time
        scale = origin.scale
        velocity = config.growthVelocity * origin.scale
        energy = config.initialEnergy
        clock = FibonacciClock(unit: config.fibonacciUnit * origin.scale,
                               firstIndex: config.firstThresholdIndex)
        radius = config.growthRadius * config.structuralThickness * origin.scale
        spacing = config.latticeSpacing * origin.scale
        random = origin.random
        trajectory = Trajectory(scale: origin.scale, sense: origin.sense, config: config, random: &random)
        // The first child leaves from the outside of the curl.
        nextAzimuth = trajectory.firstDirection + .pi
        nodes = [Node(position: origin.position, frame: origin.frame, s: 0,
                      radius: radius, birth: origin.time)]
        bends = [trajectory.nextBend(at: 0, ds: spacing, steering: .zero, config: config, random: &random)]
        scheduleNextBirth()
    }

    /// The centreline at arc length `s`, clamped to the branch, on the integrated curve
    /// itself: including the partial cell at the tip.
    public func sample(at s: Double) -> Node {
        let s = min(max(s, 0), length)
        let index = nodeIndex(at: s)
        let node = nodes[index]
        let ds = s - node.s
        guard ds > 0 else { return node }

        let step = node.frame.bent(by: bends[index], ds: ds)
        var end = (s: length, radius: radius, birth: lengthTime)
        if index + 1 < nodes.count {
            let next = nodes[index + 1]
            end = (next.s, next.radius, next.birth)
        }
        let t = ds / (end.s - node.s)
        return Node(position: node.position + step.displacement, frame: step.frame, s: s,
                    radius: node.radius + (end.radius - node.radius) * t,
                    birth: node.birth + (end.birth - node.birth) * t)
    }

    /// The last node at or before `s`.
    func nodeIndex(at s: Double) -> Int {
        var index = min(Int(s / spacing), nodes.count - 1)
        // The division may round across a node.
        if nodes[index].s > s { index -= 1 }
        else if index + 1 < nodes.count, nodes[index + 1].s <= s { index += 1 }
        return index
    }

    // MARK: Growth

    func beginStep() {
        previousLength = length
    }

    /// Extends the branch to its length at `time`. All milestones before `time` must have
    /// been passed already.
    func grow(to time: Double, config: SimConfig) {
        // Birth times are rounded, so the computed length can miss a milestone by a hair.
        length = min(max(length(at: time), clock.previousThreshold), clock.nextThreshold)
        lengthTime = time
        while case let s = Double(nodes.count) * spacing, s <= length {
            let last = nodes.count - 1
            let step = nodes[last].frame.bent(by: bends[last], ds: spacing)
            nodes.append(Node(position: nodes[last].position + step.displacement, frame: step.frame,
                              s: s, radius: radius, birth: anchorTime + (s - anchorLength) / velocity))
            bends.append(trajectory.nextBend(at: s, ds: spacing, steering: steering,
                                             config: config, random: &random))
        }
    }

    /// Reaches the next milestone, at `nextBirthTime`, and returns the origin of the child
    /// that emerges there.
    func passMilestone(childID: BranchID, seed: UInt64, config: SimConfig) -> Origin {
        let (time, exactTime) = (nextBirthTime, nextBirthExact)
        let crossing = clock.crossings(from: length, to: clock.nextThreshold)[0]
        state = .growing
        grow(to: time, config: config)
        scheduleNextBirth()
        children.append(childID)

        var childRandom = RandomStream(seed: seed, label: "growth-\(childID)")
        let base = sample(at: crossing.length)
        let away = cos(nextAzimuth) * base.frame.normal + sin(nextAzimuth) * base.frame.binormal
        nextAzimuth += Golden.goldenAngle + config.goldenAngleVariation * random.range(-1, 1)
        let departure = config.varied(config.departureAngle, using: &childRandom)

        return Origin(parent: id, childOrdinal: crossing.ordinal, generation: generation + 1,
                      lineage: lineage, attachS: crossing.length,
                      attachNode: nodeIndex(at: crossing.length),
                      pathDistance: pathDistanceAtBase + crossing.length, time: time,
                      exactTime: exactTime,
                      scale: config.childScale(ofParent: scale),
                      // Successive children wind in alternate senses.
                      sense: crossing.ordinal % 2 == 0 ? -windingSense : windingSense,
                      position: base.position,
                      frame: Frame(tangent: cos(departure) * base.frame.tangent + sin(departure) * away,
                                   normal: away),
                      random: childRandom)
    }

    /// Use `Organism.setVelocity`, which also tracks which branches are growing.
    func changeVelocity(to newVelocity: Double, at time: Double) {
        precondition(newVelocity >= 0 && newVelocity.isFinite, "invalid growth velocity")
        // Re-anchoring needlessly would let rounding accumulate.
        guard newVelocity != velocity else { return }
        anchorLength = length
        anchorTime = time
        velocity = newVelocity
        scheduleNextBirth()
    }

    private func length(at time: Double) -> Double {
        anchorLength + velocity * (time - anchorTime)
    }

    private func scheduleNextBirth() {
        guard velocity > 0 else {
            nextBirthTime = .infinity
            nextBirthExact = .infinity
            return
        }
        nextBirthExact = anchorTime + (clock.nextThreshold - anchorLength) / velocity
        let grid = 0x1p30
        nextBirthTime = max((nextBirthExact * grid).rounded() / grid, anchorTime)
    }

    func digest(into digest: inout StateDigest) {
        for value in [id, parent ?? -1, childOrdinal, generation, lineage, attachNode,
                      clock.eventCount, Int(state.rawValue), children.count, nodes.count] {
            digest.add(value)
        }
        children.forEach { digest.add($0) }
        for value in [attachS, pathDistanceAtBase, bornAt, scale, length, previousLength, velocity,
                      energy, clock.unit, clock.previousThreshold, clock.nextThreshold, anchorTime,
                      anchorLength, lengthTime, nextBirthTime, nextBirthExact, radius, steering.x, steering.y,
                      spacing, nextAzimuth] {
            digest.add(value)
        }
        trajectory.digest(into: &digest)
        random.digest(into: &digest)
        for (node, bend) in zip(nodes, bends) {
            digest.add(node.position)
            digest.add(node.frame.tangent)
            digest.add(node.frame.normal)
            digest.add(node.frame.binormal)
            digest.add(node.s)
            digest.add(node.radius)
            digest.add(node.birth)
            digest.add(bend.x)
            digest.add(bend.y)
        }
    }
}

extension SimConfig {
    /// The parent's scale divided by `childScaleRatio`, softened so that it settles on
    /// `minimumScale` instead of shrinking for ever.
    func childScale(ofParent scale: Double) -> Double {
        scale - max(0, scale - minimumScale) * (1 - 1 / childScaleRatio)
    }
}
