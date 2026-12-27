/// Milestones that come when there is nothing to grow from.
///
/// A birth is paid for out of the mother's store, but a mother without one still reaches her milestones: a limb in want
/// closes, and bears the children that lie on its last spiral. They have nothing either, close at once, and as a rule find
/// room for that before their own first milestone, so that the line ends with them. Where the first milestone comes early,
/// by the settings or by drift of the genome, it lies on that spiral as well. Then each of the destitute bears more, and as
/// that costs nothing, no price of energy can stop them.
///
/// So where want has lasted for generations, or the body is full, a milestone bears a bud: a limb like any other, with its
/// place, genome and number, that rests at length zero. It wakes if it is fed, and otherwise it withers.
extension Organism {
    /// A newborn with less than this share of what it should have got has got nothing.
    private static let pittance = 0.1
    /// Destitute limbs on end that gave up before their first milestone, after which the next is a bud. A line of three is
    /// rare in lives with the usual thresholds, and each further one some fifteen times as rare.
    private static let lastOfTheDestitute = 8
    /// Shares of the budget of living limbs. From the first on, where life begins to cost more, want is felt in the first
    /// generation; from the second on there is no room at all, not even for those that could pay.
    private static let crowded = 0.8, full = 1.0
    /// A bud wakes with this vigour.
    private static let wakingVigor = 0.6

    /// Whether limbs may be born although the body is full: the line has to go on, or nothing would ever go.
    var hasToMakeRoom: Bool { config.succession?.dusk != nil && soundLeaders == 0 }

    /// Whether what is born to this mother now, with `endowment` as a share of what it should have, stays a bud.
    func bearsBud(_ mother: Branch, endowment: Double) -> Bool {
        // Nothing begins on what is going into the dark.
        if mother.abides && mother.isCollapsing { return true }
        let crowd = economy.pressure.living
        if crowd >= Self.full && !hasToMakeRoom || hasFullFamily(mother) { return true }
        guard endowment < Self.pittance else { return false }
        let limit = crowd >= Self.crowded ? 1 : Self.lastOfTheDestitute
        var generations = 0, next: Branch? = mother
        while generations < limit, let limb = next, limb.gaveUpEarly { (generations, next) = (generations + 1, limb.mother) }
        return generations == limit
    }

    /// A bud waits, wakes, or withers.
    func tend(_ bud: Branch) {
        if bud.vigor < Branch.fatalVigor || bud.senescence(at: time) > 1 {
            die(bud)
        } else if bud.vigor > Self.wakingVigor, !bud.isCollapsing, economy.pressure.living < Self.full || hasToMakeRoom, !hasFullFamily(bud) {
            // It has not looked around by itself yet.
            bud.outlook = bud.mother?.outlook ?? 1
            bud.state = bud.isRegeneration ? .regenerating : .embryonic
            setVelocity(bud.fullVelocity, of: bud)
            events.record(.awakening, time: time, branch: bud)
        }
    }
}

extension Branch {
    /// Born, and not yet begun to grow.
    public var isBud: Bool { velocity == 0 && length == 0 && !isAtRest && isLiving }

    /// Whether it began to close before its first milestone.
    fileprivate var gaveUpEarly: Bool {
        closingStart.map { $0 < clock.unit * Fibonacci.value(clock.firstIndex) } ?? false
    }
}
