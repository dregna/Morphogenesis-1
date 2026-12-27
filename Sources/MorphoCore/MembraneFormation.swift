import Foundation
import simd

/// Two neighbouring branches between which a membrane could begin.
struct MembraneSite {
    let kind: Membrane.Kind
    let a: Branch, b: Branch
    /// Where on each branch it would begin.
    let startA: Double, startB: Double
    /// Closeness of descent, 1 for parent and child.
    let kinship: Double
    /// Nodes on both sides where its width is judged, and the gap there.
    let probeA: Node, probeB: Node
    let gap: Double
    /// See `Membrane.size`.
    let size: Double

    var scale: Double { min(a.scale, b.scale) }
    var bulk: Double { size / scale }
}

/// The factors of SPEC §09, all between 0 and 1.
struct MembraneScore {
    var proximity = 0.0
    var ancestry = 0.0
    /// How much the branches curl, which makes sheltered places.
    var curvature = 0.0
    /// Low tension to come: 1 where the branches run parallel, 0 where they part.
    var tension = 0.0
    /// Both grow at an equal pace. Between great limbs it is enough that both rest.
    var velocity = 0.0
    /// Young tissue, but no longer newborn. Great limbs stay young for longer.
    var age = 0.0
    var energy = 0.0
    /// How free of other tissue the place is.
    var space = 0.0

    /// The weighted mean, between 0 and 1.
    func total(_ config: SimConfig) -> Double {
        let parts = [(proximity, config.membraneProximityWeight), (ancestry, config.membraneAncestryWeight),
                     (curvature, config.membraneCurvatureWeight), (tension, config.membraneTensionWeight),
                     (velocity, config.membraneVelocityWeight), (age, config.membraneAgeWeight),
                     (energy, config.membraneEnergyWeight), (space, config.membraneSpaceWeight)]
        let weights = parts.reduce(0) { $0 + $1.1 }
        return weights > 0 ? parts.reduce(0) { $0 + $1.0 * $1.1 } / weights : 0
    }
}

extension Organism {
    /// Every branch looks for a partner once in this many turns of the economy.
    static let membraneCourtship = 16
    /// Seconds before a pair that lost its membrane may form another.
    private static let membraneRest = 120.0

    /// The widest gap that a membrane of this size spans.
    func membraneReach(_ size: Double) -> Double { config.membraneSpan * size }

    /// Lets the branches whose turn it is form membranes with their neighbours.
    private static let websPerFamily = 6
    func seekPartners(lot: Int) {
        guard config.membraneDensity > 0 else { return }
        let cycle = Self.membraneCourtship
        // The more there are for the size of the body, the choosier all become; stout limbs
        // less so, as most membranes are on twigs and none of their concern.
        let living = max(1, economy.pressure.living * Double(config.maxLiving))
        let crowd = config.membraneRestraint * Double(membranes.count) / living
        let turn = UInt64(economy.turns % cycle * Self.sheetLots + lot)
        for branch in branches where branch.identity >> 8 % UInt64(cycle * Self.sheetLots) == turn {
            guard membranes.count < config.maxMembranes else { return }
            if config.succession?.family != nil, let family = branch.family, Self.websPerFamily <= membranes.reduce(0, { $0 + (self.branch(id: $1.branchB)?.family == family ? 1 : 0) }) { continue }
            guard canCourt(branch) else { continue }
            var best: (site: MembraneSite, excess: Double)?
            for site in membraneSites(of: branch) where canCourt(site.a) && canCourt(site.b) {
                let tendency = (site.a.metabolism.membraneTendency + site.b.metabolism.membraneTendency) / 2
                let affinity = (site.a.membraneAffinity + site.b.membraneAffinity) / 2
                let excess = score(site).total(config) * tendency
                    - (config.membraneThreshold + crowd / site.bulk - config.membraneClustering * affinity)
                    + (site.kind == .frill ? config.membraneFrillBonus : 0)
                if excess > best?.excess ?? 0 { best = (site, excess) }
            }
            if let best { form(best.site, lot: lot) }
        }
    }

    /// Whether a branch is fit to start a membrane: well supplied, now and lately.
    private func canCourt(_ branch: Branch) -> Bool {
        isFlourishing(branch) && time >= branch.membraneRestUntil
    }

