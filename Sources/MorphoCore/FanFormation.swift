import Foundation
import simd

/// A stretch of a limb from which a fan could flare.
struct FanSite {
    let branch: Branch
    var place = Fan.Place.side
    let root: Membrane.ArcRange
    /// See `Fan.azimuth`.
    var azimuth: Double
    /// Which way the whole sheet cups, +1 or −1.
    var cup = 1.0
    /// See `Fan.gauge`.
    let size: Double
    /// Radius of the limb where its size is taken, see `Fan.measuredAt`.
    let radius: Double
    /// By how much the limb turns along the root, in radians.
    let turning: Double
    /// Share of the way to full reach that is clear, 0 to 1.
    var clear = 1.0

    var middle: Double { (root.start + root.end) / 2 }
    var bulk: Double { size / branch.scale }
}

extension Organism {
    /// Fans on one limb at the same time.
    static let fansPerLimb = 3
    /// Seconds before a limb that lost a fan may form another.
    private static let fanRest = 120.0
    /// The most that a limb may turn along the root, in radians.
    private static let largestTurning = 2.2

    /// Lets the limbs whose turn it is form fans.
    private static let fansPerFamily = 4
    func seekFans(lot: Int) {
        guard config.membraneDensity > 0, config.fanDensity > 0 else { return }
        let cycle = Self.membraneCourtship
        // As with webs, the more there are, the choosier all become, and stout limbs less so.
        let living = max(1, economy.pressure.living * Double(config.maxLiving))
        let crowd = config.fanRestraint * Double(fans.count) / living
        let turn = UInt64(economy.turns % cycle * Self.sheetLots + lot)
        for branch in branches where branch.identity >> 8 % UInt64(cycle * Self.sheetLots) == turn {
            guard fans.count < config.maxFans else { return }
            guard branch.endsOpen && branch.isAtRest ? isFit(branch) : isFlourishing(branch),
                  config.succession?.family == nil || branch.family == nil || Self.fansPerFamily > fans.reduce(0, { $0 + (self.branch(id: $1.branch)?.family == branch.family ? 1 : 0) }),
                  time >= branch.fanRestUntil, branch.fans.count < Self.fansPerLimb else { continue }
            func excess(_ site: FanSite) -> Double {
                score(site).total(config) * branch.metabolism.membraneTendency * config.fanDensity
                    - (config.fanThreshold + crowd / site.bulk - config.membraneClustering * branch.membraneAffinity
                       - (site.place == .end ? config.fanEndBonus * min(1, 4 * branch.scale * branch.scale) : 0))
            }
            // Looking for room is dear, so only where it could be enough.
            var best: (site: FanSite, excess: Double)?
            for site in fanSites(on: branch) where excess(site) > max(0, best?.excess ?? 0) {
                let site = settled(site), excess = excess(site)
                // Around an end a sheet that is cut in two would show the bare limb between.
                if site.place == .end, site.clear < 0.6 { continue }
                if excess > best?.excess ?? 0 { best = (site, excess) }
            }
            if let best { form(best.site, lot: lot) }
        }
    }

    /// A limb that has run out needs less than one that still has growth of its own to feed.
    private func isFit(_ branch: Branch) -> Bool {
        branch.bearsMembranes && branch.vigor > 0.5
            && branch.energy > (Self.sheetReserve + 0.05) * branch.capacity(config)
    }

