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

    /// The bend by which an enduring founder turns back before it leaves the water that feeds the organism, in the frame of its
    /// tip. It goes on around its own body, in place of away from it, and so the body keeps its extent however long it gets.
    func homeward(from tip: Node, _ config: SimConfig) -> SIMD2<Double> {
        let distance = simd_length(tip.position), x = min(max((distance / Environment.reach - 0.35) / 0.25, 0), 1)
        guard x > 0, endures(config) else { return .zero }
        // Wide enough for all its later girth.
        let home = -tip.position / distance, inward = simd_dot(home, tip.frame.tangent)
        // Until it goes along the edge, a little inward.
        let bend = x * x * (3 - 2 * x) * min(max(1 - inward / 0.3, 0), 1) / (2 * max(config.matureRadius, 1))
        return bend * SIMD2(simd_dot(home, tip.frame.normal), simd_dot(home, tip.frame.binormal))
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

    /// Places for limbs that an enduring founder has gained since it began to slow down, one for every F(7) = 13 lengths.
    func furtherSites(_ config: SimConfig) -> Int {
        guard endures(config), let reach = config.founderReach else { return 0 }
        return Int(max(length - reach, 0) / (13 * config.fibonacciUnit))
    }
}

/// The founder's vessels widen as it goes on: the way along it never counts for more than its reach does. Otherwise all that it
/// bears further out would starve, and it would leave its body behind.
extension Organism {
    /// See `SimConfig.transportDistance`.
    func transportDistance(along mother: Branch) -> Double { config.transportDistance * mother.ampleness(config) }

    /// How far a tip is from the origin, as its supply feels it.
    func supplyDistance(of branch: Branch) -> Double {
        let ampleness = root.ampleness(config), whole = branch.pathDistanceAtBase + branch.length
        guard ampleness > 1 else { return whole }
        return whole - (branch.parent == nil ? branch.length : branch.founderDistance) * (1 - 1 / ampleness)
    }
}