    /// The places where `branch` could join a relative, if it is not joined to it yet: its
    /// mother, a sibling's tip, or a relative that runs alongside.
    func membraneSites(of branch: Branch) -> [MembraneSite] {
        guard let mother = branch.mother, branch.bearsMembranes, branch.length > 2 * branch.scale else { return [] }
        var sites: [MembraneSite] = []
        func add(_ site: MembraneSite?) { if let site { sites.append(site) } }

        // In the crotch, judged where the child has emerged from its mother.
        let emergence = mother.surfaceRadius(at: branch.attachS)
            + membraneSize(mother, branch.attachS, branch, 0)
        add(site(.web, mother, branch.attachS, branch, 0, probe: emergence, kinship: 1))

        // Along a sibling's tip: the next one toward the mother's own tip.
        var next: Branch?
        for id in mother.children where id != branch.id {
            let other = self.branch(id: id)!
            if (other.attachS, other.id) > (branch.attachS, branch.id),
               next.map({ (other.attachS, other.id) < ($0.attachS, $0.id) }) ?? true { next = other }
        }
        if let next {
            let (a, b) = branch.id < next.id ? (branch, next) : (next, branch)
            let reach = 3 * membraneSize(a, a.membraneLimit, b, b.membraneLimit)
            add(site(.frill, a, max(0, a.membraneLimit - reach), b, max(0, b.membraneLimit - reach),
                     probe: 0.5 * reach, kinship: 0.75))
        }
        if let relative = companion(of: branch) {
            let (a, b) = branch.id < relative.branch.id ? (branch, relative.branch) : (relative.branch, branch)
            let (startA, startB) = a === branch ? (relative.own, relative.other) : (relative.other, relative.own)
            add(site(.web, a, startA, b, startB, probe: membraneSize(a, startA, b, startB), kinship: relative.kinship))
        }
        return sites
    }

    /// The nearest sibling, aunt, niece or cousin alongside the middle of `branch`, relative
    /// to what a membrane between them would span: a great limb looks past twigs.
    private func companion(of branch: Branch) -> (branch: Branch, own: Double, other: Double, kinship: Double)? {
        let own = 0.4 * branch.membraneLimit
        guard own > 0 else { return nil }
        let place = branch.sample(at: own)
        var entries: [SpatialHash.Entry] = []
        let reach = place.radius + 0.6 * membraneReach(hypot(branch.scale, place.radius))
        tissue.collect(around: place.position, reach: reach, into: &entries)
        var nearest: (gap: Double, branch: Branch, node: Int, kinship: Double)?
        for entry in entries where entry.radius > 0 && entry.branch != branch.id && entry.branch != branch.parent {
            let radius = min(Double(entry.radius), place.radius)
            let gap = (simd_distance(entry.position, place.position) - Double(entry.radius) - place.radius)
                / (branch.scale * branch.scale + radius * radius).squareRoot()
            if let nearest, (gap, entry.branch, entry.node) >= (nearest.gap, nearest.branch.id, nearest.node) { continue }
            let other = self.branch(id: entry.branch)!
            if let kinship = branch.kinship(with: other) { nearest = (gap, other, entry.node, kinship) }
        }
        return nearest.map { ($0.branch, own, Double($0.node) * $0.branch.spacing, $0.kinship) }
    }

    /// A site, if both branches can bear a membrane there that would not be too wide and has
    /// room for its first step.
    /// `probe` is the distance beyond the starts at which it is judged.
    private func site(_ kind: Membrane.Kind, _ a: Branch, _ startA: Double, _ b: Branch, _ startB: Double,
                      probe: Double, kinship: Double) -> MembraneSite? {
        guard a.bearsMembranes, b.bearsMembranes,
              startA + probe <= a.membraneLimit, startB + probe <= b.membraneLimit,
              !isWithering(a, at: startA), !isWithering(b, at: startB),
              !a.membranes.contains(where: b.membranes.contains) else { return nil }
        let size = membraneSize(a, startA, b, startB)
        let probeA = a.sample(at: startA + probe), probeB = b.sample(at: startB + probe)
        let gap = simd_distance(probeA.position, probeB.position) - probeA.radius - probeB.radius
        let limit = 0.9 * membraneReach(size)
        // In a crotch the branches still overlap at the start; elsewhere they must stand apart.
        let isCrotch = b.parent == a.id, start = membraneGap(a, startA, b, startB).width
        guard gap <= limit, isCrotch || (gap > 0 && start > 0 && start <= limit),
              extend(kind, size: size, a, from: startA, b, from: startB, length: 0, span: 0) != nil else { return nil }
        return MembraneSite(kind: kind, a: a, b: b, startA: startA, startB: startB, kinship: kinship,
                            probeA: probeA, probeB: probeB, gap: gap, size: size)
    }

