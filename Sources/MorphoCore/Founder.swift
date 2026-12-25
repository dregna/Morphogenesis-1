import Foundation
import simd

/// What sets the founder apart from other limbs in lives whose settings say so, see `SimConfig.founderReach`.
///
/// Everything else grows from it, so it is never given up: "PARENT CONTINUES" (SPEC §05). Hunger slows it, and nothing ends
/// it. Its length still has a bound in practice, since its full pace falls with the third power of its length:
///
///     dL/dt = v · (reach / L)³,  so  L⁴ grows in step with time
///
/// Each of its later milestones thus takes φ⁴ ≈ 6.9 times as long to reach as the one before.
extension SimConfig {
    /// Share of its velocity that a founder of this length has in full vigour.
    func founderPace(atLength length: Double) -> Double {
        guard let founderReach, length > founderReach else { return 1 }
        let share = founderReach / length
        return share * share * share
    }

    /// How many times the usual lifespan a limb of the founder has that is born at `time`: the square of the reaches that the
    /// founder in full vigour would then be long, which goes with the square root of its age. The longer it is, the more slowly
    /// everything about it goes, and the longer last the boughs that it bears. So they become stout with it, and an old trunk is not
    /// left as the one great limb. But all of them give way to others in the end, and the first ones as soon as ever.
    func endurance(bornAt time: Double) -> Double {
        guard let founderReach else { return 1 }
        return (1 + 4 * max(growthVelocity * time / founderReach - 1, 0)).squareRoot()
    }

    /// How much a limb widens behind its tip while the organism is young, as a share of what it does later. The seedling is
    /// slender, and its body comes with age and with what it bears. Its first limbs have half as far to go: they are the
    /// younger, and would otherwise be mere threads on their trunk. `age` is the organism's, in lengths grown at the standard
    /// velocity.
    func substance(atAge age: Double, isFounder: Bool) -> Double {
        guard let youthfulSubstance else { return 1 }
        let x = min(age / (youth ?? 1), 1), missing = (1 - youthfulSubstance) * (1 - x * x * (3 - 2 * x))
        return 1 - (isFounder ? missing : missing / 2)
    }
}

extension Branch {
    /// Whether it goes on growing for as long as the organism lives.
    func endures(_ config: SimConfig) -> Bool { parent == nil && config.founderReach != nil }

    /// The most that a limb may bend by all that turns it together, its spiral, its senses and its way home. An enduring founder grows
    /// stouter for as long as it lives, but a bend stays as it was laid down. So it leaves room for three times the usual radius,
    /// within which its girth levels off, see `Taper.radius`; bent more tightly than its own radius it would run through itself. Near its base, at `s`,
    /// it is a horn that never becomes stouter, and may bend as its spiral does, as wide as twice that horn.
    static func tightestBend(parent: BranchID?, isLeading: Bool = false, at s: Double, _ config: SimConfig) -> Double {
        // The first one stands on a horn that never becomes stout; the others are stout from the base on.
        if isLeading { return 1 / (parent == nil ? min(config.leadingBend, 1 + 2 * Surface.hornSlope * s) : config.leadingBend) }
        guard parent == nil, config.founderReach != nil else { return .infinity }
        return 1 / min(3 * max(config.matureRadius, 1), 1 + 2 * Surface.hornSlope * s)
    }

    /// The bend by which an enduring founder turns back before it leaves the water that feeds the organism, in the frame of its
    /// tip. It goes on around its own body, in place of away from it, and so the body keeps its extent however long it gets.
    func homeward(from tip: Node, _ config: SimConfig) -> SIMD2<Double> {
        let distance = simd_length(tip.position), x = min(max((distance / Environment.reach - 0.25) / 0.25, 0), 1)
        guard x > 0, endures(config) else { return .zero }
        let home = -tip.position / distance, inward = simd_dot(home, tip.frame.tangent)
        // Until it goes along the edge, a little inward.
        let bend = x * x * (3 - 2 * x) * min(max(1 - inward / 0.3, 0), 1) * Self.tightestBend(parent: parent, at: length, config)
        // To the side on which home lies. Where it goes straight away from it, any side is as good.
        let side = SIMD2(simd_dot(home, tip.frame.normal), simd_dot(home, tip.frame.binormal)), aside = simd_length(side)
        return bend * (aside > 1e-6 ? side / aside : SIMD2(1, 0))
    }

