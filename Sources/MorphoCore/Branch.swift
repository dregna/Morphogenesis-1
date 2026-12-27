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
    /// Simulation time at which the tip passed here. Between lattice nodes it is
    /// interpolated as if the speed had been steady, so in a cell in which the branch
    /// changed speed it is approximate, by up to about 0.021 s. A child's `bornAt` is exact.
    public var birth: Double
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
    /// The limb on which it stands, for as long as there is something of that. Nil for the founder, and for an heir once the axis
    /// that bore it has withered.
    public private(set) var parent: BranchID?
    /// The parent itself, which is always retained at least as long as this branch hangs on it.
    private(set) var mother: Branch?
    /// The limb that bore it, whether or not that is still there. Nil for the founder alone.
    public let forebear: BranchID?
    /// The children still physically present, in order of birth.
    public internal(set) var children: [BranchID] = []
    /// Position among the parent's children, from 0 for its first milestone. Centres of
    /// regeneration count from `regenerationOrdinal` instead, so that they never use up
    /// the place of a lawful child.
    public let childOrdinal: Int
    public let generation: Int
    /// Whether this branch arose as a centre of regeneration and not at a milestone.
    public var isRegeneration: Bool { childOrdinal >= Self.regenerationOrdinal }
    static let regenerationOrdinal = 1 << 16
    /// Centres of regeneration opened on this branch so far.
    var regenerationCount = 0
    /// The branch that founded this one's lineage.
    public let lineage: BranchID

    // Attachment.
    /// Arc length along the parent at which this branch begins.
    public let attachS: Double
    /// The last parent node at or before `attachS`.
    public let attachNode: Int
    /// Distance from the organism's origin to this branch's base, along the branches.
    public private(set) var pathDistanceAtBase: Double
    /// How much of that is along the founder. Follows from the mother.
    let founderDistance: Double
    // Succession, see `Succession`. Lives without it have no use for any of this.
    /// Whether it is one of the axes of full scale that lead the way: the founder or an heir.
    public let isLeading: Bool
    /// Generations since the nearest leading axis, and the distance from there along the limbs.
    let rank: Int
    let axisDistance: Double
    let hasSuccession: Bool
    /// The limb on a leading axis by which it hangs on that, itself if it stands there. Nil for leading axes.
    let family: BranchID?
    /// See `Succession.dusk`: it keeps its form until it is gone.
    let abides: Bool
    /// How far the front of withering has come, in arc length from the base; negative while it has not yet got here.
    public internal(set) var rear = 0.0
    /// The child that has taken over the lead, and where it stands.
    var successor: BranchID?
    var stump: Double?
    /// How much sooner than others it decays once it is dead, because it had to give way.
    var haste = 1.0
    /// Whether it is on the side of a fork that will give way, so that nothing new begins on it.
    var hasResigned = false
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
    public internal(set) var state = LifeState.embryonic
    /// Velocity in full vigour.
    let fullVelocity: Double
    /// The length at which the branch ends, once its closing spiral has begun.
    public private(set) var closingLength: Double?
    /// The length at which that spiral began.
    var closingStart: Double? { trajectory.closingStart }
    /// Whether it ends in an open sweep, for a fan to open around, and not in a fiddlehead.
    public var endsOpen: Bool { trajectory.endsOpen }
    /// Milestones reached so far. Their children may be gone.
    public var milestoneCount: Int { clock.eventCount }

    // Life.
    /// Stored energy, from 0 to `SimConfig.energyCapacity` × scale.
    public internal(set) var energy: Double
    /// How well supplied the branch has lately been, from 0 to 1.
    public internal(set) var vigor = 1.0
    /// Energy lately used, relative to what full growth takes, from 0 to 1.
    public internal(set) var glow = 0.0
    /// Phase in radians of the energy pulses that travel here, at `Organism.economyTime`;
    /// it advances by `pulseVelocity` radians per second.
    public internal(set) var pulsePhase: Double
    public internal(set) var pulseVelocity = 0.0
    /// Wounds left by lost limbs, healing at the cost of energy. 0 to 1.
    public internal(set) var damage = 0.0
    /// 0 for young tissue, toward 1 with age, damage and decay.
    public internal(set) var porosity = 0.0
    /// 0 until some time after death; at 1 nothing is left. The nodes' radii include it.
    public internal(set) var decay = 0.0
    public internal(set) var diedAt: Double?
    /// The limb this tip has grown into and joined.
    public internal(set) var fusedTo: BranchID?
    /// Places where limbs were lost, oldest first.
    public internal(set) var scars: [Scar] = []
    /// Whether the tip lies inside another limb, where no energy reaches it.
    public internal(set) var isEngulfed = false
    public var isLiving: Bool { diedAt == nil }
    public var isGrowing: Bool { velocity > 0 }
    /// What happens to the whole limb once its base gives way.
    var isCollapsing = false
    /// Other tissue within the tip's senses, at its latest look.
    var isCrowded = false
    /// A limb that the tip has touched.
    var contact: BranchID?
    /// Has stopped for good, after its closing spiral or by joining another limb.
    var isAtRest = false
    let metabolism: Metabolism
    /// How many times its lifespan it lives, see `SimConfig.endurance`.
    let endurance: Double
    /// Membranes attached to this branch, ascending. The record is `Organism.membranes`.
    var membranes: [Int] = []
    /// How many it has ever had, and until when it forms no other.
    var membraneCount = 0
    var membraneRestUntil = 0.0
    /// The same for fans, whose record is `Organism.fans`.
    var fans: [Int] = []
    var fanCount = 0
    var fanRestUntil = 0.0
    /// Inherited inclination to form membranes and fans. Follows from the identities of the branch
    /// and its ancestors.
    let membraneAffinity: Double
    /// What the branch has lately been able to collect, relative to the richest
    /// surroundings without competitors. 0 to 1.
    var outlook = 1.0
    var ledger = Ledger()
    /// The attributes as last reported to observers.
    var reported = SIMD8<Float>.zero
    public var previousThreshold: Double { clock.previousThreshold }
    public var nextThreshold: Double { clock.nextThreshold }
    private(set) var clock: FibonacciClock
    private(set) var anchorTime: Double
    private(set) var anchorLength = 0.0
    /// When the current length was reached.
    private(set) var lengthTime: Double
    /// When the next milestone is reached at the current velocity; infinite at rest.
    /// Births are scheduled by this time, which is rounded to a grid of about a nanosecond
    /// so that births that coincide by the law tie, as long as the rounding errors of
    /// their exact times stay well below the grid. Two errors that straddle a midpoint of
    /// the grid can still part a tie, by one grid step.
    private(set) var nextBirthTime = Double.infinity
    /// The same before rounding. Children are anchored here, or rounding would add up
    /// over the generations and part births that coincide.
    private(set) var nextBirthExact = Double.infinity

    // Form.
    /// The centreline on a lattice of equal arc-length spacing. The tip usually lies
    /// beyond the last node; `sample(at:)` reaches it. Nodes are rebuilt as they are read.
    public var nodes: NodeList { NodeList(line: line, surface: surface) }
    private(set) var line: Centreline
    /// Structural radius along the branch.
    var taper: Taper
    /// Structural radius at the base, the largest of the branch, regardless of decay.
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
    private(set) var trajectory: Trajectory
    /// Direction of the next child about the tangent, from the normal to the binormal.
    private(set) var nextAzimuth: Double
    /// The branch's own stream, so its form does not depend on what happens elsewhere.
    var random: RandomStream

    /// `Organism.revision` at the latest change of geometry or attributes.
    public internal(set) var revision = 0

    /// `config` is the organism's; the genome's influence is applied here.
    init(id: BranchID, origin: Origin, config: SimConfig) {
        let config = config.expressed(by: origin.genome)
        self.id = id
        parent = origin.parent
        mother = origin.mother
        forebear = origin.parent
        hasSuccession = config.succession != nil
        isLeading = hasSuccession && (origin.parent == nil || origin.isHeir)
        abides = config.succession?.dusk != nil
        rank = !hasSuccession ? origin.generation : isLeading ? 0 : origin.mother!.rank + 1
        family = rank == 0 || !hasSuccession ? nil : origin.mother!.family ?? id
        axisDistance = !hasSuccession || isLeading ? 0 : origin.mother!.axisDistance + origin.attachS
        rear = hasSuccession ? origin.mother.map { $0.rear - origin.attachS } ?? 0 : 0
        childOrdinal = origin.childOrdinal
        generation = origin.generation
        // Regeneration founds a new lineage.
        lineage = origin.childOrdinal >= Self.regenerationOrdinal ? id : origin.lineage
        attachS = origin.attachS
        attachNode = origin.attachNode
        pathDistanceAtBase = origin.pathDistance
        founderDistance = Self.founderDistance(attachS: origin.attachS, mother: origin.mother)
        bornAt = origin.time
        anchorTime = origin.exactTime
        lengthTime = origin.time
        identity = origin.identity
        genome = origin.genome
        mutations = origin.mutations
        scale = origin.scale
        fullVelocity = config.growthVelocity * origin.scale * (isLeading ? config.succession!.stride : 1)
        velocity = fullVelocity
        energy = config.initialEnergy * origin.scale
        pulsePhase = Double(origin.identity >> 11) * 0x1p-53 * 2 * .pi
        if origin.childOrdinal >= Self.regenerationOrdinal { state = .regenerating }
        clock = FibonacciClock(unit: config.fibonacciUnit * origin.scale,
                               firstIndex: config.firstThresholdIndex)
        metabolism = Metabolism(scale: origin.scale, identity: origin.identity, config: config)
        endurance = rank == 1 ? config.succession?.tenure ?? config.endurance(bornAt: origin.time) : 1
        membraneAffinity = Self.membraneAffinity(identity: origin.identity, mother: origin.mother)
        let youth = config.substance(atAge: origin.time * config.growthVelocity, isFounder: origin.parent == nil)
        taper = Taper(scale: origin.scale, config: config, consolidation: youth, reach: origin.parent == nil ? config.founderReach : nil, isLeading: isLeading)
        let spacing = config.latticeSpacing * origin.scale
        random = origin.random
        trajectory = Trajectory(scale: origin.scale, sense: origin.sense, config: config, random: &random)
        // The first child leaves from the outside of the curl.
        nextAzimuth = trajectory.firstDirection + .pi
        line = Centreline(origin: .init(position: origin.position, frame: origin.frame),
                          birth: origin.time, spacing: spacing,
                          bend: trajectory.nextBend(at: 0, ds: spacing, steering: .zero,
                                                    most: Self.tightestBend(parent: origin.parent, isLeading: isLeading, at: 0, config), config: config, random: &random))
        scheduleNextBirth()
    }

    /// The branch that was written by `write(to:tissue:)`. `line` is its centreline and `now` the
    /// time at which it was written. What hangs on it, its balls among them, is yet to come.
    init(reading reader: inout ByteReader, line: Centreline, find: (BranchID) -> Branch?, config: SimConfig,
         now: Double) throws {
        id = try reader.int(in: Plausible.ids, "branch")
        parent = try reader.optionalInt(in: Plausible.ids, "branch")
        mother = parent.flatMap(find)
        hasSuccession = config.succession != nil
        let record = hasSuccession ? try SuccessionRecord(reading: &reader) : nil
        generation = record?.generation ?? self.mother.map { $0.generation + 1 } ?? 0
        forebear = record?.forebear ?? parent
        (isLeading, rank, axisDistance) = (record?.isLeading ?? false, record?.rank ?? generation, record?.axisDistance ?? 0)
        family = rank == 0 || !hasSuccession ? nil : self.mother?.family ?? id
        abides = config.succession?.dusk != nil
        childOrdinal = try reader.int(in: 0...Plausible.count, "ordinal")
        regenerationCount = try reader.int(in: 0...Plausible.count, "number of centres")
        lineage = try reader.int(in: Plausible.ids, "branch")
        attachS = try reader.double(in: 0...Plausible.extent, "attachment")
        attachNode = try reader.int(in: 0...Plausible.nodes, "attachment")
        pathDistanceAtBase = try reader.double()
        founderDistance = record?.founderDistance ?? Self.founderDistance(attachS: attachS, mother: self.mother)
        bornAt = try reader.double()
        genome = try Genome(reading: &reader)
        mutations = try Mutation.list(reading: &reader)
        identity = try reader.uint64()

        scale = try reader.double(in: 1e-6...Plausible.radius, "scale")
        length = try reader.double(in: 0...Plausible.extent, "length")
        previousLength = try reader.double(in: 0...Plausible.extent, "length")
        velocity = try reader.double(in: 0...Plausible.radius, "velocity")
        guard let state = LifeState(rawValue: try reader.byte()) else { throw SaveError.corrupt("state of a branch") }
        self.state = state
        clock = try FibonacciClock(reading: &reader)
        anchorTime = try reader.double()
        anchorLength = try reader.double(in: 0...Plausible.extent, "length")
        lengthTime = try reader.double()
        nextAzimuth = try reader.double()
        random = try RandomStream(reading: &reader)
        trajectory = try Trajectory(reading: &reader)
        closingLength = trajectory.closingEnd
        self.line = line

        // What the genome makes of the configuration is worked out anew.
        let own = config.expressed(by: genome)
        fullVelocity = own.growthVelocity * scale * (isLeading ? config.succession!.stride : 1)
        metabolism = Metabolism(scale: scale, identity: identity, config: own)
        endurance = rank == 1 ? own.succession?.tenure ?? own.endurance(bornAt: bornAt) : 1
        membraneAffinity = record?.membraneAffinity ?? Self.membraneAffinity(identity: identity, mother: self.mother)
        taper = try Taper(reading: &reader, scale: scale, length: length, config: own, reach: parent == nil ? own.founderReach : nil,
                          isLeading: isLeading)
        mass = try reader.double(in: 0...ByteReader.largest, "mass")
        energyFlow = try reader.double(in: 0...100, "flow of energy")
        energyOpportunity = try reader.vector3()
        steering = try reader.vector2()

        (energy, vigor, glow) = (try reader.double(), try reader.double(), try reader.double())
        (pulsePhase, pulseVelocity) = (try reader.double(), try reader.double())
        (damage, porosity, decay) = (try reader.double(), try reader.double(), try reader.double())
        outlook = try reader.double()
        ledger = try Ledger(reading: &reader)
        diedAt = try reader.optionalDouble()
        fusedTo = try reader.optionalInt(in: Plausible.ids, "branch")
        contact = try reader.optionalInt(in: Plausible.ids, "branch")
        (isEngulfed, isCollapsing) = (try reader.bool(), try reader.bool())
        (isCrowded, isAtRest) = (try reader.bool(), try reader.bool())
        scars = try (0..<reader.count(ofSize: 48, "scars")).map { _ in try Scar(reading: &reader) }
        membraneCount = try reader.int(in: 0...Plausible.count, "number of membranes")
        membraneRestUntil = try reader.double()
        fanCount = try reader.int(in: 0...Plausible.count, "number of fans")
        fanRestUntil = try reader.double()
        reported = try reader.vector8()
        revision = try reader.int(in: 0...Plausible.count, "revision")
        if let record {
            (rear, haste, hasResigned) = (record.rear, record.haste, record.hasResigned)
            (successor, stump) = (record.successor, record.stump)
        }

        try check(reader, config: config, now: now)
        scheduleNextBirth()
        self.mother?.children.append(id)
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
                    radius: surfaceRadius(at: s), birth: birth)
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
        length = min(max(length(at: time), clock.previousThreshold), clock.nextThreshold,
                     closingLength ?? .infinity)
        lengthTime = time
        taper.length = length
        guard Double(line.count) * spacing <= length else { return false }
        let config = config.expressed(by: genome)
        let known = tissueHandles.count
        while case let s = Double(line.count) * spacing, s <= length {
            // Guidance fades from a closing spiral.
            if closingLength != nil { steering *= Trajectory.steeringFade }
            line.append(birth: anchorTime + (s - anchorLength) / velocity,
                        bend: trajectory.nextBend(at: s, ds: spacing, steering: steering, most: Self.tightestBend(parent: forebear, isLeading: isLeading, at: s, config),
                                                  config: config, random: &random))
            if (line.count - 1) % Self.tissueStride == 0 { settle(in: &tissue) }
        }
        return tissueHandles.count > known
    }

    /// The same limb elsewhere, and further by `path` from the founder, apart from its balls in the tissue. For tests.
    func move(by shift: SIMD3<Double>, path: Double) {
        line.move(by: shift)
        pathDistanceAtBase += path
    }

    /// Puts a ball at the last node.
    func settle(in tissue: inout SpatialHash) {
        let node = line.count - 1
        tissueHandles.append(tissue.insert(position: line.last.position,
                                           radius: surfaceRadius(at: Double(node) * spacing),
                                           branch: id, node: node))
    }

    /// Puts back all its balls, with the radii that they had.
    func settle(in tissue: inout SpatialHash, radii: [Double]) {
        for (index, radius) in radii.enumerated() {
            let node = index * Self.tissueStride
            tissueHandles.append(tissue.insert(position: line.station(node).position, radius: radius, branch: id, node: node))
        }
    }

    /// Brings the balls of this branch up to its present radii.
    func refresh(_ tissue: inout SpatialHash) {
        for (index, handle) in tissueHandles.enumerated() {
            tissue.setRadius(surfaceRadius(at: Double(index * Self.tissueStride) * spacing), of: handle)
        }
    }

    /// Reaches the next milestone, at `nextBirthTime`, and returns the origin of the child
    /// that emerges there.
    func passMilestone(childID: BranchID, isHeir: Bool = false, config: SimConfig, tissue: inout SpatialHash) -> Origin {
        let (time, exactTime) = (nextBirthTime, nextBirthExact)
        let crossing = clock.crossings(from: length, to: clock.nextThreshold)[0]
        if state == .embryonic || state == .regenerating { state = .growing }
        grow(to: time, config: config, tissue: &tissue)
        scheduleNextBirth()
        let azimuth = nextAzimuth
        let own = config.expressed(by: genome)
        nextAzimuth += Golden.goldenAngle + own.goldenAngleVariation * random.range(-1, 1)
        // Successive children wind in alternate senses.
        return bear(childID, ordinal: crossing.ordinal, at: crossing.length, azimuth: azimuth,
                    sense: crossing.ordinal % 2 == 0 ? -windingSense : windingSense,
                    isHeir: isHeir, time: time, exactTime: exactTime, config: config)
    }

    /// What it stood on is gone.
    func standAlone() {
        (parent, mother) = (nil, nil)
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

    /// Begins the closing spiral, or if `open` a sweep in which the limb runs out.
    /// Milestones within it still bear their children.
    func close(config: SimConfig, open: Bool = false) {
        guard closingLength == nil else { return }
        let clock = self.clock, config = config.expressed(by: genome)
        let tip = Trajectory.ClosingTip(length: length, radius: radius, bend: line.lastBend, nextNode: line.count,
                                        spacing: spacing, steering: steering, most: Self.tightestBend(parent: forebear, isLeading: isLeading, at: length, config))
        func milestone(_ index: Int) -> Double {
            clock.unit * Fibonacci.value(clock.firstIndex + clock.eventCount + index)
        }
        closingLength = open ? trajectory.sweep(from: tip, milestones: milestone, config: config)
            : trajectory.close(at: tip, milestones: milestone, config: config)
        scheduleNextBirth()
    }

    private func length(at time: Double) -> Double {
        anchorLength + velocity * (time - anchorTime)
    }

    private func scheduleNextBirth() {
        guard velocity > 0, clock.nextThreshold <= closingLength ?? .infinity else {
            nextBirthTime = .infinity
            nextBirthExact = .infinity
            return
        }
        nextBirthExact = anchorTime + (clock.nextThreshold - anchorLength) / velocity
        let grid = 0x1p30
        nextBirthTime = max((nextBirthExact * grid).rounded() / grid, anchorTime)
    }
}
