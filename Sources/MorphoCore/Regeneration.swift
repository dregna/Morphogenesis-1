import Foundation
import simd

extension Organism {
    /// Most places on one branch that bear or have borne a limb. Beyond this, new centres
    /// open only from the scars of old ones, which keeps a branch's history bounded.
    private static let siteLimit = 12

    /// Where less than this share of the budget of living limbs is left, tissue does not wait for a better outlook. Lives with the usual settings are
    /// never that bare once their yolk is used up.
    private static let bare = 0.02

    /// Lets vigorous mature tissue open new growth centres, wherever there are energy and
    /// room at present. These are not milestone births and leave the parent's clock alone.
    func regenerate(for duration: Double) {
        let headroom = min(max(2 * (1 - economy.pressure.living), 0), 1)
        // Where what has grown stays, a full body in which nothing leads would never have room again.
        guard headroom > 0 || hasToMakeRoom else { return }
        // Growing tips hold resting buds back, as they do in plants. Where few are left,
        // buds awaken sooner.
        let release = 1 / (0.12 + 4 * economy.pressure.tips)
        // The outlook is of all that surrounds a limb. The last ones would wait for ever for that to change, as nothing else is left that could change it.
        // `openCentre` still wants a good place.
        let need = max(1 - economy.pressure.living / Self.bare, 0)
        // A leading axis does not wait either. It is always fresh ground that it has come to, and what is not begun at once has no time
        // left to become stout. One that has resigned bears no heirs, but is clothed in limbs until it goes.
        var heirs = needOfHeirs
        for branch in branches where branch.isLiving {
            if branch.canBearHeir(heirs), branch.energy > 0.5 * branch.capacity(config) {
                // The line must go on, whatever the outlook and however old the axis.
                if economy.random.unit() < duration / 30 {
                    openCentre(on: branch, isHeir: true)
                    heirs = needOfHeirs
                }
                continue
            }
            let isMature = branch.isAtRest || branch.milestoneCount > 3
            // Where the tip lies is no matter: `openCentre` looks for a place with room.
            guard isMature, !branch.isCollapsing, !branch.hasResigned || branch.isLeading, branch.state != .senescent,
                  branch.vigor > 0.6, branch.senescence(at: time) < (branch.isLeading ? 1 : 0.7),
                  economy.random.unit() < branch.metabolism.regenerationRate * duration * headroom * release * branch.readiness(config)
                    * max(min(max((branch.outlook - 0.25) / 0.35, 0), 1), need, branch.isLeading ? 1 : 0) else { continue }
            if !hasFullFamily(branch) { openCentre(on: branch) }
        }
    }

    /// From where on a leading axis, or another limb of such a life, may bear: not where all will wither before long.
    private func oldestPlace(on branch: Branch, forHeir isHeir: Bool, isLastHope: Bool, childScale: Double, _ succession: Succession) -> Double {
        // Where nothing leads, any place that still stands will do.
        if isLastHope { return min(max(branch.rear, 0) + 1, 0.9 * branch.length) }
        let notice = isHeir ? succession.notice : succession.notice(of: childScale)
        var place = branch.place(laidDownAt: time - succession.span + 1.5 * notice)
        // An heir that is needed takes the best place there is.
        if isHeir { place = min(place, 0.6 * (branch.closingStart ?? branch.length)) }
        return max(place, branch.rear, 0.1 * branch.length)
    }

    func openCentre(on branch: Branch, isHeir: Bool = false) {
        let own = config.expressed(by: branch.genome)
        let childScale = isHeir ? own.heirScale(ofParent: branch.scale) : own.childScale(ofParent: branch.scale)
        let cost = config.initialEnergy * childScale
        guard branch.energy > cost else { return }
        let isLastHope = isHeir && soundLeaders == 0
        let oldest = config.succession.map { oldestPlace(on: branch, forHeir: isHeir, isLastHope: isLastHope, childScale: childScale, $0) }
        if let oldest, oldest > 0.9 * branch.length { return }
        // Nor is a place taken again where the tissue has withered or soon will, and what has withered counts no more.
        let vacant = branch.taper.supports.filter { $0.child == nil && $0.attachS >= oldest ?? 0 }.map(\.attachS)
        let sites = branch.taper.supports.reduce(0) { $0 + ($1.attachS >= branch.rear ? 1 : 0) }
        let mayAddSite = sites < Self.siteLimit + branch.furtherSites(config)
        guard mayAddSite || !vacant.isEmpty else { return }

        var best: (s: Double, azimuth: Double, value: Double)?
        // An enduring founder leaves its older limbs behind. What it bears besides goes to where it is bare, so that it does not end as a pole.
        let isAxis = branch.endures(config) || branch.isLeading
        let borne = isAxis ? branch.limbPlaces : []
        let bare = isAxis ? branch.bareStretches(between: borne, unit: config.fibonacciUnit).compactMap { stretch in
            oldest.map { $0 + 1 < stretch.upperBound ? max($0, stretch.lowerBound)...stretch.upperBound : nil } ?? stretch
        } : []
        var entries: [SpatialHash.Entry] = []
        for _ in 0..<(bare.isEmpty ? 6 : 16) {
            let place = economy.random.unit(), azimuth = economy.random.range(0, 2 * .pi)
            let s = !mayAddSite ? vacant[Int(place * Double(vacant.count))]
                : bare.isEmpty ? max(branch.length * (0.1 + 0.85 * place), oldest ?? 0) : Branch.place(at: place, in: bare)
            if isHeir, !isLastHope, s > branch.closingStart ?? .infinity { continue }
            let base = branch.sample(at: s)
            let away = cos(azimuth) * base.frame.normal + sin(azimuth) * base.frame.binormal
            let outside = base.position + away * (base.radius + 3 * childScale)
            let availability = economy.environment.availability(at: outside, time: time)
            let value = availability * borne.reduce(1) { min($0, abs($1 - s) / branch.length) }
            guard availability > (isHeir ? 0.05 : 0.3), value > best?.value ?? 0 else { continue }
            tissue.collect(around: outside, reach: (isHeir ? 0.5 : 1.5) * childScale, into: &entries)
            if entries.allSatisfy({ $0.radius <= 0 }) { best = (s, azimuth, value) }
        }
        guard let best else { return }

        let origin = branch.bear(nextID, ordinal: Branch.regenerationOrdinal + branch.regenerationCount,
                                 at: best.s, azimuth: best.azimuth,
                                 sense: branch.regenerationCount % 2 == 0 ? -branch.windingSense : branch.windingSense,
                                 lean: 1.2, isHeir: isHeir, time: time, exactTime: time, config: config)
        branch.regenerationCount += 1
        let child = emerge(origin)
        if branch.state == .dormant {
            branch.state = .mature
            events.record(.awakening, time: time, branch: branch)
        }
        markChanged([branch])
        events.record(.regeneration, time: time, branch: child)
        events.record(.lineage, time: time, branch: child)
    }
}