    /// The end of a limb that has run out in an open sweep, for a fan around its tip.
    private func endSite(on branch: Branch) -> FanSite? {
        guard branch.endsOpen, branch.isAtRest, branch.length == branch.closingLength else { return nil }
        let end = branch.length
        // Not into another fan, nor far into the limb.
        let first = max(0.3 * branch.length, branch.fans.reduce(0) { max($0, fan(id: $1)!.root.end) })
        var start = end, size = 0.0, place = end, turning = 0.0
        while place > first, turning < Self.largestTurning {
            place = max(first, place - branch.spacing)
            turning += simd_length(branch.line.bend(at: place)) * branch.spacing
            let there = fanSize(branch, radius: branch.surfaceRadius(at: place))
            // Limbs run out in fine tips. Further back, where one is much stouter, a far
            // greater sheet can begin, as long as that leaves it broad for its length.
            if end - place <= (there > 1.2 * size ? 1.75 : 1) * config.fanEndRoot * there {
                (start, size) = (place, there)
            }
        }
        guard end - start > 0.5 * config.fanEndRoot * size else { return nil }
        turning = 0
        var bend = SIMD2<Double>.zero
        for s in stride(from: start, to: end, by: branch.spacing) {
            bend += branch.line.bend(at: s)
            turning += simd_length(branch.line.bend(at: s)) * branch.spacing
        }
        // It spreads across the plane in which the limb sweeps.
        return FanSite(branch: branch, place: .end, root: .init(start: start, end: end), azimuth: atan2(bend.x, -bend.y),
                       size: size, radius: branch.surfaceRadius(at: start), turning: turning)
    }

    /// Where on its outer part a limb could bear a fan: at its end, or on the wide part of
    /// its closing spiral, and further back. Not yet asked is whether there is room.
    func fanSites(on branch: Branch) -> [FanSite] {
        guard branch.bearsMembranes else { return [] }
        var sites = endSite(on: branch).map { [$0] } ?? []
        guard branch.length > 5 * branch.scale else { return sites }
        // The last stretch of an open sweep is left to the fan around its end.
        let length = !branch.endsOpen ? branch.length
            : min(branch.length, branch.closingLength! - 1.75 * config.fanEndRoot * branch.scale)
        for place in [1, 0.85, 0.7, 0.55] {
            let end = place * (length - 0.5 * branch.scale)
            // First by the radius at its end, then by that in the middle.
            let guess = fanSize(branch, radius: branch.surfaceRadius(at: end))
            let radius = branch.surfaceRadius(at: max(0, end - config.fanRoot * guess / 2))
            let size = fanSize(branch, radius: radius)
            var start = end, turning = 0.0, bend = SIMD2<Double>.zero
            while start > max(0, end - config.fanRoot * size), turning < Self.largestTurning {
                start -= branch.spacing
                let cell = branch.line.bend(at: max(0, start))
                bend += cell
                turning += simd_length(cell) * branch.spacing
            }
            start = max(0, start)
            // It takes a stretch some way out, long enough to carry the sheet.
            guard start > 0.3 * branch.length, !isWithering(branch, at: start), end - start > 0.4 * config.fanRoot * size else { continue }
            let root = Membrane.ArcRange(start: start, end: end)
            guard branch.fans.allSatisfy({ id in
                let other = fan(id: id)!.root
                return other.end + size < start || end + size < other.start
            }) else { continue }
            let outside = simd_length(bend) > 0 ? atan2(-bend.y, -bend.x) : 0
            sites.append(FanSite(branch: branch, root: root, azimuth: outside, size: size, radius: radius, turning: turning))
        }
        return sites
    }

    /// The same site with the sheet turned to where it has most room, about the outside of the bend.
    func settled(_ site: FanSite) -> FanSite {
        var best = site
        best.clear = 0
        let preference = Double(site.branch.identity >> 32 & 1) * 2 - 1
        for turn in [0, 0.6, -0.6] {
            for cup in [preference, -preference] {
                // Hardly anything is left to gain, and looking for room is dear.
                if best.clear >= 0.97 { return best }
                var trial = site
                trial.azimuth += turn
                trial.cup = cup
                var clear = 0.0
                for u in site.place == .end ? [0.15, 0.4, 0.6, 0.85] : [0.1, 0.4, 0.7, 1] {
                    clear += clearway(from: trial.base(at: u),
                                      trial.course(at: u, reach: config.fanReach * site.size), site, stride: 1.2) / 4
                }
                // Only if it gains something by it.
                if clear > best.clear + 0.03 { (best, best.clear) = (trial, clear) }
            }
        }
        return best
    }