    func score(_ site: MembraneSite) -> MembraneScore {
        let (a, b) = (site.a, site.b)
        var score = MembraneScore()
        score.proximity = 1 - max(0, site.gap) / membraneReach(site.size)
        score.ancestry = site.kinship
        func curl(_ branch: Branch, _ node: Node) -> Double {
            simd_length(branch.line.bend(at: node.s)) * hypot(branch.scale, node.radius) / config.maximumCurvature
        }
        score.curvature = min(1, (curl(a, site.probeA) + curl(b, site.probeB)) / 2)
        score.tension = max(0, simd_dot(site.probeA.frame.tangent, site.probeB.frame.tangent))
        let paces = (a.velocity / a.fullVelocity, b.velocity / b.fullVelocity)
        let pace = (paces.0 + paces.1) / 2
        score.velocity = (1 - (1 - pace) / site.bulk) * (1 - abs(paces.0 - paces.1))
        let age = max(a.parent == nil && !a.hasSuccession ? 0 : a.senescence(at: time), b.senescence(at: time))
        score.age = min(1, 30 * age) * max(0, 1 - 1.5 * age / site.bulk)
        score.energy = min(a.vigor, b.vigor) * min(1, (a.outlook + b.outlook) / 1.2)

        var entries: [SpatialHash.Entry] = []
        let middle = (site.probeA.position + site.probeB.position) / 2, clear = 1.5 * site.size
        tissue.collect(around: middle, reach: clear, into: &entries)
        // The largest obstacle counts, whatever the order. What is thinner than both branches
        // is less of one: a great web grows around twigs.
        let finer = min(site.probeA.radius, site.probeB.radius)
        var blocked = 0.0
        for entry in entries where entry.radius > 0 && entry.branch != a.id && entry.branch != b.id {
            let radius = Double(entry.radius)
            blocked = max(blocked, min(1, radius / finer)
                * (1 - max(0, simd_distance(entry.position, middle) - radius) / clear))
        }
        score.space = 1 - blocked
        return score
    }

    /// Begins a membrane as a mere line, which its two branches then feed.
    private func form(_ site: MembraneSite, lot: Int) {
        let (a, b) = (site.a, site.b)
        // By ancestry, and by how many such pairs these two have already been part of. The
        // lowest digits also say when in the turn it is tended, so that it is with this lot.
        let identity = RandomStream.identity(ofChild: a.membraneCount << 16 | b.membraneCount,
                                             of: a.identity ^ b.identity &* 0x9E37_79B9_7F4A_7C15)
        let seed = UInt32(truncatingIfNeeded: identity) / UInt32(Self.sheetLots) * UInt32(Self.sheetLots)
            + UInt32(lot)
        a.membraneCount += 1
        b.membraneCount += 1
        let id = addMembrane(site, seed: seed)
        economy.membranes.formed += 1
        events.record(.membrane, time: time, branch: b, magnitude: site.size,
                      at: (site.probeA.position + site.probeB.position) / 2, membrane: .init(id: id, change: .formed))
    }

    /// Neither branch forms another membrane for a while.
    func restFromMembranes(_ branch: Branch) {
        branch.membraneRestUntil = time + Self.membraneRest
    }
}

extension Branch {
    /// How closely this branch is related to a sibling, aunt, niece or cousin, 0 to 1.
    /// Nil for all others, its own children among them.
    fileprivate func kinship(with other: Branch) -> Double? {
        guard let mother, let theirs = other.mother, theirs !== self else { return nil }
        if mother === theirs { return 0.75 }
        if mother === theirs.mother || mother.mother === theirs { return 0.5 }
        if let grandmother = mother.mother, grandmother === theirs.mother { return 0.4 }
        return nil
    }

    /// An inherited inclination to form membranes, with mean 0 and deviation 1 over all
    /// families. It drifts slowly from mother to child, which is why membranes gather in
    /// some parts of the body and leave others open.
    static func membraneAffinity(identity: UInt64, mother: Branch?) -> Double {
        guard let mother else { return 0 }
        let heredity = 0.85
        let draw = Double(RandomStream.identity(ofChild: 0, of: ~identity) >> 11) * 0x1p-53
        return heredity * mother.membraneAffinity + sqrt(1 - heredity * heredity) * sqrt(12) * (draw - 0.5)
    }
}
