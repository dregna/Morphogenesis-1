import Foundation
import simd

/// How a life goes on for which no limb is for ever, see `SimConfig.succession`.
///
/// The body is a colony, like the creeping rootstock of a fern. A few *leading axes* of full scale grow abreast. At a
/// Fibonacci milestone an axis may bear an *heir*: a child that does not shrink by φ but is of full scale again, with a clock
/// and a golden spiral of its own. So the early milestones 5, 8, 13, 21 …, which lie close together, are passed at the front
/// for ever, while on one endless axis each would take φ times as long to reach as the last.
///
/// Behind, the oldest tissue withers. The *front* of this withering follows the leading axes in the order in which they grew:
/// it stands where the tissue is as old as `span` says. Before it reaches a fork, one of the two sides has to give way, so
/// that what lives always hangs together. When that is the axis itself, its heir has taken over the lead, and in time nothing
/// is left of the older one. Descent is remembered, see `Branch.forebear`, but no life depends on those that are gone.
public struct Succession: Codable, Equatable {
    /// Seconds for which the tissue of a leading axis stands before it withers.
    public var span: Double = 1750
    /// How long before that a limb of full scale there gives way.
    public var notice: Double = 600
    /// How long before the tissue withers it is foreseen which side of a fork is to go on. Axes on the other come to their ends.
    public var foresight: Double = 800
    /// Growing axes at which no further heirs are born.
    public var leaders: Int = 3
    /// The first Fibonacci number, by index, at which an heir may be born: F(9) = 34.
    public var heirIndex: Int = 9
    /// The fastest at which the front goes on, relative to the standard velocity of growth.
    public var pace: Double = Golden.phi
    /// Velocity of a leading axis, as a share of what its scale would give it. The more slowly it goes, the more limbs stand on each
    /// length of it, and the more of them become stout before the withering comes to them.
    public var stride: Double = 0.47
    /// How many times its lifespan a limb lives that stands on a leading axis. As a rule it is then the withering that ends it.
    public var tenure: Double = 2
    /// How much more urgent the needs of a limb of full scale are than those of a twig: main limbs are fed first, and so go on for
    /// longer before want lets them close.
    public var favour: Double = 80
    /// How much sooner than others a limb decays that had to give way.
    public var haste: Double = 2
    /// How stout the stoutest limbs become, relative to a leading axis of the first lives of this kind. Every limb then levels off by its scale, so that
    /// a child in its prime is by the golden ratio finer than its mother, and none becomes a trunk. Nil where only leading axes level off.
    public var girth: Double?
    /// What has grown stays. No limb dies of hunger or age, and none ever draws in: hunger brings it to rest, in full form. Only what the front of
    /// withering has nearly come to, and all that stands on it, gives way: it stands as it is, takes no more part in life, and is forgotten after this many seconds.
    /// Nil where limbs die and withdraw.
    public var dusk: Double?
    /// How many limbs one that stands on a leading axis may come to bear, itself included. So no stretch of the body uses up what the next will need, and
    /// fresh ground is as richly clothed as old. Beyond that a milestone bears a bud, as in a full body. Only where there is a `dusk`.
    public var family: Int?
    /// About how long a limb becomes that does not lead, at scale 1, before it comes to its end and rests in full form. Nil for as long as it is fed.
    public var reach: Double?
    /// The same for a limb that leads, as long as another goes on. Nil for no end.
    public var axisReach: Double?
    /// How firmly a tip that leads turns away from where the dusk comes from, 0 to 1. Only where there is a `dusk`.
    public var outward: Double?

    public init() {}

    /// A saved life without one of the settings goes on with the value that this has here. So whoever adds one adds its line, and
    /// lets it leave lives of before as they were.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into field: inout T) throws {
            field = try values.decodeIfPresent(T.self, forKey: key) ?? field
        }
        try read(.span, into: &span)
        try read(.notice, into: &notice)
        try read(.foresight, into: &foresight)
        try read(.leaders, into: &leaders)
        try read(.heirIndex, into: &heirIndex)
        try read(.pace, into: &pace)
        try read(.stride, into: &stride)
        try read(.tenure, into: &tenure)
        try read(.favour, into: &favour)
        try read(.haste, into: &haste)
        girth = try values.decodeIfPresent(Double.self, forKey: .girth)
        dusk = try values.decodeIfPresent(Double.self, forKey: .dusk)
        family = try values.decodeIfPresent(Int.self, forKey: .family)
        reach = try values.decodeIfPresent(Double.self, forKey: .reach)
        axisReach = try values.decodeIfPresent(Double.self, forKey: .axisReach)
        outward = try values.decodeIfPresent(Double.self, forKey: .outward)
    }

    /// The finer a limb, the sooner it is gone, and the longer it may stay.
    func notice(of scale: Double) -> Double {
        dusk == nil ? notice * scale * scale : notice
    }

    /// See `Surface.wave`: a limb withdraws from the tip inward.
    static let wave = 3.0
}