    /// The share of its full reach that is clear for a rib.
    private func clearway(from base: Fan.Base, _ course: Fan.Course, _ site: FanSite, stride: Double) -> Double {
        let full = config.fanReach * site.size
        var distance = base.radius, around = Surroundings()
        while distance < full {
            distance += stride * site.size
            let point = base.point(on: course, distance: distance)
            guard distance > base.radius else { continue }
            look(around: [point], within: 0.5 * site.size, size: site.size, except: nil, into: &around)
            let gap = room(about: [point], in: around, on: site.branch, distance: distance, radius: base.radius,
                           own: site.place.ownStretch(radius: base.radius, gauge: site.size), within: 0.5 * site.size)
            if gap < 0.5 * site.size { return max(0, distance - stride * site.size - base.radius) / full }
        }
        return 1
    }

    /// The eight factors of SPEC §09, as they apply to a single limb.
    func score(_ site: FanSite) -> MembraneScore {
        let branch = site.branch, bulk = site.bulk
        var score = MembraneScore()
        // To the limb's own end, where it opens out, instead of to a partner.
        score.proximity = min(1, max(0, 2 * site.middle / branch.length - 1) + 0.2)
        // Descent from the founder: the fewer generations, the closer.
        score.ancestry = pow(Golden.phi, -Double(branch.hasSuccession ? branch.rank : branch.generation) / 3)
        score.curvature = min(1, site.turning)
        // How little of its load the limb carries beyond this place.
        score.tension = 1 - min(1, pow(site.radius / max(branch.radius, site.radius), 2))
        // Growing at full pace, or at rest if it is stout or has run out for this.
        score.velocity = site.place == .end ? 1 : 1 - (1 - branch.velocity / branch.fullVelocity) / bulk
        let age = branch.senescence(at: time)
        score.age = (branch.forebear == nil ? 1 : min(1, 30 * age)) * max(0, 1 - 1.5 * age / bulk)
        score.energy = branch.vigor * min(1, branch.outlook / 0.6)
        score.space = site.clear
        return score
    }

    /// Begins a fan as a mere line on its limb.
    private func form(_ site: FanSite, lot: Int) {
        let branch = site.branch
        // By ancestry, and by how many fans the limb has had. As with webs, the lowest
        // digits say when in the turn it is tended.
        let identity = RandomStream.identity(ofChild: branch.fanCount, of: branch.identity ^ 0xD1B5_4A32_D192_ED03)
        guard let ribs = plan(site, identity: identity) else { return }
        let seed = UInt32(truncatingIfNeeded: identity) / UInt32(Self.sheetLots) * UInt32(Self.sheetLots) + UInt32(lot)
        branch.fanCount += 1
        let id = addFan(site, ribs: ribs, seed: seed)
        economy.fans.formed += 1
        events.record(.fan, time: time, branch: branch, magnitude: site.size,
                      at: branch.sample(at: site.middle).position, fan: .init(id: id, change: .formed))
    }

