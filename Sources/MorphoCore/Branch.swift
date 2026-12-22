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
/// Its form follows from its genome and from a random stream seeded by its ancestry, so
/// apart from what it senses around it, nothing that happens in other limbs affects it.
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

    // Inheritance.
    public let genome: Genome
    /// How the genome differs from the parent's. `Organism.mutationHistory(of:)` gives
    /// the whole line of descent.
    public let mutations: [Mutation]
    /// Seeds this branch's random stream and, with their ordinals, its children's.
    let identity: UInt64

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
    /// so that births that coincide by the law tie, as long as the rounding errors of
    /// their exact times stay well below the grid. Two errors that straddle a midpoint of
    /// the grid can still part a tie, by one grid step.
    private(set) var nextBirthTime = Double.infinity
    /// The same before rounding. Children are anchored here, or rounding would add up
    /// over the generations and part births that coincide.
    private var nextBirthExact = Double.infinity

    // Form.
    /// The centreline on a lattice of equal arc-length spacing. The tip usually lies
    /// beyond the last node; `sample(at:)` reaches it. Nodes are rebuilt as they are read.
    public var nodes: NodeList { NodeList(line: line, taper: taper) }
    private(set) var line: Centreline
    /// Structural radius along the branch.
    var taper: Taper
    /// Structural radius at the base, the largest of the branch.
    public var radius: Double { taper.radius(at: 0) }
    /// Volume of the branch and all it carries, at its latest structural adaptation.
    var mass = 0.0
    /// Energy transported through the branch relative to what its size calls for, from
    /// the energy economy. 1 is neutral; more thickens it, less never thins it.
    var energyFlow = 1.0
    /// Where energy lies from the tip, from the energy economy: a direction with a
    /// length of 0 (neutral) to 1.
    var energyOpportunity = SIMD3<Double>.zero
    /// +1, or −1 for a branch that winds the other way.
    public var windingSense: Double { trajectory.sense }
    /// Current curvature at the tip.
    public var curvature: Double { simd_length(tipBend) }
    /// The curvature that guidance adds at the tip, toward the normal and the binormal of
    /// its frame. Read once for each new lattice cell; zero leaves the pure spiral.
    ///
    /// This is the final value: `config.steeringStrength` is already part of it, applied
    /// by `Steering`, and does not scale it again. At strength zero nothing writes it.
    var steering = SIMD2<Double>.zero
    /// Curvature vector of the cell at the tip.
    var tipBend: SIMD2<Double> { line.lastBend }
    var base: Centreline.Station { line.origin }
    var spacing: Double { line.spacing }
    /// Handles of this branch's balls in the organism's tissue: one at every
    /// `tissueStride`-th node.
    private(set) var tissueHandles: [SpatialHash.Handle] = []
    static let tissueStride = 10
    private var trajectory: Trajectory
    /// Direction of the next child about the tangent, from the normal to the binormal.
    private var nextAzimuth: Double
    /// The branch's own stream, so its form does not depend on what happens elsewhere.
    var random: RandomStream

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
        var identity: UInt64
        var genome = Genome()
        var mutations: [Mutation] = []
        /// The branch's own stream, seeded by `identity`.
        var random: RandomStream
    }

    /// `config` is the organism's; the genome's influence is applied here.
    init(id: BranchID, origin: Origin, config: SimConfig) {
        let config = config.expressed(by: origin.genome)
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
        identity = origin.identity
        genome = origin.genome
        mutations = origin.mutations
        scale = origin.scale
        velocity = config.growthVelocity * origin.scale
        energy = config.initialEnergy
        clock = FibonacciClock(unit: config.fibonacciUnit * origin.scale,
                               firstIndex: config.firstThresholdIndex)
        taper = Taper(scale: origin.scale, config: config)
        let spacing = config.latticeSpacing * origin.scale
        random = origin.random
        trajectory = Trajectory(scale: origin.scale, sense: origin.sense, config: config, random: &random)
        // The first child leaves from the outside of the curl.
        nextAzimuth = trajectory.firstDirection + .pi
        line = Centreline(origin: .init(position: origin.position, frame: origin.frame),
                          birth: origin.time, spacing: spacing,
                          bend: trajectory.nextBend(at: 0, ds: spacing, steering: .zero,
                                                    config: config, random: &random))
        scheduleNextBirth()
    }

    /// The centreline at arc length `s`, clamped to the branch, on the integrated curve
    /// itself: including the partial cell at the tip.
    public func sample(at s: Double) -> Node {
        let s = min(max(s, 0), length)
        let index = line.node(at: s)
        let ds = s - Double(index) * spacing
        var station = line.station(index)
        var birth = line.birth(index)
        if ds > 0 {
            station = line.following(station, cell: index, for: ds)
            let isLast = index + 1 == line.count
            let end = isLast ? length : Double(index + 1) * spacing
            let endBirth = isLast ? lengthTime : line.birth(index + 1)
            birth += (endBirth - birth) * ds / (end - Double(index) * spacing)
        }
        return Node(position: station.position, frame: station.frame, s: s,
                    radius: taper.radius(at: s), birth: birth)
    }

    // MARK: Growth

    func beginStep() {
        previousLength = length
    }

    /// Extends the branch to its length at `time`. All milestones before `time` must have
    /// been passed already. New balls go into `tissue`. Returns whether there are any,
    /// which is also when a tip should look around.
    @discardableResult
    func grow(to time: Double, config: SimConfig, tissue: inout SpatialHash) -> Bool {
        // Birth times are rounded, so the computed length can miss a milestone by a hair.
        length = min(max(length(at: time), clock.previousThreshold), clock.nextThreshold)
        lengthTime = time
        taper.length = length
        guard Double(line.count) * spacing <= length else { return false }
        let config = config.expressed(by: genome)
        let known = tissueHandles.count
        while case let s = Double(line.count) * spacing, s <= length {
            line.append(birth: anchorTime + (s - anchorLength) / velocity,
                        bend: trajectory.nextBend(at: s, ds: spacing, steering: steering,
                                                  config: config, random: &random))
            if (line.count - 1) % Self.tissueStride == 0 { settle(in: &tissue) }
        }
        return tissueHandles.count > known
    }

    /// Puts a ball at the last node.
    func settle(in tissue: inout SpatialHash) {
        let node = line.count - 1
        tissueHandles.append(tissue.insert(position: line.last.position,
                                           radius: taper.radius(at: Double(node) * spacing),
                                           branch: id, node: node))
    }

    /// Brings the balls of this branch up to its present radii.
    func refresh(_ tissue: inout SpatialHash) {
        for (index, handle) in tissueHandles.enumerated() {
            tissue.setRadius(taper.radius(at: Double(index * Self.tissueStride) * spacing), of: handle)
        }
    }

    /// Reaches the next milestone, at `nextBirthTime`, and returns the origin of the child
    /// that emerges there.
    func passMilestone(childID: BranchID, config: SimConfig, tissue: inout SpatialHash) -> Origin {
        let (time, exactTime) = (nextBirthTime, nextBirthExact)
        let crossing = clock.crossings(from: length, to: clock.nextThreshold)[0]
        state = .growing
        grow(to: time, config: config, tissue: &tissue)
        scheduleNextBirth()
        children.append(childID)
        taper.addSupport(attachS: crossing.length)

        let childIdentity = RandomStream.identity(ofChild: crossing.ordinal, of: identity)
        var childRandom = RandomStream(seed: childIdentity, label: "growth")
        let (childGenome, childMutations) = genome.inherited(using: &childRandom,
                                                             intensity: config.mutationIntensity)
        let own = config.expressed(by: genome), childs = config.expressed(by: childGenome)
        let base = sample(at: crossing.length)
        let away = cos(nextAzimuth) * base.frame.normal + sin(nextAzimuth) * base.frame.binormal
        nextAzimuth += Golden.goldenAngle + own.goldenAngleVariation * random.range(-1, 1)
        let departure = childs.varied(childs.departureAngle, using: &childRandom)

        return Origin(parent: id, childOrdinal: crossing.ordinal, generation: generation + 1,
                      lineage: lineage, attachS: crossing.length,
                      attachNode: line.node(at: crossing.length),
                      pathDistance: pathDistanceAtBase + crossing.length, time: time,
                      exactTime: exactTime,
                      scale: own.childScale(ofParent: scale),
                      // Successive children wind in alternate senses.
                      sense: crossing.ordinal % 2 == 0 ? -windingSense : windingSense,
                      position: base.position,
                      frame: Frame(tangent: cos(departure) * base.frame.tangent + sin(departure) * away,
                                   normal: away),
                      identity: childIdentity, genome: childGenome, mutations: childMutations,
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
                      clock.eventCount, Int(state.rawValue), children.count, mutations.count] {
            digest.add(value)
        }
        children.forEach { digest.add($0) }
        for value in [attachS, pathDistanceAtBase, bornAt, scale, length, previousLength, velocity,
                      energy, clock.unit, clock.previousThreshold, clock.nextThreshold, anchorTime,
                      anchorLength, lengthTime, nextBirthTime, nextBirthExact, steering.x, steering.y,
                      nextAzimuth, mass, energyFlow] {
            digest.add(value)
        }
        digest.add(energyOpportunity)
        digest.add(identity)
        genome.digest(into: &digest)
        taper.digest(into: &digest)
        line.digest(into: &digest)
        trajectory.digest(into: &digest)
        random.digest(into: &digest)
    }
}

extension SimConfig {
    /// The parent's scale divided by `childScaleRatio`, softened so that it settles on
    /// `minimumScale` instead of shrinking for ever.
    func childScale(ofParent scale: Double) -> Double {
        scale - max(0, scale - minimumScale) * (1 - 1 / childScaleRatio)
    }
}