extension SimConfig {
    /// What an heir has: a limb of full scale stays so, and any other comes nearer to it by the golden ratio.
    func heirScale(ofParent scale: Double) -> Double { scale >= 1 ? scale : 1 - (1 - scale) / Golden.phi }

    /// Radius of the tightest bend of a leading axis, all that turns it taken together.
    var leadingBend: Double { 2 * max(matureRadius, 1) * (succession?.girth ?? 1) }
}

extension Branch {
    /// The limb from which energy reaches it, and to which it gives. Nil for the one to which all others are joined.
    var feeder: Branch? {
        guard let mother, !succeeds else { return nil }
        return mother
    }
    /// Whether it has taken over the lead from its mother, who gives way.
    var succeeds: Bool { mother.map { $0.successor == id } ?? false }

    /// Whether it has given way and nothing is left in it that could live, though limbs on it may. Only in lives with a `Succession`.
    /// Worked out anew from its vigour in every turn: while an inflow lifts that above `fatalVigor` it is not wasting, and withering
    /// pauses. It has given way for good all the same, and does not grow again.
    var isWasting: Bool { hasSuccession && isLiving && isCollapsing && vigor < Self.fatalVigor }

    /// How much of its length still stands.
    var standingLength: Double { length - min(max(rear, 0), length) }

    /// The place at which the tissue was laid down at `time`.
    func place(laidDownAt time: Double) -> Double {
        guard time > bornAt else { return 0 }
        var low = 0, high = line.count - 1
        guard time < line.birth(high) else { return Double(high) * spacing }
        while high - low > 1 {
            let middle = (low + high) / 2
            if line.birth(middle) <= time { low = middle } else { high = middle }
        }
        return Double(low) * spacing
    }

    /// The bend by which a tip that leads turns away from `source`, in its own frame.
    func outward(from source: SIMD3<Double>, tip: Node, _ config: SimConfig) -> SIMD2<Double> {
        guard let strength = config.succession?.outward, isLeading, case let way = tip.position - source, simd_length(way) > 1 else { return .zero }
        let out = simd_normalize(way), bend = strength * min(max(1 - simd_dot(out, tip.frame.tangent) / 0.8, 0), 1) / config.leadingBend
        let side = SIMD2(simd_dot(out, tip.frame.normal), simd_dot(out, tip.frame.binormal)), aside = simd_length(side)
        return bend * (aside > 1e-6 ? side / aside : SIMD2(1, 0))
    }

    /// See `Succession.reach`. No two are of quite the same length.
    func hasReachedOut(_ config: SimConfig) -> Bool {
        guard let reach = isLeading ? config.succession?.axisReach : config.succession?.reach else { return false }
        return length > reach * scale * (0.7 + 0.6 * Double(identity >> 32 & 0xFFFF) / 0xFFFF)
    }

    /// Whether it has a tip that leads the way.
    var isInTheLead: Bool { isLeading && isGrowing && closingLength == nil && !isCollapsing && !hasResigned }
}

/// What lives on one side of a fork, see `Organism.settleSuccession`.
private struct Side {
    var life = 0.0, axes = 0, leaders = 0

    mutating func add(_ other: Side) { (life, axes, leaders) = (life + other.life, axes + other.axes, leaders + other.leaders) }
    mutating func remove(_ other: Side) { (life, axes, leaders) = (life - other.life, axes - other.axes, leaders - other.leaders) }
}

extension Organism {
    /// Whether the limb on a leading axis that bears `branch` in the end bears as many as it may.
    func hasFullFamily(_ branch: Branch) -> Bool {
        guard let limit = config.succession?.family, let family = branch.family else { return false }
        return families[family, default: 0] >= limit
    }

    /// How far ahead of the front the horn reaches into which living tissue narrows there.
    private static func horn(_ radius: Double) -> Double { 1.1 * radius / Surface.hornSlope }