    /// Lays out the ribs, each by its own place on the limb, by chance and by the room around
    /// it. Nil if they could not spread without folding the sheet.
    private func plan(_ site: FanSite, identity: UInt64) -> [Fan.Rib]? {
        var random = RandomStream(seed: identity, label: "fan")
        let count = Fan.ribCount, full = config.fanReach * site.size
        // Some fans remain smaller than others, and each has lobes of its own.
        let isEnd = site.place == .end
        let extent = random.range(isEnd ? 0.75 : 0.6, 1), lobes = random.range(2, 4), phase = random.range(0, 2 * .pi)
        let folds = random.range(1.2, 2.4) * (isEnd ? 1.6 : 1), start = random.range(0, 2 * .pi)
        let bases = (0...2 * (count - 1)).map { site.base(at: Double($0) / Double(2 * (count - 1))) }
        var courses: [Fan.Course] = [], shares: [Double] = []
        for k in 0..<count {
            let u = Double(k) / Double(count - 1)
            var course = site.course(at: u, reach: full)
            // The middle one of an end goes straight on: both halves of the sheet meet there.
            course.lean += random.range(-0.05, 0.05) * (isEnd ? min(1, 2 * abs(2 * u - 1)) : 1)
            let wave = 0.4 * sin(2 * .pi * folds * u + start) + random.range(-0.1, 0.1)
            course.bend.y += wave * tightness(turning: 1, over: full)
            // Where it is not clear ahead, it looks above and below.
            var best = clearway(from: bases[2 * k], course, site, stride: 0.8)
            if best < 1 {
                let straight = course
                for lift in [0.3, -0.3] {
                    var other = straight
                    other.lift += lift
                    let clear = clearway(from: bases[2 * k], other, site, stride: 0.8)
                    if clear > best + 0.05 { (best, course) = (clear, other) }
                }
            }
            courses.append(course)
            let edge = site.edge(at: u)
            shares.append(extent * edge * (0.88 + 0.12 * cos(2 * .pi * lobes * u + phase)) * random.range(0.92, 1))
        }
        // Neighbours give way to each other, so that the sheet stays smooth.
        let lifts = courses.map(\.lift)
        for k in courses.indices {
            courses[k].lift = (lifts[max(0, k - 1)] + 2 * lifts[k] + lifts[min(count - 1, k + 1)]) / 4
        }
        var ribs = zip(courses, shares).map { Fan.Rib(course: $0, share: $1, bound: 0, opening: 0) }
        let shape = Fan(id: 0, site: site, ribs: ribs, seed: 0)
        let bounds = shape.bounds(bases)
        for k in ribs.indices {
            var opening = 0.0
            if k + 1 < count {
                let width = simd_distance(bases[2 * k].point(on: courses[k], distance: full),
                                          bases[2 * k + 2].point(on: courses[k + 1], distance: full))
                opening = max(0, (width - shape.spacing(after: k)) / full)
            }
            ribs[k] = Fan.Rib(course: courses[k], share: shares[k], bound: bounds[k], opening: opening)
        }
        // Most ribs must be able to come well out of the limb.
        guard ribs.filter({ $0.bound > 3 * site.size }).count > count / 2 else { return nil }
        // Around an end that goes above all for those in the middle, or the tip would stay bare.
        if isEnd, ribs[count / 2 - 1...count / 2 + 1].contains(where: { $0.bound <= 3 * site.size }) { return nil }
        return ribs
    }

    /// No other fan forms on this limb for a while.
    func restFromFans(_ branch: Branch) {
        branch.fanRestUntil = time + Self.fanRest
    }
}

/// How soon a golden spiral must open to turn by `turning` over a distance.
private func tightness(turning: Double, over distance: Double) -> Double {
    (exp(Golden.spiralB * turning) - 1) / distance
}

extension Fan.Place {
    /// See `Fan.arcLength(at:)`.
    func arcLength(at u: Double, along root: Membrane.ArcRange) -> Double {
        guard self == .end else { return min(root.start + u * root.length, root.end) }
        let back = 2 * u - 1
        return root.end - root.length * back * back
    }

    /// How far out on its ribs a fan passes over its own limb, whose radius at the root of
    /// the rib is `radius`. At an end, where that is thin, the limb widens beside the ribs.
    func ownStretch(radius: Double, gauge: Double) -> Double {
        4 * (self == .end ? max(radius, gauge) : radius)
    }
}

extension Fan {
    func ownStretch(radius: Double) -> Double { place.ownStretch(radius: radius, gauge: gauge) }
}

extension Branch {
    /// Whether this limb, about to close, runs out in an open sweep instead of a fiddlehead.
    /// Follows from its ancestry and from its inherited inclination to form sheets.
    func inclinesToOpen(_ config: SimConfig) -> Bool {
        guard config.membraneDensity > 0 else { return false }
        let chance = config.fanEnds * config.fanDensity * metabolism.membraneTendency * (1 + 0.3 * membraneAffinity)
            * min(1, pow(4 * scale, 4)) * (0.6 + scale)
        let draw = Double(RandomStream.identity(ofChild: 1, of: ~identity) >> 11) * 0x1p-53
        return draw < chance
    }
}