    static func founderDistance(attachS: Double, mother: Branch?) -> Double {
        guard let mother else { return 0 }
        return mother.parent == nil ? attachS : mother.founderDistance
    }

    /// Length of an enduring founder in units of its reach, from there on; 1 for every other limb.
    func ampleness(_ config: SimConfig) -> Double {
        guard parent == nil, let reach = config.founderReach else { return 1 }
        return max(length / reach, 1)
    }

    /// The stretches between limbs that an enduring founder bears at `places`, where there is room for another. Its horn and its
    /// youngest tissue are left out. `unit` is `SimConfig.fibonacciUnit`.
    func bareStretches(between places: [Double], unit: Double) -> [ClosedRange<Double>] {
        let inner = max(0.05 * length, min(rear, 0.9 * length))...(0.97 * length)
        let ends = [inner.lowerBound] + places.filter(inner.contains).sorted() + [inner.upperBound]
        return zip(ends, ends.dropFirst()).filter { $1 - $0 > 5 * unit }.map { $0...$1 }
    }

    /// Picks a place well inside one of them by `share`, 0 to 1, by the square of their lengths: the long ones first.
    static func place(at share: Double, in stretches: [ClosedRange<Double>]) -> Double {
        let weights = stretches.map { ($0.upperBound - $0.lowerBound) * ($0.upperBound - $0.lowerBound) }
        var rest = share * weights.reduce(0, +)
        for (stretch, weight) in zip(stretches, weights) {
            if rest < weight { return stretch.lowerBound + (0.2 + 0.6 * rest / weight) * (stretch.upperBound - stretch.lowerBound) }
            rest -= weight
        }
        return stretches.last!.upperBound
    }

    /// Where it bears limbs at present.
    var limbPlaces: [Double] { taper.supports.compactMap { $0.child == nil ? nil : $0.attachS } }

    /// How much more readily than another limb an enduring founder opens growth centres: by its length, and by its longest bare
    /// stretch once that is more than F(7) = 13 lengths.
    func readiness(_ config: SimConfig) -> Double {
        let ampleness = isLeading ? Golden.phi : self.ampleness(config)
        guard ampleness > 1 else { return 1 }
        let longest = bareStretches(between: limbPlaces, unit: config.fibonacciUnit).reduce(0) { max($0, $1.upperBound - $1.lowerBound) }
        return ampleness * max(longest / (13 * config.fibonacciUnit), 1)
    }

    /// Places for limbs that an enduring founder has gained since it began to slow down, one for every F(5) = 5 lengths.
    func furtherSites(_ config: SimConfig) -> Int {
        if isLeading { return Int(standingLength / (8 * config.fibonacciUnit)) }
        guard endures(config), let reach = config.founderReach else { return 0 }
        return Int(max(length - reach, 0) / (5 * config.fibonacciUnit))
    }
}

/// The founder's vessels widen as it goes on: the way along it never counts for more than its reach does. Otherwise all that it
/// bears further out would starve, and it would leave its body behind.
extension Organism {
    /// Share of the energy that arrives on its way along the mother to a limb, or back from there, see `SimConfig.transportDistance`.
    func arrival(at branch: Branch, along mother: Branch) -> Double {
        // Without a centre, a leading axis is not fed from its base, which will not last: it gathers and gives all along its length.
        // So what stands on it is no worse off far out than near the base.
        guard !mother.isLeading else { return 1 }
        return exp(-branch.attachS / (config.transportDistance * mother.ampleness(config)))
    }

    /// How far a tip is from the origin, as its supply feels it.
    func supplyDistance(of branch: Branch) -> Double {
        // Without a centre, each leading axis is a source, for its own tip as for what stands on it: it gathers all along its length, and
        // the way from its rear end, which will not last, is nobody's way.
        if config.succession != nil { return branch.isLeading ? 0 : branch.axisDistance + branch.standingLength }
        let ampleness = root.ampleness(config), whole = branch.pathDistanceAtBase + branch.length
        guard ampleness > 1 else { return whole }
        return whole - (branch.parent == nil ? branch.length : branch.founderDistance) * (1 - 1 / ampleness)
    }
}