    /// Whether the front of withering is near enough that sheets let go.
    func isWithering(_ branch: Branch, at s: Double) -> Bool {
        // Where what has grown stays, none begins where it is night. Those that are there stay as well.
        if let night = nightfall(on: branch) { return s - night < 0.9 * Branch.duskReach }
        guard config.succession != nil, branch.rear > 0 || root.id != 0 else { return false }
        return s - branch.rear < Self.horn(branch.taper.radius(at: s))
    }

    /// Growing axes that lead.
    var leaders: Int { branches.reduce(0) { $0 + ($1.isInTheLead ? 1 : 0) } }

    /// Those among them that are neither starving nor beyond their age. Only the last of all that have not resigned goes on like that.
    var soundLeaders: Int {
        branches.reduce(0) { $0 + ($1.isInTheLead && $1.vigor >= Branch.closingVigor && $1.senescence(at: time) <= 1 ? 1 : 0) }
    }

    /// Whether a leading axis lives on it, or it is one. Then it holds however old it is, or the front of the body would fall with it;
    /// it goes when the withering has come to it.
    func carriesLead(_ branch: Branch) -> Bool {
        guard branch.hasSuccession else { return false }
        return branches.contains { $0.isLeading && $0.isLiving && !$0.isCollapsing && !$0.hasResigned && $0.isBeyond(branch) } || branch.isLeading
    }

    /// Whether the next milestone of `parent` is to bear an heir.
    func expectsHeir(from parent: Branch) -> Bool {
        guard let succession = config.succession, parent.isLeading, !parent.isCollapsing, !parent.hasResigned, parent.vigor > 0.4,
              // An axis has no room to become stout within its last spiral.
              parent.closingLength == nil,
              parent.clock.firstIndex + parent.clock.eventCount >= succession.heirIndex else { return false }
        return leaders < succession.leaders
    }

    /// What may open a centre that is to lead, since too few are left that do: any axis, and where none is sound, a stout limb.
    enum Need { case none, axes, limbs }
    var needOfHeirs: Need {
        guard let succession = config.succession else { return .none }
        let leaders = soundLeaders
        guard leaders > 0 else { return .limbs }
        guard 2 * leaders < succession.leaders else { return .none }
        return branches.contains { $0.isLeading && $0.isLiving && !$0.isCollapsing && !$0.hasResigned && $0.vigor > 0.5 } ? .axes : .limbs
    }

    /// Moves the front of withering on, and settles who gives way before it.
    func wither(for duration: Double) {
        guard let succession = config.succession else { return }
        // Where nothing leads, all that stands is needed to bear the next heir. So the front waits, and nobody has to give way.
        let waits = leaders == 0
        if waits {
            for branch in branches { branch.hasResigned = false }
        } else {
            settleSuccession(succession)
        }

        let step = succession.pace * config.growthVelocity * duration
        var moved = false
        // The one from which the living hang, and what remains of those before it.
        for head in branches where head.mother == nil && !(waits && head === root) {
            var goal = head.rear + step
            if !head.isRelieved { goal = min(goal, head.place(laidDownAt: time - succession.span)) }
            // Nothing is ever cut off: what has given way is gone before the tissue goes on which it stands.
            if let stump = head.stump {
                if head.decay < 1 { goal = min(goal, stump - Self.horn(head.taper.radius(at: stump))) }
            } else {
                goal = min(goal, head.length - Self.horn(head.radius))
            }
            for id in head.children where id != head.successor {
                let child = branch(id: id)!
                goal = min(goal, child.attachS - Self.horn(child.isLiving ? head.taper.radius(at: child.attachS) : child.surfaceRadius(at: 0)))
            }
            guard goal > head.rear else { continue }
            head.rear = goal
            moved = true
            if let id = head.successor, let heir = head.children.contains(id) ? branch(id: id) : nil, goal >= heir.attachS {
                head.release(heir)
                heir.rear = goal - heir.attachS
                markChanged([head, heir])
            }
        }
        guard moved else { return }
        var changed: [Branch] = []
        for branch in branches {
            if let mother = branch.mother { branch.rear = mother.rear - branch.attachS }
            // Only where the horn can be seen.
            if -branch.rear * Surface.hornSlope < 3 * branch.radius {
                branch.refresh(&tissue)
            } else if branch.rear < -(branch.abides ? Branch.duskReach : Branch.witheringReach) {
                continue
            }
            changed.append(branch)
        }
        markChanged(changed)
    }

