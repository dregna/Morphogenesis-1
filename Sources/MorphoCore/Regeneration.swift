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
        guard headroom > 0 else { return }
        // Growing tips hold resting buds back, as they do in plants. Where few are left,
        // buds awaken sooner.
        let release = 1 / (0.12 + 4 * economy.pressure.tips)
        // The outlook is of all that surrounds a limb. The last ones would wait for ever for that to change, as nothing else is left that could change it.
        // `openCentre` still wants a good place.
        let need = max(1 - economy.pressure.living / Self.bare, 0)
        for branch in branches where branch.isLiving {
            let isMature = branch.isAtRest || branch.milestoneCount > 3
            // Where the tip lies is no matter: `openCentre` looks for a place with room.
            guard isMature, !branch.isCollapsing, branch.state != .senescent,
                  branch.vigor > 0.6, branch.senescence(at: time) < 0.7,
                  economy.random.unit() < branch.metabolism.regenerationRate * duration * headroom * release * branch.readiness(config)
                    * max(min(max((branch.outlook - 0.25) / 0.35, 0), 1), need) else { continue }
            openCentre(on: branch)
        }
    }

    private func openCentre(on branch: Branch) {
        let childScale = config.expressed(by: branch.genome).childScale(ofParent: branch.scale)
        let cost = config.initialEnergy * childScale
        guard branch.energy > cost else { return }
        let vacant = branch.taper.supports.filter { $0.child == nil }.map(\.attachS)
        let mayAddSite = branch.taper.supports.count < Self.siteLimit + branch.furtherSites(config)
        guard mayAddSite || !vacant.isEmpty else { return }

        var best: (s: Double, azimuth: Double, value: Double)?
        // An enduring founder leaves its older limbs behind. What it bears besides goes to where it is bare, so that it does not end as a pole.
        let borne = branch.endures(config) ? branch.limbPlaces : []
        let bare = branch.endures(config) ? branch.bareStretches(between: borne, unit: config.fibonacciUnit) : []
        var entries: [SpatialHash.Entry] = []
        for _ in 0..<(bare.isEmpty ? 6 : 16) {
            let place = economy.random.unit(), azimuth = economy.random.range(0, 2 * .pi)
            let s = !mayAddSite ? vacant[Int(place * Double(vacant.count))]
                : bare.isEmpty ? branch.length * (0.1 + 0.85 * place) : Branch.place(at: place, in: bare)
            let base = branch.sample(at: s)
            let away = cos(azimuth) * base.frame.normal + sin(azimuth) * base.frame.binormal
            let outside = base.position + away * (base.radius + 3 * childScale)
            let availability = economy.environment.availability(at: outside, time: time)
            let value = availability * borne.reduce(1) { min($0, abs($1 - s) / branch.length) }
            guard availability > 0.3, value > best?.value ?? 0 else { continue }
            tissue.collect(around: outside, reach: 1.5 * childScale, into: &entries)
            if entries.allSatisfy({ $0.radius <= 0 }) { best = (s, azimuth, value) }
        }
        guard let best else { return }

        let origin = branch.bear(nextID, ordinal: Branch.regenerationOrdinal + branch.regenerationCount,
                                 at: best.s, azimuth: best.azimuth,
                                 sense: branch.regenerationCount % 2 == 0 ? -branch.windingSense : branch.windingSense,
                                 lean: 1.2, time: time, exactTime: time, config: config)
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
