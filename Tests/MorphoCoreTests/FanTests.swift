import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct FanTests {
    /// As in `MembraneTests`, with fans.
    private static let small: SimConfig = {
        var config = MembraneTests.small
        config.fanDensity = 1
        return config
    }()

    private static func grown(seconds: Double, seed: UInt64 = 1, _ config: SimConfig = small) -> Organism {
        let organism = Organism(seed: seed, config: config)
        organism.advance(ticks: Int((seconds / config.timeStep).rounded()))
        return organism
    }

    /// The end of each rib, and the limb's centreline at its root.
    private static func ends(_ fan: Fan, on branch: Branch) -> [(root: SIMD3<Double>, tip: SIMD3<Double>)] {
        fan.ribs.indices.map { k in
            let u = Double(k) / Double(fan.ribs.count - 1)
            return (fan.point(along: u, out: 0, on: branch), fan.point(along: u, out: 1, on: branch))
        }
    }

    // MARK: A long life, watched step by step

    /// Everything a fan must keep to from one step to the next.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func fansKeepToTheirLawsThroughoutALongLife(seed: UInt64) {
        let organism = Organism(seed: seed, config: Self.small), config = organism.config
        var violations: [String: Int] = [:], seen: [String: Int] = [:]
        func check(_ holds: Bool, _ what: @autoclosure () -> String) {
            if !holds { violations[what(), default: 0] += 1 }
        }
        var known: [Int: Fan] = [:], reported: [Int: Fan] = [:], largestID = 0, wasLoose: Set<Int> = []
        var former: Set<BranchID> = []
        let turn = Double(config.economyInterval) * config.timeStep

        for _ in 0..<20_000 {
            let revision = organism.revision
            organism.step()
            let changed = Set(organism.changedFans(since: revision))
            guard organism.tick % 4 == 3 else {
                check(changed.isEmpty && organism.fans.count == known.count, "they change only on their steps")
                continue
            }
            check(organism.fans.count <= config.maxFans, "bounded count")
            check(zip(organism.fans, organism.fans.dropFirst()).allSatisfy { $0.id < $1.id }, "ID order")
            var present: [Int: Fan] = [:]
            for f in organism.fans {
                present[f.id] = f
                guard let limb = organism.branch(id: f.branch) else {
                    check(false, "the limb exists")
                    continue
                }
                check(limb.fans.contains(f.id) && limb.fans.count <= Organism.fansPerLimb, "the limb knows of it")
                check(f.root.start > 0 && f.root.start < f.root.end && f.root.end < limb.length, "the root is on the limb")
                check([f.perforation, f.ruffle, f.vitality, f.tear, f.tension / 2, f.nourishment]
                        .allSatisfy { $0 >= 0 && $0 <= 1 }, "attributes are bounded")
                check(f.thickness >= 0 && f.thickness <= config.membraneThickness * f.size, "thickness is bounded")
                check(f.size >= f.gauge && f.gauge >= f.scale && f.size < 20, "size is bounded")
                check(f.handles.count <= (Fan.ribCount + 1) / 2 * Fan.ballsPerRib, "bounded obstacles")
                let tissue = f.substance(f.ribs.map(\.reach), vitality: f.vitality, config: config)
                check(f.energy >= 0 && f.energy >= tissue * (1 - 1e-9), "what is alive is paid for")
                check(f.ribs.allSatisfy { $0.reach >= 0 && $0.reach <= min($0.bound, config.fanReach * f.size) + 1e-9 },
                      "ribs keep within their bounds")

                check(zip(f.ribs, f.ribs.dropFirst()).allSatisfy { abs($0.reach - $1.reach) <= Fan.lead * f.gauge + 1e-9 },
                      "neighbouring ribs keep together")

                guard let before = known[f.id] else {
                    check(f.id > largestID, "IDs are never reused")
                    largestID = max(largestID, f.id)
                    check(f.reach == 0 && f.vitality == 0 && f.thickness == 0 && f.age == 0, "they begin from nothing")
                    check(changed.contains(f.id), "formation is reported")
                    if !former.insert(f.branch).inserted { seen["formed again", default: 0] += 1 }
                    reported[f.id] = f
                    seen["formed", default: 0] += 1
                    continue
                }
                guard f.age > before.age else {
                    check(f == before, "they change only in their turn")
                    continue
                }
                check(f.size >= before.size && f.size - before.size < 0.05 * f.size, "size only rises, gradually")
                check(f.root == before.root && f.azimuth == before.azimuth && f.ribs.map(\.course) == before.ribs.map(\.course),
                      "what is laid stays")
                var steps: [Double] = []
                for (now, then) in zip(f.ribs, before.ribs) {
                    let step = now.reach - then.reach
                    check(step >= 0 && step <= config.fanGrowth * limb.fullVelocity * turn * Double(Organism.fanRhythm) + 1e-9, "ribs grow at a finite pace")
                    steps.append(step)
                    if now.isStalled { check(step == 0, "a stalled rib stays") }
                    if now.isStalled, now.reach > 0 { seen["stalled", default: 0] += 1 }
                    if step > 0, then.isStalled { seen["resumed", default: 0] += 1 }
                }
                if steps.max()! > 0 {
                    check(changed.contains(f.id), "growth is reported in its step")
                    check(before.tension < 1.2 && limb.bearsMembranes, "only fit fans grow")
                    if steps.max()! > 1.5 * steps.min()! { seen["uneven", default: 0] += 1 }
                }
                check(abs(f.vitality - before.vitality) <= turn / min(config.membraneFade, 40) + 1e-9, "vitality is gradual")
                check(abs(f.thickness - before.thickness) < 0.08 * config.membraneThickness * f.size, "thickness is gradual")
                check(abs(f.perforation - before.perforation) < 0.05 && abs(f.ruffle - before.ruffle) < 0.05,
                      "openings and folds are gradual")
                check(f.tear - before.tear <= turn / 15 + 1e-9, "tears open gradually")
                if !limb.bearsMembranes {
                    if wasLoose.contains(f.id) {
                        check(f.vitality <= before.vitality - turn / (config.membraneFade * f.slowness) + 1e-9,
                              "it fades without delay")
                    }
                    wasLoose.insert(f.id)
                    seen["orphaned", default: 0] += 1
                }
                if changed.contains(f.id) { reported[f.id] = f }
                let last = reported[f.id]!
                for (now, then) in [(f.tension, last.tension), (f.perforation, last.perforation), (f.ruffle, last.ruffle),
                                    (f.vitality, last.vitality), (f.tear, last.tear)] {
                    check(abs(now - then) <= 0.05 + 1e-6, "gradual change is reported past its threshold")
                }
                check(f.size - last.size <= 0.03 * last.size + 1e-6, "growth in size is reported")
                check(abs(f.thickness - last.thickness) <= max(0.03 * last.thickness, 0.001 * f.size) + 1e-6,
                      "change in thickness is reported")

                if f.perforation > 0.35 { seen["perforated", default: 0] += 1 }
                if f.thickness > 0.6 * config.membraneThickness * f.size { seen["thickened", default: 0] += 1 }
                if f.ruffle > 0.3 { seen["ruffled", default: 0] += 1 }
                if f.tear > before.tear { seen["tearing", default: 0] += 1 }
                if f.tear < before.tear { seen["healed", default: 0] += 1 }
                if f.vitality < before.vitality { seen["fading", default: 0] += 1 }
                if f.vitality > before.vitality, f.age > 200 { seen["recovering", default: 0] += 1 }
            }
            for (id, last) in known where present[id] == nil {
                seen["lost", default: 0] += 1
                check(last.vitality <= turn / config.membraneFade + 1e-9, "none is removed while visible")
                check(last.thickness <= 0.05 * config.membraneThickness * last.size, "nor while it has any thickness")
                check(organism.revision > revision, "loss raises the revision")
                check(organism.branch(id: last.branch) != nil, "fans go before their limbs")
                reported[id] = nil
            }
            known = present
        }
        #expect(violations == [:])
        for what in ["formed", "formed again", "stalled", "resumed", "uneven", "orphaned", "perforated", "thickened",
                     "ruffled", "tearing", "healed", "fading", "recovering", "lost"] {
            #expect(seen[what, default: 0] > 0, "\(what)")
        }
        #expect(organism.economy.fans.formed == organism.economy.fans.lost + organism.fans.count)
        #expect(organism.veil.count == organism.membranes.reduce(0) { $0 + $1.handles.count }
                    + organism.fans.reduce(0) { $0 + $1.handles.count })
        #expect(organism.stats.fans == organism.fans.count)
    }

    // MARK: Form

    @Test func pointsRunFromTheLimbToTheMargin() throws {
        var checked = 0
        for seed in 1...3 as ClosedRange<UInt64> {
            let organism = Self.grown(seconds: 700, seed: seed)
            for f in organism.fans where f.reach > f.size {
                checked += 1
                let limb = organism.branch(id: f.branch)!
                for step in 0...60 {
                    let u = Double(step) / 60, s = min(f.root.start + u * f.root.length, f.root.end)
                    // The very place on the centreline.
                    #expect(f.point(along: u, out: 0, on: limb) == limb.sample(at: s).position)
                    // The margin lies no further out than the ribs on either side.
                    let k = min(Int(u * 12), 11), sides = [f.ribs[k].reach, f.ribs[k + 1].reach]
                    #expect(f.reach(at: u) >= sides.min()! - 1e-9 && f.reach(at: u) <= sides.max()! + 1e-9)
                    let tip = f.point(along: u, out: 1, on: limb)
                    #expect(simd_distance(tip, limb.sample(at: s).position) <= f.reach(at: u) + 1e-9)
                    // Smooth both ways: no jump over a thousandth of the way.
                    let beside = f.point(along: u + 1e-3, out: 1, on: limb), below = f.point(along: u, out: 0.999, on: limb)
                    #expect(simd_distance(tip, beside) < 0.05 * f.reach && simd_distance(tip, below) < 0.0011 * f.reach)
                }
                for (k, rib) in f.ribs.enumerated() {
                    #expect(f.reach(at: Double(k) / 12) == rib.reach)
                }
                // Outside its range it stays at the edge.
                #expect(f.point(along: -1, out: 2, on: limb) == f.point(along: 0, out: 1, on: limb))
            }
        }
        #expect(checked > 30, "\(checked)")
    }

    /// The course of a rib is a golden spiral: its curvature is 1/(b·s) at arc length s from the pole.
    @Test func ribsFollowGoldenSpirals() {
        let node = Node(position: SIMD3(1, 2, 3), frame: Frame(tangent: SIMD3(1, 1, 0), normal: SIMD3(0, 0, 1)), s: 0,
                        radius: 1, birth: 0)
        let base = Fan.Base(node, azimuth: 0.7)
        for bend in [SIMD2(0.2, 0.1), SIMD2(-0.05, 0.3), SIMD2(1e-9, 0), SIMD2(0, 0)] {
            let course = Fan.Course(lean: 0.8, lift: 0.2, bend: bend), h = 1e-3
            for distance in [0.5, 2, 9] {
                let (a, b, c) = (base.point(on: course, distance: distance - h), base.point(on: course, distance: distance),
                                 base.point(on: course, distance: distance + h))
                #expect(abs(simd_distance(a, c) / (2 * h) - 1) < 1e-5)
                let curvature = simd_length(a + c - 2 * b) / (h * h), tightness = simd_length(bend)
                let lawful = tightness / (Golden.spiralB * (1 + tightness * distance))
                #expect(abs(curvature - lawful) < 1e-4 * (1 + lawful), "\(curvature) \(lawful)")
            }
            let start = (base.point(on: course, distance: 1e-6) - base.position) / 1e-6
            #expect(abs(simd_dot(start, base.along) - cos(0.8) * cos(0.2)) < 1e-4)
        }
    }

    /// Ribs keep apart, and no part of a sheet passes through another.
    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func sheetsDoNotPassThroughThemselves(seed: UInt64) {
        let organism = Organism(seed: seed, config: Self.small)
        var seen: Set<Int> = [], crossed: Set<Int> = [], folded: Set<Int> = []
        for _ in 0..<8 {
            organism.advance(ticks: 2000)
            for f in organism.fans where f.reach > 2 * f.size {
                seen.insert(f.id)
                let limb = organism.branch(id: f.branch)!, columns = 36, rows = 10
                let grid = (0...columns).map { i in
                    (0...rows).map { f.point(along: Double(i) / Double(columns), out: Double($0) / Double(rows), on: limb) }
                }
                if Self.crossesItself(grid) { crossed.insert(f.id) }
                // Where it faces never turns over from one cell to the next.
                func normal(_ i: Int, _ j: Int) -> SIMD3<Double> {
                    simd_cross(grid[i + 1][j] - grid[i][j], grid[i][j + 1] - grid[i][j])
                }
                for i in 1..<columns {
                    for j in 0..<rows where simd_dot(normal(i, j), normal(i - 1, j)) < 0 { folded.insert(f.id) }
                }
            }
        }
        #expect(seen.count > 40, "\(seen.count)")
        #expect(crossed == [])
        #expect(folded == [])
    }

    /// Ribs that lean toward each other are stopped before they meet. Those of real fans
    /// mostly spread, so that this is seldom put to the test in life.
    @Test func convergingRibsAreBoundedBeforeTheyMeet() throws {
        let organism = Self.grown(seconds: 60)
        let limb = organism.root, radius = limb.surfaceRadius(at: 0.3 * limb.length)
        let root = Membrane.ArcRange(start: 0.2 * limb.length, end: 0.2 * limb.length + 5 * radius)
        try #require(root.end < limb.length)
        let site = FanSite(branch: limb, root: root, azimuth: 0, size: radius, radius: radius, turning: 0)
        func fan(from first: Double, to last: Double, reach: Double) -> Fan {
            let ribs = (0..<Fan.ribCount).map { k -> Fan.Rib in
                let lean = first + (last - first) * Double(k) / Double(Fan.ribCount - 1)
                var rib = Fan.Rib(course: .init(lean: lean, lift: 0, bend: .zero), share: 1, bound: 0, opening: 0)
                rib.reach = reach
                return rib
            }
            return Fan(id: 0, site: site, ribs: ribs, seed: 0)
        }
        func crosses(_ fan: Fan) -> Bool {
            Self.crossesItself((0...36).map { i in
                (0...20).map { fan.point(along: Double(i) / 36, out: Double($0) / 20, on: limb) }
            })
        }
        func bounds(_ fan: Fan) -> [Double] {
            let halves = 2 * (Fan.ribCount - 1)
            return fan.bounds((0...halves).map { fan.base(at: Double($0) / Double(halves), on: limb) })
        }
        let furthest = Fan.furthest * radius
        let limits = bounds(fan(from: 1, to: 2.2, reach: 0)), least = limits.min()!
        #expect(limits.max()! < furthest)
        #expect(least > 0)
        #expect(crosses(fan(from: 1, to: 2.2, reach: furthest)))
        #expect(!crosses(fan(from: 1, to: 2.2, reach: limits.max()!)))
        // Those that spread go all the way.
        #expect(bounds(fan(from: 2, to: 1, reach: 0)).allSatisfy { $0 == furthest })
    }

    /// Whether any edge of a grid of points passes through a triangle that it does not touch.
    private static func crossesItself(_ grid: [[SIMD3<Double>]]) -> Bool {
        struct Triangle { var a, b, c, low, high: SIMD3<Double>; var i, j: Int }
        var triangles: [Triangle] = []
        for i in 0..<grid.count - 1 {
            for j in 0..<grid[0].count - 1 {
                for (a, b, c) in [(grid[i][j], grid[i + 1][j], grid[i][j + 1]),
                                  (grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1])] {
                    triangles.append(.init(a: a, b: b, c: c, low: simd_min(a, simd_min(b, c)), high: simd_max(a, simd_max(b, c)),
                                           i: i, j: j))
                }
            }
        }
        for t in triangles {
            let u = t.b - t.a, v = t.c - t.a, n = simd_cross(u, v)
            for other in triangles where abs(other.i - t.i) > 1 || abs(other.j - t.j) > 1 {
                if any(other.low .> t.high) || any(other.high .< t.low) { continue }
                for (p, q) in [(other.a, other.b), (other.b, other.c), (other.c, other.a)] {
                    let from = simd_dot(n, p - t.a), to = simd_dot(n, q - t.a)
                    guard from * to < 0 else { continue }
                    let hit = p + (q - p) * (from / (from - to)) - t.a, square = simd_length_squared(n)
                    let x = simd_dot(simd_cross(hit, v), n) / square, y = simd_dot(simd_cross(u, hit), n) / square
                    if x > 1e-6, y > 1e-6, x + y < 1 - 1e-6 { return true }
                }
            }
        }
        return false
    }

    /// The root lies on the outer side of the bend, and the sheet widens from it.
    @Test func fansOpenOnTheOutsideOfTheBend() {
        var outward = 0.0, count = 0.0, widened = 0, outside = 0
        var forms: Set<[Int]> = []
        for seed in 1...4 as ClosedRange<UInt64> {
            let organism = Self.grown(seconds: 1000, seed: seed)
            for f in organism.fans where f.reach > 3 * f.size {
                let limb = organism.branch(id: f.branch)!
                var bend = SIMD2<Double>.zero
                for step in 0...20 { bend += limb.line.bend(at: f.root.start + f.root.length * Double(step) / 20) }
                outward -= simd_dot(simd_normalize(bend), SIMD2(cos(f.azimuth), sin(f.azimuth)))
                count += 1
                // And so it lies in space: away from where the limb bends to.
                let middle = f.point(along: 0.5, out: 0, on: limb)
                let inward = (f.point(along: 0, out: 0, on: limb) + f.point(along: 1, out: 0, on: limb)) / 2 - middle
                if simd_dot(f.point(along: 0.5, out: 1, on: limb) - middle, inward) < 0 { outside += 1 }
                if f.margin > 1.3 * f.root.length { widened += 1 }
                forms.insert(f.ribs.map { Int(20 * $0.reach / f.reach) })
            }
        }
        #expect(count > 20, "\(count)")
        #expect(outward / count > 0.8, "\(outward / count)")
        #expect(Double(outside) > 0.9 * count, "\(outside) of \(count)")
        #expect(Double(widened) > 0.8 * count, "\(widened) of \(count)")
        // No two alike.
        #expect(Double(forms.count) == count)
    }

    // MARK: Space

    /// Ribs only ever advance to places that are clear of limbs.
    @Test(arguments: [1, 2] as [UInt64])
    func newGroundIsClear(seed: UInt64) {
        let organism = Organism(seed: seed, config: Self.small)
        var known: [Int: Fan] = [:], advanced = 0, trespassed = 0
        while organism.tick < 9000 {
            organism.step()
            guard organism.tick % 4 == 3 else { continue }
            for f in organism.fans {
                if let before = known[f.id], f.age > before.age {
                    let limb = organism.branch(id: f.branch)!
                    for k in f.ribs.indices where f.ribs[k].reach > before.ribs[k].reach {
                        let u = Double(k) / 12, tip = f.point(along: u, out: 1, on: limb)
                        guard f.ribs[k].reach > 1.05 * limb.surfaceRadius(at: f.root.start + u * f.root.length) else { continue }
                        advanced += 1
                        for ball in organism.tissue.query(tip, reach: 0)
                        where ball.branch != f.branch && Double(ball.radius) > organism.config.fanIndifference * f.gauge {
                            trespassed += 1
                        }
                    }
                }
                known[f.id] = f
            }
        }
        #expect(advanced > 5000, "\(advanced)")
        #expect(trespassed == 0)
    }

    /// A wall in front of a growing fan stops the ribs that meet it, but not for ever.
    @Test func obstaclesStopRibsUntilTheyAreGone() throws {
        func grownPast(_ wall: Bool) throws -> (reaches: [Double], later: [Double], place: Double) {
            // Fed throughout, so that hunger does not stop it.
            var config = Self.small
            config.yolk = 1e6
            func isYoung(_ fan: Fan) -> Bool {
                let rib = fan.ribs[6]
                return rib.bound > 4 * fan.gauge && rib.reach < 1.2 * fan.gauge && fan.vitality > 0.1 && rib.share > 0.6
            }
            // The first fan at this stage, the same each time.
            let organism = Self.grown(seconds: 60, config)
            while !organism.fans.contains(where: isYoung) {
                try #require(organism.time < 160)
                organism.advance(ticks: 16)
            }
            let fan = try #require(organism.fans.first(where: isYoung))
            let limb = organism.branch(id: fan.branch)!, distance = 2.5 * fan.gauge
            // A thick ball that belongs to another limb: near its root a fan passes over its own.
            let other = try #require(organism.branches.first { $0.isLiving && $0.id != limb.id })
            let place = fan.base(at: 0.5, on: limb).point(on: fan.course(at: 0.5), distance: distance)
            var handle: SpatialHash.Handle?
            if wall { handle = organism.tissue.insert(position: place, radius: 0.5 * fan.gauge, branch: other.id, node: 0) }
            organism.advance(ticks: 700)
            let now = try #require(organism.fan(id: fan.id)).ribs.map(\.reach)
            if let handle { organism.tissue.remove(handle) }
            organism.advance(ticks: 700)
            return (now, organism.fan(id: fan.id)?.ribs.map(\.reach) ?? now, distance)
        }
        let free = try grownPast(false), blocked = try grownPast(true)
        #expect(free.reaches[6] > free.place)
        #expect(blocked.reaches[6] < 0.8 * blocked.place)
        // It resumes once the way is clear.
        #expect(blocked.later[6] > blocked.reaches[6])
    }

    @Test func tipsFeelFansButNotTheirOwn() {
        func steering(_ change: (Organism, Branch) -> Void) -> SIMD2<Double> {
            var config = SimConfig.standard
            config.membraneDensity = 0
            let organism = Organism(seed: 1, config: config)
            organism.advance(ticks: 200)
            let root = organism.root, tip = root.sample(at: root.length)
            let ahead = tip.position + 0.8 * tip.frame.tangent + 0.3 * tip.frame.normal
            _ = organism.veil.insert(position: ahead, radius: 0.4, branch: -7, node: 0)
            change(organism, root)
            var buffer: [SpatialHash.Entry] = []
            root.sense(organism.tissue, veil: organism.veil, config: organism.config, buffer: &buffer)
            return root.steering
        }
        let free = steering { organism, _ in organism.veil = SpatialHash() }
        #expect(steering { _, _ in }.x < free.x - 0.01)
        #expect(steering { _, root in root.fans = [7] } == free)
        // A web with the same number is another thing.
        #expect(steering { _, root in root.membranes = [7] }.x < free.x - 0.01)
    }

    /// What a save leaves out must follow from what it holds.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func theVeilFollowsFromTheFans(seed: UInt64) {
        func life(rebuilding: Bool) -> UInt64 {
            let organism = Organism(seed: seed, config: Self.small)
            for _ in 0..<6 {
                organism.advance(ticks: 1100)
                guard rebuilding else { continue }
                let before = organism.veil.query(.zero, reach: 1000)
                #expect(before.contains { $0.branch < 0 })
                organism.veil = SpatialHash()
                for index in organism.fans.indices {
                    var fan = organism.fans[index]
                    (fan.handles, fan.placed) = ([], [])
                    organism.hang(&fan, on: organism.branch(id: fan.branch)!)
                    organism.fans[index] = fan
                }
                for index in organism.membranes.indices {
                    var membrane = organism.membranes[index]
                    (membrane.handles, membrane.hungAt) = ([], 0)
                    organism.hang(&membrane, organism.branch(id: membrane.branchA)!, organism.branch(id: membrane.branchB)!)
                    organism.membranes[index] = membrane
                }
                let isSame = organism.veil.query(.zero, reach: 1000) == before
                #expect(isSame)
            }
            organism.advance(ticks: 2000)
            return organism.stateDigest()
        }
        #expect(life(rebuilding: true) == life(rebuilding: false))
    }

    // MARK: Formation

    /// Pooled over seeds and time, as single ones vary widely.
    @Test func greatLimbsBearGreatFans() {
        typealias Sample = (great: Int, limbs: Int, bearing: Int, furthest: Double)
        let samples = UnsafeMutableBufferPointer<Sample>.allocate(capacity: 16)
        samples.initialize(repeating: (0, 0, 0, 0))
        defer { samples.deallocate() }
        // Each life on a thread of its own.
        DispatchQueue.concurrentPerform(iterations: 4) { index in
            let organism = Self.grown(seconds: 800, seed: UInt64(index + 1), .standard)
            for round in 0..<4 {
                organism.advance(ticks: 2000)
                let main = organism.branches.filter { $0.isLiving && $0.generation <= 3 }
                var sample: Sample = (0, main.count, main.filter { !$0.fans.isEmpty }.count, 0)
                for f in organism.fans where f.vitality > 0.2 {
                    let limb = organism.branch(id: f.branch)!
                    let radius = limb.surfaceRadius(at: (f.root.start + f.root.end) / 2)
                    let ends = Self.ends(f, on: limb)
                    let reach = ends.map { simd_distance($0.root, $0.tip) }.max()! / radius
                    let width = ends.flatMap { a in ends.map { simd_distance(a.tip, $0.tip) } }.max()! / radius
                    guard limb.generation <= 3, radius > 0.8, reach >= 3, width >= 3 else { continue }
                    sample.great += 1
                    sample.furthest = max(sample.furthest, reach * radius)
                }
                samples[4 * index + round] = sample
            }
        }
        let great = samples.reduce(0) { $0 + $1.great }, limbs = samples.reduce(0) { $0 + $1.limbs }
        let bearing = samples.reduce(0) { $0 + $1.bearing }, furthest = samples.map(\.furthest).max()!
        let mean = Double(great) / Double(samples.count), share = Double(bearing) / Double(limbs)
        #expect(mean > 5 && mean < 20, "\(mean)")
        #expect(furthest > 15, "\(furthest)")
        // And most limbs go without.
        #expect(share > 0.05 && share < 0.35, "\(share)")
    }

    /// Whatever forms takes its first step in its first turn, unless its limb has just run out.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func everyFanGrowsFromItsFirstTurn(seed: UInt64) {
        let organism = Organism(seed: seed, config: Self.small)
        var idle: Set<Int> = [], barred: Set<Int> = [], newborn: [Fan] = [], starved = 0
        while organism.tick < 12_000 {
            organism.step()
            for f in organism.fans where f.age > 0 && f.reach == 0 { idle.insert(f.id) }
            for f in newborn where organism.fan(id: f.id) == nil {
                let isPoor = organism.branch(id: f.branch).map {
                    $0.energy < (Organism.sheetReserve + 0.01) * $0.capacity(organism.config)
                } ?? true
                if isPoor { starved += 1 } else { barred.insert(f.id) }
            }
            newborn = organism.fans.filter { $0.reach == 0 }
        }
        #expect(organism.economy.fans.formed > 30)
        #expect(idle == [])
        #expect(barred == [])
        #expect(starved < 5, "\(starved)")
    }

    @Test func theCountIsBoundedAndEitherDensityPreventsThem() {
        var config = Self.small
        config.maxFans = 4
        let few = Self.grown(seconds: 300, config)
        #expect(few.fans.count <= 4 && few.economy.fans.formed >= 4)
        config = Self.small
        config.fanDensity = 0
        let none = Self.grown(seconds: 300, config)
        #expect(none.economy.fans.formed == 0 && none.economy.membranes.formed > 0)
        config = Self.small
        config.membraneDensity = 0
        let bare = Self.grown(seconds: 300, config)
        #expect(bare.economy.fans.formed == 0 && bare.veil.count == 0)
        #expect(Self.grown(seconds: 150, .referenceLaw).fans.isEmpty)
    }

    @Test func everyFactorTellsPlacesApartAndFamiliesDiffer() {
        let factors: [KeyPath<MembraneScore, Double>] = [
            \.proximity, \.ancestry, \.curvature, \.tension, \.velocity, \.age, \.energy, \.space,
        ]
        var values = [[Double]](repeating: [], count: factors.count)
        var inclined = (sum: 0.0, count: 0.0), all = (sum: 0.0, count: 0.0)
        for seed in 1...4 as ClosedRange<UInt64> {
            let organism = Self.grown(seconds: 900, seed: seed)
            for site in organism.branches.flatMap({ organism.fanSites(on: $0) }) {
                let score = organism.score(organism.settled(site))
                for (k, factor) in factors.enumerated() { values[k].append(score[keyPath: factor]) }
                all = (all.sum + site.branch.membraneAffinity, all.count + 1)
            }
            for f in organism.fans {
                inclined = (inclined.sum + organism.branch(id: f.branch)!.membraneAffinity, inclined.count + 1)
            }
        }
        for (factor, values) in zip(factors, values) {
            #expect(values.allSatisfy { $0 >= 0 && $0 <= 1 }, "\(factor)")
            #expect(values.max()! - values.min()! > 0.3, "\(factor)")
        }
        // An inherited inclination, whose deviation is 1.
        #expect(inclined.sum / inclined.count > all.sum / all.count + 0.3)
    }

    @Test func theGenomeInclinesToFans() {
        func formed(_ value: Double) -> Int {
            var config = Self.small, genome = Genome()
            config.mutationIntensity = 0
            genome[.membraneFormation] = value
            let organism = Organism(seed: 1, config: config, founder: genome)
            organism.advance(ticks: 1800)
            return organism.economy.fans.formed
        }
        let (more, usual, less) = (formed(1.3), formed(1), formed(0.7))
        #expect(more > usual && usual > less, "\(more), \(usual), \(less)")
    }

    // MARK: Economy

    @Test func limbsPayForFansAndGetBackNoMoreThanTheyGave() {
        let organism = Organism(seed: 2, config: Self.small)
        func stores() -> Double { organism.branches.reduce(0) { $0 + $1.energy } }
        var largestError = 0.0, overdrawn = 0
        for _ in 0..<12_000 {
            let before = stores(), accounts = organism.economy.fans
            let isTheirs = (organism.tick + 1) % 4 == 3
            let energies = isTheirs ? organism.branches.map { ($0, $0.energy) } : []
            organism.step()
            let now = organism.economy.fans
            let held = organism.fans.reduce(0) { $0 + $1.energy }
            largestError = max(largestError, abs(held + now.burned + now.returned + now.shed - now.paid))
            guard isTheirs else {
                #expect(now == accounts)
                continue
            }
            // Nothing else moves energy in or out of stores on these steps; births only share it.
            largestError = max(largestError, abs(before - stores() - (now.paid - accounts.paid)
                                                 + (now.returned - accounts.returned)))
            for (branch, energy) in energies where !branch.fans.isEmpty && branch.energy < energy
                && branch.children.last.map({ organism.branch(id: $0)!.bornAt < organism.time - 0.1 }) ?? true {
                // What a vigour of 0.6 takes, at which a branch still grows at full pace.
                if branch.energy < 0.6 * Branch.comfort * branch.capacity(organism.config) { overdrawn += 1 }
            }
        }
        #expect(largestError < 1e-6)
        #expect(overdrawn == 0)
        let total = organism.economy.fans
        #expect(total.paid > 5 && total.burned > 1 && total.returned > 0.1)
        #expect(total.returned + total.shed < total.paid / 2)
    }

    // MARK: Loss

    @Test func fansFadeOnceTheirLimbLetsGoAndLaterOnesDiffer() throws {
        let organism = Self.grown(seconds: 500)
        let fan = try #require(organism.fans.first { $0.vitality > 0.9 && $0.branch != 0 })
        let limb = organism.branch(id: fan.branch)!
        limb.isCollapsing = true
        var last = fan, steps = 0
        while let now = organism.fan(id: fan.id) {
            #expect(now.ribs.map(\.reach) == last.ribs.map(\.reach))
            #expect(now.vitality <= last.vitality && last.vitality - now.vitality < 0.05)
            last = now
            steps += 1
            organism.step()
            try #require(steps < 2000)
        }
        #expect(steps > 250 && last.vitality < 0.05)
        #expect(!limb.fans.contains(fan.id) && limb.fanRestUntil > organism.time)
        let event = organism.events.recent.last { $0.fan?.id == fan.id }
        #expect(event?.fan?.change == .lost && event?.kind == .fan && event?.branch == limb.id)

        // Fans that follow one another on a limb do not repeat a form.
        var forms: [BranchID: Set<[Double]>] = [:], ids: Set<Int> = []
        for _ in 0..<60 {
            organism.advance(ticks: 200)
            for f in organism.fans where ids.insert(f.id).inserted { forms[f.branch, default: []].insert(f.ribs.map(\.share)) }
        }
        #expect(forms.values.contains { $0.count > 1 })
        #expect(forms.values.reduce(0) { $0 + $1.count } == ids.count)
    }

    /// The safeguard: it never comes to this in life.
    @Test func fansGoWithARetiringLimb() throws {
        let organism = Self.grown(seconds: 700)
        let twig = try #require(organism.branches.first { !$0.fans.isEmpty && $0.children.isEmpty })
        let gone = twig.fans, others = organism.fans.map(\.id).filter { !gone.contains($0) }
        organism.die(twig)
        twig.mother!.children.removeAll { $0 == twig.id }
        organism.retire([twig])
        #expect(organism.fans.map(\.id) == others)
        #expect(!organism.veil.query(.zero, reach: 1000).contains { gone.contains(-$0.branch) })
        organism.advance(ticks: 100)
    }

    @Test func formationTearingAndLossAreEvents() throws {
        let organism = Organism(seed: 1, config: Self.small)
        var changes: Set<BioEvent.MembraneChange.Change> = [], ids: Set<String> = [], count = 0
        for _ in 0..<40 {
            organism.advance(ticks: 400)
            for event in organism.events.recent where event.kind == .fan && ids.insert(event.id).inserted {
                changes.insert(try #require(event.fan).change)
                #expect(event.id.hasPrefix("FAN-") && event.magnitude > 0 && event.membrane == nil)
                count += 1
            }
        }
        #expect(changes == Set(BioEvent.MembraneChange.Change.allCases))
        #expect(count == organism.events.count(of: .fan))
        #expect(organism.events.recent.allSatisfy { ($0.fan != nil) == ($0.kind == .fan) })
        let last = try #require(organism.events.recent.last { $0.kind == .fan })
        #expect(try JSONDecoder().decode(BioEvent.self, from: JSONEncoder().encode(last)) == last)
    }

    // MARK: State

    @Test func theSameLifeHoweverTheStepsAreBatched() {
        func digest(_ batch: Int) -> UInt64 {
            let organism = Organism(seed: 6, config: Self.small)
            while organism.tick < 9000 {
                organism.advance(ticks: min(batch, 9000 - organism.tick))
                // Looking makes no difference.
                _ = organism.changedFans(since: 0)
                _ = organism.fans.last.map { $0.point(along: 0.4, out: 1, on: organism.branch(id: $0.branch)!) }
            }
            #expect(organism.economy.fans.formed > 20)
            return organism.stateDigest()
        }
        let whole = digest(9000)
        #expect(digest(1) == whole)
        #expect(digest(37) == whole)
    }

    /// With fans switched off, limbs and webs live exactly as they did before there were
    /// fans. The numbers were taken at commit 5aa07a9 with this very function; as they rest
    /// on the system's `exp` and `log`, another processor or system may need its own.
    @Test func websAreUnchangedWithoutFans() {
        func life(_ seed: UInt64) -> UInt64 {
            var config = Self.small
            config.fanDensity = 0
            let organism = Organism(seed: seed, config: config)
            organism.advance(ticks: 6000)
            var digest = StateDigest()
            organism.branches.forEach { $0.digest(into: &digest, tissue: organism.tissue) }
            organism.membranes.forEach { $0.digest(into: &digest) }
            organism.economy.membranes.digest(into: &digest)
            organism.economy.environment.digest(into: &digest)
            organism.economy.random.digest(into: &digest)
            return digest.value
        }
        #expect(life(1) == 0x5b5f_7a38_76ee_d607)
        #expect(life(2) == 0x1df8_e2e8_4094_e1d1)
    }

    @Test func theDigestCoversFans() throws {
        let organism = Self.grown(seconds: 700)
        let original = organism.stateDigest(), index = organism.fans.count / 2
        try #require(organism.fans.count > 5)
        func isNoticed(_ change: (inout Fan) -> Void) -> Bool {
            let kept = organism.fans[index]
            defer { organism.fans[index] = kept }
            change(&organism.fans[index])
            return organism.stateDigest() != original
        }
        let fields: [(String, WritableKeyPath<Fan, Double>)] = [
            ("tension", \.tension), ("thickness", \.thickness), ("perforation", \.perforation), ("ruffle", \.ruffle),
            ("age", \.age), ("vitality", \.vitality), ("tear", \.tear), ("energy", \.energy), ("size", \.size),
            ("restMargin", \.restMargin), ("margin", \.margin), ("nourishment", \.nourishment), ("reach", \.ribs[7].reach),
        ]
        for (name, field) in fields { #expect(isNoticed { $0[keyPath: field] += 1e-9 }, "\(name)") }
        #expect(isNoticed { $0.isTorn.toggle() })
        #expect(isNoticed { $0.ribs[3].isStalled.toggle() })
        // What only observers use is left out.
        #expect(!isNoticed { $0.revision += 1 })
        #expect(!isNoticed { $0.reported[0] += 1 })

        let limb = organism.root
        limb.fanCount += 1
        #expect(organism.stateDigest() != original)
        limb.fanCount -= 1
        limb.fanRestUntil += 1
        #expect(organism.stateDigest() != original)
        limb.fanRestUntil -= 1
        #expect(organism.stateDigest() == original)
        organism.economy.fans.shed += 1
        #expect(organism.stateDigest() != original)
    }

    @Test func fansSurviveCoding() throws {
        let fans = Self.grown(seconds: 700).fans
        #expect(fans.count > 5)
        for var fan in fans {
            let copy = try JSONDecoder().decode(Fan.self, from: JSONEncoder().encode(fan))
            // Observers' notes, and what `hang` puts back.
            (fan.handles, fan.placed, fan.reported) = ([], [], .zero)
            #expect(copy == fan)
        }
    }
}