extension FanSite {
    func base(at u: Double) -> Fan.Base {
        Fan.Base(branch.sample(at: place.arcLength(at: u, along: root)), azimuth: azimuth)
    }

    /// The reach of a rib at `u` relative to the longest, before chance has its say.
    func edge(at u: Double) -> Double {
        if place == .end { return 1 - 0.35 * pow(2 * u - 1, 4) }
        // Shorter toward both ends, most at the base, so that the margin runs back to the limb.
        let near = min(1, u / 0.45), far = min(1, (1 - u) / 0.35)
        return (0.25 + 0.75 * near * (2 - near)) * (0.4 + 0.6 * far * (2 - far))
    }

    /// The course of a rib at `u` along the root before chance and surroundings have their
    /// say. Toward the base ribs lean outward and curl back; toward the limb's end they
    /// follow it. All cup to the same side, like a shell.
    ///
    /// Around an end the limb itself seems to widen: the first ribs leave close along either
    /// side of it and curl away from it, and the middle one goes straight on.
    func course(at u: Double, reach: Double) -> Fan.Course {
        if place == .end {
            let side = 1 - 2 * u, out = tightness(turning: 1.2 * abs(side), over: reach)
            let up = cup * tightness(turning: 0.5 + 0.4 * side * side, over: reach)
            return Fan.Course(lean: 0.75 * side, lift: 0, bend: SIMD2(side < 0 ? -out : out, up))
        }
        // Where the limb itself turns, less spread is needed.
        let spread = max(0.5, 1 - 0.22 * turning)
        let turn = 1.1 * spread * (1 - u) - 0.3 * spread * u
        let side = tightness(turning: abs(turn), over: reach)
        return Fan.Course(lean: 0.4 + 0.45 * spread * (1 - u), lift: 0,
                          bend: SIMD2(turn < 0 ? -side : side, cup * tightness(turning: 0.8, over: reach)))
    }
}

extension Fan {
    /// How far each rib can go with the sheet still spreading on either side of it: nowhere
    /// may it turn over, nor its ribs draw together. `bases` are at every half rib. As
    /// courses never change, this holds for good.
    func bounds(_ bases: [Base]) -> [Double] {
        let halves = bases.count - 1, stride = 0.5 * gauge
        let courses = (0...halves).map { course(at: Double($0) / Double(halves)) }
        /// How the sheet faces at each distance between two half ribs, as far as it does.
        var last = [SIMD3<Double>](repeating: .zero, count: halves)
        var limits = [Double](repeating: Self.furthest * gauge, count: halves)
        var before = zip(bases, courses).map { $0.point(on: $1, distance: 0) }
        // Around the tip the ribs begin close together.
        let least = (place == .end ? 0.1 : 0.4) * root.length / Double(halves)
        for step in 1...Int(Self.furthest / 0.5) {
            let distance = Double(step) * stride
            let now = zip(bases, courses).map { $0.point(on: $1, distance: distance) }
            let normals = (0..<halves).map { cell -> SIMD3<Double> in
                let ahead = now[cell + 1] - before[cell + 1] + now[cell] - before[cell]
                return simd_cross(now[cell + 1] - now[cell], ahead)
            }
            for cell in 0..<halves where limits[cell] >= distance {
                let normal = normals[cell], area = simd_length(normal)
                // Cells face much the same way as they did nearer the limb, and as their neighbours.
                var isSpread = area > 2 * stride * least
                if step > 1, simd_dot(normal, last[cell]) < 0.5 * area { isSpread = false }
                if cell > 0 {
                    let other = normals[cell - 1]
                    if simd_dot(normal, other) < 0.3 * area * simd_length(other) { isSpread = false }
                }
                if !isSpread { limits[cell] = distance - stride }
                last[cell] = normal / max(area, .leastNormalMagnitude)
            }
            before = now
        }
        return ribs.indices.map { k in
            limits[max(0, 2 * k - 2)..<min(halves, 2 * k + 2)].min()!
        }
    }
}
