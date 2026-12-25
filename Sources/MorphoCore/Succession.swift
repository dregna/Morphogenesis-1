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
    public var span: Double = 2000
    /// How long before that a limb there gives way.
    public var notice: Double = 400
    /// How long before the tissue withers it is foreseen which side of a fork is to go on. Axes on the other come to their ends.
    public var foresight: Double = 1000
    /// Growing axes at which no further heirs are born.
    public var leaders: Int = 3
    /// The first Fibonacci number, by index, at which an heir may be born: F(9) = 34.
    public var heirIndex: Int = 9
    /// The fastest at which the front goes on, relative to the standard velocity of growth.
    public var pace: Double = Golden.phi

    public init() {}
}

extension SimConfig {
    /// What an heir has: a limb of full scale stays so, and any other comes nearer to it by the golden ratio.
    func heirScale(ofParent scale: Double) -> Double { scale >= 1 ? scale : 1 - (1 - scale) / Golden.phi }

    /// Radius of the tightest bend of a leading axis, all that turns it taken together.
    var leadingBend: Double { 2 * max(matureRadius, 1) }
}

extension Branch {
    /// The limb from which energy reaches it, and to which it gives. Nil for the one to which all others are joined.
    var feeder: Branch? {
        guard let mother, !succeeds else { return nil }
        return mother
    }
    /// Whether it has taken over the lead from its mother, who gives way.
    var succeeds: Bool { mother.map { $0.successor == id } ?? false }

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

    /// Whether it has a tip that leads the way.
    var isInTheLead: Bool { isLeading && isGrowing && closingLength == nil && !isCollapsing && !hasResigned }
}

extension Organism {
    /// How far ahead of the front the horn reaches into which living tissue narrows there.
    private static func horn(_ radius: Double) -> Double { 1.1 * radius / Surface.hornSlope }

    /// Whether the front of withering is near enough that sheets let go.
    func isWithering(_ branch: Branch, at s: Double) -> Bool {
        guard config.succession != nil, branch.rear > 0 || root.id != 0 else { return false }
        return s - branch.rear < Self.horn(branch.taper.radius(at: s))
    }

    /// Growing axes that lead.
    var leaders: Int { branches.reduce(0) { $0 + ($1.isInTheLead ? 1 : 0) } }

    /// Those among them that are neither starving nor beyond their age. Only the last of all goes on like that.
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
        if !waits { settleSuccession(succession) }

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
            guard -branch.rear * Surface.hornSlope < 3 * branch.radius else { continue }
            branch.refresh(&tissue)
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

        let had = Set(branches.lazy.filter(\.hasResigned).map(\.id))
        for branch in branches { branch.hasResigned = false }
        for child in forks {
            // How well each side lives, on this child and in all. The one that does worse gives way, so that the body never loses
            // the better part of itself; and one without an axis that still grows has less of a future.
            var life = (here: 0.0, there: 0.0), leads = (here: false, there: false), hasAxis = false
            for branch in branches where branch.isLiving && !branch.isCollapsing && !branch.hasResigned {
                let isThere = branch.isBeyond(child)
                // What was decided is not taken back lightly.
                let share = branch.vigor * branch.scale * branch.girth * max(1 - branch.senescence(at: time), 0) * (had.contains(branch.id) ? 0.5 : 1)
                if isThere { life.there += share } else { life.here += share }
                guard branch.isLeading else { continue }
                if isThere { hasAxis = true }
                if branch.isInTheLead { if isThere { leads.there = true } else { leads.here = true } }
            }
            if !leads.here { life.here *= 0.3 }
            if !leads.there { life.there *= 0.3 }
            let isDue = child.attachS < due, staysHere = life.here >= life.there || !hasAxis
            if staysHere {
                if isDue {
                    (child.isCollapsing, child.haste) = (true, Golden.phi * Golden.phi)
                    events.record(.collapse, time: time, branch: child)
                } else if hasAxis {
                    for branch in branches where branch.isBeyond(child) { branch.hasResigned = true }
                }
            } else {
                if isDue {
                    (root.successor, root.stump) = (child.id, child.attachS)
                    (root.isCollapsing, root.haste) = (true, Golden.phi * Golden.phi)
                    events.record(.collapse, time: time, branch: root)
                } else {
                    for branch in branches where !branch.isBeyond(child) { branch.hasResigned = true }
                }
                return
            }
        }
    }
}

extension Branch {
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