    /// Before the front of withering comes to a fork, the side that does worse gives way. Long before that it resigns: its axes come
    /// to their ends and nothing new opens on it, so that by then the body has grown on elsewhere and loses little.
    private func settleSuccession(_ succession: Succession) {
        let root = self.root
        guard root.isLiving, !root.isCollapsing else { return }
        let due = root.place(laidDownAt: time - succession.span + succession.notice)
        let foreseen = root.place(laidDownAt: time - succession.span + succession.foresight)
        let forks = root.children.compactMap { branch(id: $0) }
            .filter { $0.isLiving && !$0.isCollapsing && $0.attachS < foreseen && time - $0.bornAt > succession.notice }
            .sorted { ($0.attachS, $0.id) < ($1.attachS, $1.id) }

        // How well each side of a fork lives: one on what stands beyond it, and one on all the rest. In one walk from the mothers to
        // their children.
        var sides: [BranchID: Side] = [:], whole = Side(), sideOf: [BranchID: BranchID] = [:]
        for branch in branches {
            let side = branch.mother.flatMap { $0 === root ? branch.id : sideOf[$0.id] }
            sideOf[branch.id] = side
            let had = branch.hasResigned
            branch.hasResigned = false
            guard branch.isLiving, !branch.isCollapsing else { continue }
            var own = Side()
            // What was decided is not taken back lightly.
            own.life = branch.vigor * branch.scale * branch.girth * max(1 - branch.senescence(at: time), 0) * (had ? 0.5 : 1)
            if branch.isLeading { own.axes = 1 }
            if branch.isInTheLead { own.leaders = 1 }
            whole.add(own)
            if let side { sides[side, default: Side()].add(own) }
        }
        for child in forks {
            // The one that does worse gives way, so that the body never loses the better part of itself; and one without an axis that
            // still grows has less of a future.
            let there = sides[child.id] ?? Side(), hasAxis = there.axes > 0
            let lifeThere = there.life * (there.leaders > 0 ? 1 : 0.3)
            let lifeHere = (whole.life - there.life) * (whole.leaders > there.leaders ? 1 : 0.3)
            let limit = hasAxis ? due : root.place(laidDownAt: time - succession.span + succession.notice(of: child.scale))
            let isDue = child.attachS < limit
            if lifeHere >= lifeThere || !hasAxis {
                if isDue {
                    (child.isCollapsing, child.haste) = (true, succession.haste)
                    if succession.dusk == nil || child.scale > 0.3 { events.record(.collapse, time: time, branch: child) }
                } else if hasAxis {
                    for branch in branches where sideOf[branch.id] == child.id { branch.hasResigned = true }
                } else {
                    continue
                }
                whole.remove(there)
            } else {
                if isDue {
                    (root.successor, root.stump) = (child.id, child.attachS)
                    (root.isCollapsing, root.haste) = (true, succession.haste)
                    events.record(.collapse, time: time, branch: root)
                    events.record(.passing, time: time, branch: child)
                } else {
                    for branch in branches where sideOf[branch.id] != child.id { branch.hasResigned = true }
                }
                return
            }
        }
    }
}

extension Branch {
    /// Whether it has given way and stands in full form until it is forgotten, see `Succession.dusk`.
    var isOnTheWayOut: Bool { abides && (isCollapsing || !isLiving) }

    func canBearHeir(_ need: Organism.Need) -> Bool {
        need != .none && !isCollapsing && !hasResigned && (isLeading || need == .limbs && scale > 0.3)
    }

    /// Whether it is `other` or hangs on it.
    fileprivate func isBeyond(_ other: Branch) -> Bool {
        var next: Branch? = self
        while let limb = next, limb.id >= other.id {
            if limb === other { return true }
            next = limb.mother
        }
        return false
    }

    /// Whether the heir that took over from it no longer hangs on it.
    fileprivate var isRelieved: Bool { successor.map { !children.contains($0) } ?? false }

    /// The heir stands by itself from now on.
    fileprivate func release(_ heir: Branch) {
        children.removeAll { $0 == heir.id }
        taper.vacateSupport(of: heir.childOrdinal)
        heir.standAlone()
    }

    /// Whether nothing of a dead limb is left, once it has decayed.
    var hasWithered: Bool {
        guard let stump else { return true }
        return rear >= min(stump + surface.stubLength, length)
    }
}
