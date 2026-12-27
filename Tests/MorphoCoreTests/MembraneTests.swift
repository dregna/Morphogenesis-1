import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct MembraneTests {
    /// As in `BiologyTests`: past its yolk after some 190 s. Without fans, which `FanTests`
    /// looks at: they have their own steps and accounts, and share the veil.
    static let small = small(.standard)
    /// The same without a centre, where sheets spread by other settings.
    static let smallEndless = small(.brokenEndless)
    /// And where what has grown stays. Sheets last there for as long as what bears them.
    static let smallAbiding = small(.endless)

    private static func small(_ base: SimConfig) -> SimConfig {
        var config = base
        config.yolk = 170
        config.environmentSupply = 4
        config.maxLiving = 1200
        config.maxActiveTips = 300
        config.maxRetained = 2400
        config.fanDensity = 0
        return config
    }

    private static func grown(seconds: Double, seed: UInt64 = 1, _ config: SimConfig = small) -> Organism {
        let organism = Organism(seed: seed, config: config)
        organism.advance(ticks: Int((seconds / config.timeStep).rounded()))
        return organism
    }

    /// The first 2400 s of four lives, grown once for all tests that look at them now and then.
    private struct Life {
        var curls = Curls(), sides = Sides(), clusters = Clusters(), great = GreatWebs(), mature = Mature()
        var firstSteps = FirstSteps()
        /// Of the state after 620 s.
        var digest: UInt64 = 0

        init(seed: UInt64) {
            let organism = Organism(seed: seed, config: MembraneTests.small)
            while organism.tick < 24_000 {
                if organism.tick < 12_000 {
                    organism.step()
                    firstSteps.look(at: organism)
                    if organism.tick == 6200 { digest = organism.stateDigest() }
                } else {
                    // To the next of the looks, some of which come every 480 ticks and others every 1000.
                    organism.advance(ticks: min(480 - organism.tick % 480, 1000 - organism.tick % 1000))
                }
                let tick = organism.tick
                if tick % 480 == 0 { sides.look(at: organism) }
                guard tick % 1000 == 0 else { continue }
                if tick <= 12_000 { curls.look(at: organism) }
                if tick >= 7000, tick <= 14_000 { clusters.look(at: organism) }
                if tick >= 12_000, tick <= 22_000, tick % 2000 == 0 { great.look(at: organism) }
                if tick == 14_000 { mature.look(at: organism) }
            }
        }
    }

    private static let lives = Shared { await parallel(4) { Life(seed: UInt64($0 + 1)) } }

    // MARK: A long life, watched step by step

    /// Everything a membrane must keep to from one step to the next.
    @Test(arguments: [(1, false, false), (2, false, false), (1, true, false), (1, true, true)] as [(UInt64, Bool, Bool)])
    func membranesKeepToTheirLawsThroughoutALongLife(seed: UInt64, isEndless: Bool, abides: Bool) {
        let organism = Organism(seed: seed, config: abides ? Self.smallAbiding : isEndless ? Self.smallEndless : Self.small), config = organism.config
        // Webs that spread faster than limbs grow follow those that have grown ahead of them.
        let haste = max(1, config.membraneGrowth)
        var violations: [String: Int] = [:]
        func check(_ holds: Bool, _ what: @autoclosure () -> String) {
            if !holds { violations[what(), default: 0] += 1 }
        }
        var known: [Int: Membrane] = [:], reported: [Int: Membrane] = [:]
        var seen: [String: Int] = [:]
        var largestID = 0, wasLoose: Set<Int> = []
        let turn = Double(config.economyInterval) * config.timeStep

        for _ in 0..<20_000 {
            let revision = organism.revision
            organism.step()
            // Membranes only change on their own steps.
            let isTheirs = organism.tick % 4 == 2
            let changed = Set(organism.changedMembranes(since: revision))
            if !isTheirs {
                check(changed.isEmpty && organism.membranes.count == known.count, "they change only on their steps")
                continue
            }
            check(organism.membranes.count <= config.maxMembranes, "bounded count")
            check(zip(organism.membranes, organism.membranes.dropFirst()).allSatisfy { $0.id < $1.id }, "ID order")
            var present: [Int: Membrane] = [:]
            for m in organism.membranes {
                present[m.id] = m
                guard let a = organism.branch(id: m.branchA), let b = organism.branch(id: m.branchB) else {
                    check(false, "both branches exist")
                    continue
                }
                check(a.membranes.contains(m.id) && b.membranes.contains(m.id), "the branches know of it")
                for (range, branch) in [(m.rangeA, a), (m.rangeB, b)] {
                    check(range.start >= 0 && range.start <= range.end && range.end <= branch.length, "ranges are valid")
                }
                let shares = [m.perforation, m.ruffle, m.vitality, m.tear, m.tension / 2, m.nourishment]
                check(shares.allSatisfy { $0 >= 0 && $0 <= 1 }, "attributes are bounded")
                check(m.thickness >= 0 && m.thickness <= config.membraneThickness * m.size, "thickness is bounded")
                check(m.size >= m.scale && m.size < 20, "size is bounded")
                check(m.energy >= 0 && m.energy.isFinite, "energy is bounded")
                let tissue = m.substance(length: m.rangeA.length, width: m.restWidth, vitality: m.vitality, config: config)
                check(m.energy >= tissue * (1 - 1e-9), "what is alive is paid for")

                guard let before = known[m.id] else {
                    check(m.id > largestID, "IDs are never reused")
                    largestID = max(largestID, m.id)
                    check(m.rangeA.length == 0 && m.vitality == 0 && m.thickness == 0, "they begin from nothing")
                    check(changed.contains(m.id), "formation is reported")
                    reported[m.id] = m
                    seen["formed \(m.kind)", default: 0] += 1
                    continue
                }
                check(m.age >= before.age, "age only rises")
                check(m.size >= before.size && m.size - before.size < 0.05 * m.size, "size only rises, gradually")
                check(m.rangeA.start == before.rangeA.start && m.rangeB.start == before.rangeB.start, "starts stay")
                for (now, then, branch) in [(m.rangeA, before.rangeA, a), (m.rangeB, before.rangeB, b)] {
                    check(now.end >= then.end && now.end - then.end <= haste * branch.fullVelocity * turn + 1e-9,
                          "ends advance at a finite pace, in lives with a centre no faster than tips")
                    if now.end > then.end, let closing = branch.closingStart, now.end > closing {
                        let radius = 1 / simd_length(branch.line.bend(at: now.end))
                        check(radius >= config.membraneCurl * m.size * (1 - 1e-9), "they stop where spirals grow tight")
                        seen["grown into a spiral", default: 0] += 1
                    }
                }
                check(abs(m.vitality - before.vitality) <= turn / min(config.membraneFade, 40) + 1e-9, "vitality is gradual")
                check(abs(m.thickness - before.thickness) < 0.08 * config.membraneThickness * m.size, "thickness is gradual")
                check(abs(m.perforation - before.perforation) < 0.05 && abs(m.ruffle - before.ruffle) < 0.05,
                      "openings and folds are gradual")
                check(m.tear - before.tear <= turn / 15 + 1e-9, "tears open gradually")
                if m.rangeA != before.rangeA || m.rangeB != before.rangeB {
                    check(changed.contains(m.id), "growth is reported in its step")
                    check(membraneGap(a, m.rangeA.end, b, m.rangeB.end).width <= 0
                            || membraneAdvance(a, m.rangeA.end, b, m.rangeB.end) > 0, "both sides go forward")
                }
                if changed.contains(m.id) { reported[m.id] = m }
                let last = reported[m.id]!
                for (now, then) in [(m.tension, last.tension), (m.perforation, last.perforation), (m.ruffle, last.ruffle),
                                    (m.vitality, last.vitality), (m.tear, last.tear)] {
                    check(abs(now - then) <= 0.05 + 1e-6, "gradual change is reported past its threshold")
                }

                check(m.rangeA.length < Double(m.handles.count + 1) * Membrane.ballSpacing * m.size + 1e-9,
                      "obstacles all along it")
                // In units of length. The thickness of a sheet that hardly has any is no matter.
                check(m.size - last.size <= 0.03 * last.size + 1e-6, "growth in size is reported")
                check(abs(m.thickness - last.thickness) <= max(0.03 * last.thickness, 0.001 * m.size) + 1e-6,
                      "change in thickness is reported")
                if !(a.bearsMembranes && b.bearsMembranes) {
                    let fade = config.membraneFade * m.bulk.squareRoot()
                    // Each is tended on every fourth of these steps.
                    if m.age > before.age, wasLoose.contains(m.id) {
                        check(m.vitality <= before.vitality - turn / fade + 1e-9, "it fades without delay")
                        check(m.restWidth <= before.restWidth, "nor does it widen")
                    }
                    if m.age > before.age { wasLoose.insert(m.id) }
                }

                // The biggest gap anywhere along it. A dead limb's own withdrawal does not count.
                if m.id % 7 == organism.tick / 4 % 7, a.decay == 0, b.decay == 0 {
                    for u in stride(from: 0, through: 1, by: 0.25) {
                        let (sA, sB) = m.places(at: u)
                        let width = membraneGap(a, sA, b, sB).width
                        check(width <= organism.membraneReach(m.size) * 1.02, "never wider than the limit")
                    }
                }
                if m.perforation > 0.3 { seen["perforated", default: 0] += 1 }
                if m.thickness > 0.6 * config.membraneThickness * m.size { seen["thickened", default: 0] += 1 }
                if m.tear < before.tear { seen["healed", default: 0] += 1 }
                if m.tear > before.tear { seen["tearing", default: 0] += 1 }
                if m.vitality < before.vitality { seen["fading", default: 0] += 1 }
                if m.vitality > before.vitality, before.age > 200 { seen["recovering", default: 0] += 1 }
            }
            for (id, last) in known where present[id] == nil {
                seen["lost", default: 0] += 1
                check(last.vitality <= turn / config.membraneFade + 1e-9, "none is removed while visible")
                check(last.thickness <= 0.05 * config.membraneThickness * last.size, "nor while it has any thickness")
                check(organism.revision > revision, "loss raises the revision")
                // The safeguard has had nothing to do.
                check(organism.branch(id: last.branchA) != nil && organism.branch(id: last.branchB) != nil,
                      "membranes go before their branches")
                reported[id] = nil
            }
            known = present
        }
        #expect(violations == [:])
        for what in ["formed web", "formed frill", "perforated", "thickened", "tearing", "healed", "fading",
                     "recovering", "lost", "grown into a spiral"] where !abides || what != "thickened" {
            #expect(seen[what, default: 0] > 0, "\(what)")
        }
        #expect(seen["lost"]! > (abides ? 10 : 50))
        #expect(organism.economy.membranes.formed == organism.economy.membranes.lost + organism.membranes.count)
        #expect(organism.veil.count == organism.membranes.reduce(0) { $0 + $1.handles.count })
    }

    // MARK: Attachment

    @Test func edgesLieOnTheirBranches() {
        var kinds: Set<Membrane.Kind> = [], crotches = 0
        for seed in 1...3 as ClosedRange<UInt64> {
            let organism = Self.grown(seconds: 180, seed: seed)
            for m in organism.membranes {
                kinds.insert(m.kind)
                let a = organism.branch(id: m.branchA)!, b = organism.branch(id: m.branchB)!
                let start = m.places(at: 0), end = m.places(at: 1)
                #expect(start == (m.rangeA.start, m.rangeB.start) && end == (m.rangeA.end, m.rangeB.end))
                for u in [0, 0.3, 0.7, 1] {
                    let (sA, sB) = m.places(at: u)
                    // The very place asked for: `sample` clamps to the branch.
                    #expect(a.sample(at: sA).s == sA && b.sample(at: sB).s == sB)
                }
                if b.parent == a.id {
                    crotches += 1
                    #expect(m.kind == .web && m.rangeA.start == b.attachS && m.rangeB.start == 0)
                    #expect(simd_distance(a.sample(at: start.a).position, b.sample(at: start.b).position) < 1e-9)
                }
                // Its presence for other tips lies midway between its sides.
                for (k, handle) in m.handles.enumerated() {
                    let s = Double(k + 1) * Membrane.ballSpacing * m.size
                    let middle = (a.sample(at: m.rangeA.start + s).position + b.sample(at: m.rangeB.start + s).position) / 2
                    let found = organism.veil.query(middle, reach: 1e-3).contains { $0.branch == m.id && $0.node == k }
                    #expect(found && abs(organism.veil.radius(of: handle) - m.ballRadius) < 1e-6)
                }
            }
        }
        #expect(kinds == [.web, .frill] && crotches > 10)
    }

    /// Followed along the part that lies in closing spirals, a sheet keeps to one side of
    /// itself: its two edges both go forward, and it never turns over.
    @Test(arguments: [1, 2, 3, 4])
    func sheetsDoNotFoldInCurls(seed: Int) async {
        let curls = await Self.lives.value[seed - 1].curls
        #expect(curls.curled.count > 5, "\(curls.curled.count)")
        #expect((curls.folded, curls.turnedOver, curls.touching) == (0, 0, 0))
    }

    private struct Curls {
        var curled: Set<Int> = [], folded = 0, turnedOver = 0, touching = 0

        mutating func look(at organism: Organism) {
            for m in organism.membranes {
                let a = organism.branch(id: m.branchA)!, b = organism.branch(id: m.branchB)!
                let start = min((a.closingStart ?? .infinity) - m.rangeA.start, (b.closingStart ?? .infinity) - m.rangeB.start)
                guard start < m.rangeA.length - 0.2 * m.size else { continue }
                curled.insert(m.id)
                var last: SIMD3<Double>?
                for step in 0...40 {
                    let s = start + (m.rangeA.length - start) * Double(step) / 40
                    let (sA, sB) = (min(m.rangeA.start + s, m.rangeA.end), min(m.rangeB.start + s, m.rangeB.end))
                    let nodeA = a.sample(at: sA), nodeB = b.sample(at: sB)
                    let chord = nodeB.position - nodeA.position
                    if simd_length(chord) <= 1e-6 { touching += 1 }
                    let normal = simd_cross(chord, nodeA.frame.tangent + nodeB.frame.tangent)
                    // How the sheet faces along either edge must agree with how it does as a whole.
                    if simd_dot(simd_cross(chord, nodeA.frame.tangent), normal) <= 0
                        || simd_dot(simd_cross(chord, nodeB.frame.tangent), normal) <= 0 { folded += 1 }
                    if let last, simd_dot(last, normal) <= 0 { turnedOver += 1 }
                    last = normal
                }
            }
        }
    }

    /// From its start to its free edge the two sides of a sheet never change places: seen
    /// from one, the other never lies the opposite way from where it last left the tissue.
    @Test(arguments: [1, 2, 3, 4])
    func sidesNeverSwap(seed: Int) async {
        let sides = await Self.lives.value[seed - 1].sides
        #expect(sides.seen.count > 100, "\(sides.seen.count)")
        #expect(sides.swapped == [])
        #expect(sides.folded == [])
        #expect(sides.apart == [])
    }

    private struct Sides {
        var seen: Set<Int> = [], swapped: Set<Int> = [], folded: Set<Int> = [], apart: Set<Int> = []

        mutating func look(at organism: Organism) {
            for m in organism.membranes where m.rangeA.length > 0 {
                let a = organism.branch(id: m.branchA)!, b = organism.branch(id: m.branchB)!
                seen.insert(m.id)
                var last: SIMD3<Double>?
                for step in 0...200 {
                    let (sA, sB) = m.places(at: Double(step) / 200)
                    let nodeA = a.sample(at: sA), nodeB = b.sample(at: sB)
                    let chord = nodeB.position - nodeA.position
                    guard simd_length(chord) > nodeA.radius + nodeB.radius else { continue }
                    if let last, simd_dot(last, chord) <= 0 { swapped.insert(m.id) }
                    last = chord
                    if membraneAdvance(a, sA, b, sB) <= 0 { folded.insert(m.id) }
                }
                // Overlap belongs to the crotch of mother and child.
                if m.age < 5, b.parent != a.id, membraneGap(a, m.rangeA.start, b, m.rangeB.start).width <= 0 {
                    apart.insert(m.id)
                }
            }
        }
    }

    // MARK: Formation

    /// Whatever forms has room for its first step, and takes it in its first turn if its
    /// branches can pay for it.
    @Test(arguments: [1, 2, 3, 4])
    func everyMembraneGrowsFromItsFirstTurn(seed: Int) async {
        let steps = await Self.lives.value[seed - 1].firstSteps
        #expect(steps.formed > 80)
        #expect(steps.idle == [])
        #expect(steps.barred == [])
        #expect(steps.starved < 5, "\(steps.starved)")
    }

    private struct FirstSteps {
        var idle: Set<Int> = [], barred: Set<Int> = [], starved = 0, formed = 0
        private var newborn: [Membrane] = []

        /// To be called after every step.
        mutating func look(at organism: Organism) {
            for m in organism.membranes where m.age > 0 && m.rangeA.length == 0 { idle.insert(m.id) }
            for m in newborn where organism.membrane(id: m.id) == nil {
                // The stores of both may run out in that very turn, at the end of the yolk.
                let isPoor = [m.branchA, m.branchB].allSatisfy { id in
                    organism.branch(id: id).map {
                        $0.energy < (Organism.sheetReserve + 0.01) * $0.capacity(organism.config)
                    } ?? true
                }
                if isPoor { starved += 1 } else { barred.insert(m.id) }
            }
            newborn = organism.membranes.filter { $0.rangeA.length == 0 }
            formed = organism.economy.membranes.formed
        }
    }

    /// One whose first step is barred after all is lost in that turn, without ever showing.
    @Test func aMembraneThatCannotBeginIsLostAtOnce() throws {
        let organism = Self.grown(seconds: 300)
        var id: Int?
        while id == nil {
            organism.step()
            id = organism.membranes.last.flatMap { $0.age == 0 ? $0.id : nil }
        }
        let index = organism.membranes.count - 1
        // Too far along for either branch.
        for path in [\Membrane.rangeA, \.rangeB] {
            let end = organism.branch(id: path == \.rangeA ? organism.membranes[index].branchA : organism.membranes[index].branchB)!.length
            organism.membranes[index][keyPath: path] = .init(start: end, end: end)
        }
        let lost = organism.economy.membranes.lost
        organism.advance(ticks: organism.config.economyInterval)
        #expect(!organism.membranes.contains { $0.id == id! })
        #expect(organism.economy.membranes.lost > lost)
    }

    @Test func onlyAFewNeighboursConnectAndThoseInClusters() async {
        let all = await Self.lives.value.reduce(into: Clusters()) { $0.add($1.clusters) }
        let share = Double(all.made) / Double(all.made + all.open)
        #expect(share > 0.03 && share < 0.2, "\(share)")
        // Next to one membrane there is likely another.
        #expect(Double(all.nearMade) / Double(all.nearMade + all.nearOpen) > 2 * share)
        // Were they spread at random, this would be 1.
        #expect(all.dispersion / all.regions > 2, "\(all.dispersion / all.regions)")
        // Families differ in their inclination, whose deviation is 1.
        let excess = all.inclination.made / Double(all.made) - all.inclination.open / Double(all.open)
        #expect(excess > 0.5, "\(excess)")
    }

    private struct Clusters {
        var made = 0, open = 0, nearMade = 0, nearOpen = 0
        var inclination = (made: 0.0, open: 0.0), dispersion = 0.0, regions = 0.0

        mutating func look(at organism: Organism) {
            let pairs = organism.branches.flatMap { organism.membraneSites(of: $0) }
            open += pairs.count
            nearOpen += pairs.filter { !$0.a.membranes.isEmpty || !$0.b.membranes.isEmpty }.count
            made += organism.membranes.count
            nearMade += organism.membranes.filter { m in
                organism.branch(id: m.branchA)!.membranes.count + organism.branch(id: m.branchB)!.membranes.count > 2
            }.count

            // By regions of 12 units: how much their shares differ, relative to chance.
            var cells: [SIMD3<Int>: (made: Double, all: Double)] = [:]
            func count(_ a: Branch, _ s: Double, _ b: Branch, made: Double) {
                let cell = (a.sample(at: s).position / 12).rounded(.down)
                cells[SIMD3(Int(cell.x), Int(cell.y), Int(cell.z)), default: (0, 0)].made += made
                cells[SIMD3(Int(cell.x), Int(cell.y), Int(cell.z))]!.all += 1
                let affinity = (a.membraneAffinity + b.membraneAffinity) / 2
                if made > 0 { inclination.made += affinity } else { inclination.open += affinity }
            }
            for pair in pairs { count(pair.a, pair.startA, pair.b, made: 0) }
            for m in organism.membranes {
                count(organism.branch(id: m.branchA)!, m.rangeA.start, organism.branch(id: m.branchB)!, made: 1)
            }
            let share = Double(organism.membranes.count) / Double(organism.membranes.count + pairs.count)
            for cell in cells.values where cell.all >= 8 && share > 0 {
                let expected = cell.all * share
                dispersion += (cell.made - expected) * (cell.made - expected) / (expected * (1 - share))
                regions += 1
            }
        }

        mutating func add(_ other: Clusters) {
            (made, open) = (made + other.made, open + other.open)
            (nearMade, nearOpen) = (nearMade + other.nearMade, nearOpen + other.nearOpen)
            inclination.made += other.inclination.made
            inclination.open += other.inclination.open
            (dispersion, regions) = (dispersion + other.dispersion, regions + other.regions)
        }
    }

    /// Great limbs are thick for their scale, settled and old, and bear webs to match.
    @Test func greatLimbsBearGreatWebs() async {
        let all = await Self.lives.value.reduce(into: GreatWebs()) { $0.add($1.great) }
        #expect(Double(all.great) / Double(all.samples) > 4, "\(all.great) in \(all.samples)")
        #expect(all.settled > all.great / 3 && all.fanned > 0, "\(all.settled) settled, \(all.fanned) frills")
        #expect(all.longest > 10 && all.widest > 6, "\(all.longest) by \(all.widest)")
        // On twigs they go by scale, as thickness hardly matters there.
        #expect(all.fine.count > 100 && all.fine.sorted()[all.fine.count / 2] < 1.3)
    }

    private struct GreatWebs {
        var samples = 0, great = 0, settled = 0, fanned = 0, fine: [Double] = []
        var longest = 0.0, widest = 0.0

        mutating func look(at organism: Organism) {
            samples += 1
            for m in organism.membranes {
                let a = organism.branch(id: m.branchA)!, b = organism.branch(id: m.branchB)!
                if min(a.generation, b.generation) > 4 { fine.append(m.bulk) }
                let radius = min(a.surfaceRadius(at: m.rangeA.start), b.surfaceRadius(at: m.rangeB.start))
                guard max(a.generation, b.generation) <= 2, radius > 0.8, m.vitality > 0.2 else { continue }
                var length = 0.0, width = 0.0
                for k in 1...20 {
                    let place = m.places(at: Double(k) / 20)
                    let gap = membraneGap(a, place.a, b, place.b).width
                    if gap > 0 { length += m.rangeA.length / 20 }
                    width = max(width, gap)
                }
                // Both comparable to the thickness of the limbs.
                guard length > radius, width > 0.7 * radius else { continue }
                great += 1
                if m.kind == .frill { fanned += 1 }
                if !a.isGrowing && !b.isGrowing { settled += 1 }
                longest = max(longest, length)
                widest = max(widest, width)
            }
        }

        mutating func add(_ other: GreatWebs) {
            (samples, great) = (samples + other.samples, great + other.great)
            (settled, fanned) = (settled + other.settled, fanned + other.fanned)
            fine += other.fine
            (longest, widest) = (max(longest, other.longest), max(widest, other.widest))
        }
    }

    @Test func theCountIsCappedAndDensityZeroPreventsThem() {
        var config = Self.small
        config.maxMembranes = 5
        let few = Self.grown(seconds: 150, config)
        #expect(few.membranes.count == 5 && few.economy.membranes.formed >= 5)
        config = Self.small
        config.membraneDensity = 0
        let none = Self.grown(seconds: 150, config)
        #expect(none.economy.membranes.formed == 0 && none.veil.count == 0)
        #expect(Self.grown(seconds: 150, .referenceLaw).membranes.isEmpty)
    }

    @Test func everyFactorCounts() {
        let config = SimConfig.standard
        let factors: [WritableKeyPath<MembraneScore, Double>] = [
            \.proximity, \.ancestry, \.curvature, \.tension, \.velocity, \.age, \.energy, \.space,
        ]
        var score = MembraneScore(), last = 0.0
        #expect(score.total(config) == 0)
        for factor in factors {
            score[keyPath: factor] = 1
            #expect(score.total(config) > last)
            last = score.total(config)
        }
        #expect(abs(last - 1) < 1e-12)
        // And each of them tells real places apart.
        let organism = Self.grown(seconds: 900)
        let scores = organism.branches.flatMap { organism.membraneSites(of: $0) }.map(organism.score)
        #expect(scores.count > 30)
        for factor in factors {
            let values = scores.map { $0[keyPath: factor] }
            #expect(values.allSatisfy { $0 >= 0 && $0 <= 1 })
            #expect(values.max()! - values.min()! > 0.3)
        }
    }

    /// Growth and youth are what twigs need. Great limbs may be settled and mature.
    @Test func maturityDoesNotKeepGreatLimbsFromWebs() async {
        let lives = await Self.lives.value
        let stout = lives.flatMap(\.mature.stout), slight = lives.flatMap(\.mature.slight)
        #expect(stout.allSatisfy { $0.velocity > 0.45 && $0.age > 0.2 })
        #expect(slight.allSatisfy { $0.velocity < 0.2 && $0.age < 0.15 })
        #expect(stout.count > 5 && slight.count > 5, "\(stout.count), \(slight.count)")
    }

    /// The scores of places between limbs that are settled and mature.
    private struct Mature {
        var stout: [MembraneScore] = [], slight: [MembraneScore] = []

        mutating func look(at organism: Organism) {
            for site in organism.branches.flatMap({ organism.membraneSites(of: $0) })
            where !site.a.isGrowing && !site.b.isGrowing {
                let score = organism.score(site)
                let age = max(site.a.senescence(at: organism.time), site.b.senescence(at: organism.time))
                guard age > 0.7, age < 1 else { continue }
                if site.bulk > 2 { stout.append(score) } else if site.bulk < 1.2 { slight.append(score) }
            }
        }
    }

    @Test func theGenomeInclinesToMembranes() {
        func formed(_ trait: MorphoCore.Trait, _ value: Double) -> Int {
            var config = Self.small, genome = Genome()
            config.mutationIntensity = 0
            genome[trait] = value
            return Self.grown(seconds: 180, config, founder: genome).economy.membranes.formed
        }
        #expect(formed(.membraneFormation, 1.3) > formed(.membraneFormation, 1))
        #expect(formed(.membraneFormation, 1) > formed(.membraneFormation, 0.7))
        func torn(_ elasticity: Double) -> Double {
            var config = Self.small, genome = Genome()
            config.mutationIntensity = 0
            genome[.membraneElasticity] = elasticity
            return Self.grown(seconds: 180, config, founder: genome).membranes.reduce(0) { $0 + $1.tear }
        }
        #expect(torn(0.5) > 1.5 * torn(1.6))
    }

    private static func grown(seconds: Double, _ config: SimConfig, founder: Genome) -> Organism {
        let organism = Organism(seed: 1, config: config, founder: founder)
        organism.advance(ticks: Int((seconds / config.timeStep).rounded()))
        return organism
    }

    /// Fewer membranes elsewhere must not change the look of those that both have.
    @Test func seedsFollowFromTheTwoBranchesAlone() {
        func firstSeeds(_ threshold: Double) -> [[UInt64]: UInt32] {
            var config = Self.small
            config.membraneThreshold = threshold
            let organism = Organism(seed: 1, config: config)
            var seeds: [[UInt64]: UInt32] = [:], known: Set<Int> = []
            for _ in 0..<1800 {
                organism.step()
                for m in organism.membranes where known.insert(m.id).inserted {
                    let a = organism.branch(id: m.branchA)!, b = organism.branch(id: m.branchB)!
                    seeds[[a.identity, b.identity, UInt64(a.membraneCount), UInt64(b.membraneCount)]] = m.seed
                }
            }
            return seeds
        }
        let many = firstSeeds(0.65), few = firstSeeds(0.85)
        let shared = few.keys.filter { many[$0] != nil }
        #expect(shared.count >= 5 && many.count > few.count)
        #expect(shared.allSatisfy { few[$0] == many[$0] })
        #expect(Set(many.values).count == many.count)
    }

    // MARK: Economy

    @Test func branchesPayForMembranesAndGetBackNoMoreThanTheyGave() {
        let organism = Organism(seed: 2, config: Self.small)
        func stores() -> Double { organism.branches.reduce(0) { $0 + $1.energy } }
        func held() -> Double { organism.membranes.reduce(0) { $0 + $1.energy } }
        var largestError = 0.0, overdrawn = 0
        for _ in 0..<12_000 {
            let before = stores(), accounts = organism.economy.membranes
            let isTheirs = (organism.tick + 1) % 4 == 2
            let energies = isTheirs ? organism.branches.map { ($0, $0.energy) } : []
            organism.step()
            let now = organism.economy.membranes
            // All that was ever paid is accounted for.
            largestError = max(largestError, abs(held() + now.burned + now.returned + now.shed - now.paid))
            guard isTheirs else {
                if now != accounts, organism.membranes.count > 0 { overdrawn += 1 }
                continue
            }
            // Nothing else moves energy in or out of stores on these steps; births only share it.
            largestError = max(largestError, abs(before - stores() - (now.paid - accounts.paid)
                                                 + (now.returned - accounts.returned)))
            for (branch, energy) in energies where !branch.membranes.isEmpty && branch.energy < energy
                && branch.children.last.map({ organism.branch(id: $0)!.bornAt < organism.time - 0.1 }) ?? true {
                // What a vigour of 0.6 takes, at which a branch still grows at full pace.
                if branch.energy < 0.6 * Branch.comfort * branch.capacity(organism.config) { overdrawn += 1 }
            }
        }
        #expect(largestError < 1e-6)
        #expect(overdrawn == 0)
        let total = organism.economy.membranes
        #expect(total.paid > 10 && total.burned > 1 && total.returned > 0.1)
        #expect(total.returned + total.shed < total.paid / 2)
    }

    @Test func famineStarvesMembranesBeforeBranches() {
        let organism = Self.grown(seconds: 185)
        var known: [Int: Membrane] = [:], starved = 0, orphaned = 0
        let count = organism.membranes.count
        #expect(count > 15)
        organism.economy.yolk = 0
        for _ in 0..<600 where starved + orphaned < count {
            for x in stride(from: -92.5, to: 95, by: 5) {
                for y in stride(from: -92.5, to: 95, by: 5) {
                    for z in stride(from: -92.5, to: 95, by: 5) where simd_length(SIMD3(x, y, z)) < 60 {
                        organism.economy.environment.take(1000, at: SIMD3(x, y, z))
                    }
                }
            }
            for _ in 0..<16 {
                organism.step()
                let present = Set(organism.membranes.map(\.id))
                for (id, m) in known where !present.contains(id) {
                    let ends = [m.branchA, m.branchB].map { organism.branch(id: $0)! }
                    if ends.allSatisfy(\.isLiving) { starved += 1 } else { orphaned += 1 }
                }
                known = Dictionary(uniqueKeysWithValues: organism.membranes.map { ($0.id, $0) })
            }
        }
        #expect(starved + orphaned >= count)
        #expect(starved > 9 * orphaned, "\(starved) starved, \(orphaned) lost a branch first")
    }

    /// The famine at the end of the yolk, as it comes of itself.
    @Test func stoutWebsOutliveAFamineAndGrowThin() {
        var stout = (all: 0, left: 0), slight = (all: 0, left: 0), thinnest = 1.0, openest = 0.0
        for seed in 1...4 as ClosedRange<UInt64> {
            let organism = Organism(seed: seed, config: .standard)
            while organism.economy.yolk > 0 { organism.advance(ticks: 10) }
            organism.advance(ticks: 300)
            let before = organism.membranes.filter { $0.vitality > 0.3 }
            organism.advance(ticks: 1700)
            for m in before {
                let now = organism.membrane(id: m.id)
                // Hunger is what this is about, not the loss of a limb.
                guard [m.branchA, m.branchB].allSatisfy({ organism.branch(id: $0)?.bearsMembranes == true }) else { continue }
                if m.bulk > 1.7 {
                    stout = (stout.all + 1, stout.left + (now == nil ? 0 : 1))
                    thinnest = min(thinnest, now?.vitality ?? 1)
                    openest = max(openest, now?.perforation ?? 0)
                } else if m.bulk < 1.2 {
                    slight = (slight.all + 1, slight.left + (now == nil ? 0 : 1))
                }
            }
        }
        #expect(stout.all >= 6 && 3 * stout.left >= 2 * stout.all, "\(stout)")
        #expect(slight.all >= 20 && 4 * slight.left < slight.all, "\(slight)")
        #expect(thinnest < 0.7 && openest > 0.35, "\(thinnest), \(openest)")
    }

    /// What a save leaves out must follow from what it holds, in a famine above all.
    @Test(arguments: [1, 2, 3])
    func theVeilFollowsFromTheMembranes(seed: Int) async {
        func balls(_ organism: Organism) -> [SpatialHash.Entry] {
            organism.veil.query(.zero, reach: 1000)
        }
        func life() -> (digest: UInt64, hungry: Int) {
            let organism = Organism(seed: UInt64(seed), config: Self.small)
            var hungry = 0
            for _ in 0..<6 {
                organism.advance(ticks: 700)
                // Those whose branches could not pay, lately.
                hungry += organism.membranes.filter { $0.nourishment < 0.9 && !$0.handles.isEmpty }.count
                let before = balls(organism)
                organism.veil = SpatialHash()
                for index in organism.membranes.indices {
                    var membrane = organism.membranes[index]
                    (membrane.handles, membrane.hungAt) = ([], 0)
                    organism.hang(&membrane, organism.branch(id: membrane.branchA)!, organism.branch(id: membrane.branchB)!)
                    organism.membranes[index] = membrane
                }
                let isSame = balls(organism) == before
                #expect(isSame)
            }
            organism.advance(ticks: 2000)
            return (organism.stateDigest(), hungry)
        }
        // As in the life in which nobody touched it.
        let rebuilt = life(), untouched = await Self.lives.value[seed - 1].digest
        #expect(rebuilt.hungry > 5, "\(rebuilt.hungry)")
        #expect(rebuilt.digest == untouched)
    }

    /// Tension follows the geometry at once, whereas the sheet thins gradually.
    @Test func suddenStrainIsFeltAtOnceAndThinsGradually() throws {
        let organism = Self.grown(seconds: 900)
        let index = try #require(organism.membranes.firstIndex {
            $0.vitality == 1 && $0.tension < 0.1 && $0.span > 0.5 * $0.size && $0.age > 60
        })
        organism.membranes[index].restWidth = organism.membranes[index].span / 3
        let before = organism.membranes[index]
        organism.advance(ticks: organism.config.economyInterval)
        let after = try #require(organism.membranes.first { $0.id == before.id })
        // On its way to 2, with a time constant of 5 s.
        let share = 1 - exp(-Double(organism.config.economyInterval) * organism.config.timeStep / 5)
        #expect(abs(after.tension - (before.tension + (2 - before.tension) * share)) < 0.02)
        let full = organism.config.membraneThickness * after.size
        #expect(after.thickness < before.thickness && before.thickness - after.thickness < 0.08 * full)
        // It catches up.
        organism.advance(ticks: organism.config.economyInterval)
        let later = try #require(organism.membranes.first { $0.id == before.id })
        #expect(later.thickness < after.thickness)
    }

    // MARK: Loss

    @Test func membranesFadeOnceABranchLetsGo() throws {
        let organism = Self.grown(seconds: 180)
        let limb = try #require(organism.branches.first { $0.generation > 0 && $0.membranes.count > 1
            && organism.membrane(id: $0.membranes[0])!.vitality > 0.8 })
        let id = limb.membranes[0]
        limb.isCollapsing = true
        var last = organism.membrane(id: id)!, steps = 0
        while let now = organism.membrane(id: id) {
            #expect(now.rangeA == last.rangeA)
            #expect(now.vitality <= last.vitality && last.vitality - now.vitality < 0.05)
            last = now
            steps += 1
            organism.step()
            try #require(steps < 1000)
        }
        #expect(steps > 250 && last.vitality < 0.05)
        #expect(!limb.membranes.contains(id))
        let event = organism.events.recent.last { $0.membrane?.id == id }
        #expect(event?.membrane?.change == .lost && event?.kind == .membrane)
    }

    /// The safeguard: it never comes to this in life.
    @Test func membranesGoWithARetiringBranch() throws {
        let organism = Self.grown(seconds: 180)
        let twig = try #require(organism.branches.first { !$0.membranes.isEmpty && $0.children.isEmpty })
        let gone = twig.membranes, others = organism.membranes.map(\.id).filter { !gone.contains($0) }
        organism.die(twig)
        twig.mother!.children.removeAll { $0 == twig.id }
        organism.retire([twig])
        #expect(organism.membranes.map(\.id) == others)
        #expect(organism.branches.allSatisfy { Set($0.membranes).isDisjoint(with: gone) })
        #expect(organism.veil.count == organism.membranes.reduce(0) { $0 + $1.handles.count })
        organism.advance(ticks: 100)
    }

    @Test func formationTearingAndLossAreEvents() throws {
        let organism = Self.grown(seconds: 700)
        let events = organism.events.recent.filter { $0.kind == .membrane }
        for change in BioEvent.MembraneChange.Change.allCases {
            #expect(events.contains { $0.membrane?.change == change }, "\(change)")
        }
        #expect(organism.events.recent.allSatisfy { ($0.membrane != nil) == ($0.kind == .membrane) })
        #expect(events.last!.id == "MEMBRANE-" + String(format: "%06d", organism.events.count(of: .membrane)))
        #expect(Set(events.map(\.id)).count == events.count)
        #expect(organism.stats.membranes == organism.membranes.count)
        let last = events.last!
        #expect(try JSONDecoder().decode(BioEvent.self, from: JSONEncoder().encode(last)) == last)
    }

    // MARK: Obstacles

    @Test func tipsFeelMembranesButNotTheirOwn() {
        func steering(_ change: (Organism, Branch) -> Void) -> SIMD2<Double> {
            var config = SimConfig.standard
            config.membraneDensity = 0
            let organism = Organism(seed: 1, config: config)
            organism.advance(ticks: 200)
            let root = organism.root, tip = root.sample(at: root.length)
            let ahead = tip.position + 0.8 * tip.frame.tangent + 0.3 * tip.frame.normal
            _ = organism.veil.insert(position: ahead, radius: 0.4, branch: 7, node: 0)
            change(organism, root)
            var buffer: [SpatialHash.Entry] = []
            root.sense(organism.tissue, veil: organism.veil, config: organism.config, buffer: &buffer)
            #expect(root.contact == nil && !root.isEngulfed)
            return root.steering
        }
        let free = steering { organism, _ in organism.veil = SpatialHash() }
        let blocked = steering { _, _ in }
        // It turns away from where the membrane hangs, toward −normal.
        #expect(blocked.x < free.x - 0.01)
        #expect(steering { _, root in root.membranes = [7] } == free)
    }

    @Test func theNearestSurfaceIsAlwaysABranch() throws {
        let organism = Self.grown(seconds: 180)
        var checked = 0
        for m in organism.membranes where m.kind == .web && m.vitality > 0.5 && m.span > m.scale {
            let a = organism.branch(id: m.branchA)!, b = organism.branch(id: m.branchB)!
            let (sA, sB) = m.places(at: 1)
            let middle = (a.sample(at: sA).position + b.sample(at: sB).position) / 2
            let found = try #require(organism.nearestSurface(to: middle, within: 10))
            #expect(organism.branch(id: found.branch) != nil)
            // Not the sheet, which passes through this very point.
            var brute = Double.infinity
            for node in organism.branches.flatMap({ Array($0.nodes) }) {
                brute = min(brute, simd_distance(node.position, middle) - node.radius)
            }
            #expect(abs(found.distance - brute) < 0.05)
            checked += 1
            if checked == 5 { break }
        }
        #expect(checked == 5)
    }

    // MARK: State

    @Test func milestonesAreLawfulWhereMembranesAbound() {
        var config = Self.small
        config.membraneDensity = 1.5
        let organism = Organism(seed: 3, config: config)
        var violations = 0, most = 0
        for _ in 0..<100 {
            organism.advance(ticks: 100)
            most = max(most, organism.membranes.count)
            for branch in organism.branches {
                let unit = config.fibonacciUnit * branch.genome[.thresholdScale] * branch.scale
                let lawful: [Double] = (5...).lazy.map { unit * Fibonacci.value($0) }.prefix { $0 <= branch.length }.map { $0 }
                if branch.milestoneCount != lawful.count { violations += 1; continue }
                for child in branch.children.compactMap({ organism.branch(id: $0) })
                where !child.isRegeneration && child.attachS != lawful[child.childOrdinal] { violations += 1 }
            }
        }
        #expect(violations == 0)
        #expect(most > 50)
    }

    @Test func theSameLifeHoweverTheStepsAreBatched() {
        func digest(_ batch: Int) -> UInt64 {
            let organism = Organism(seed: 6, config: Self.small)
            while organism.tick < 9000 {
                organism.advance(ticks: min(batch, 9000 - organism.tick))
                // Looking makes no difference.
                _ = organism.changedMembranes(since: 0)
                _ = organism.membranes.last.map { $0.places(at: 0.5) }
            }
            #expect(organism.economy.membranes.formed > 50)
            return organism.stateDigest()
        }
        let whole = digest(9000)
        #expect(digest(1) == whole)
        #expect(digest(37) == whole)
    }

    @Test func theDigestCoversMembranes() throws {
        let organism = Self.grown(seconds: 160)
        let original = organism.stateDigest(), index = organism.membranes.count / 2
        try #require(organism.membranes.count > 5)
        func isNoticed(_ change: (inout Membrane) -> Void) -> Bool {
            let kept = organism.membranes[index]
            defer { organism.membranes[index] = kept }
            change(&organism.membranes[index])
            return organism.stateDigest() != original
        }
        let fields: [(String, WritableKeyPath<Membrane, Double>)] = [
            ("tension", \.tension), ("thickness", \.thickness), ("perforation", \.perforation), ("ruffle", \.ruffle),
            ("age", \.age), ("vitality", \.vitality), ("tear", \.tear), ("energy", \.energy), ("span", \.span),
            ("restWidth", \.restWidth), ("size", \.size), ("nourishment", \.nourishment), ("startA", \.rangeA.start), ("endA", \.rangeA.end),
            ("startB", \.rangeB.start), ("endB", \.rangeB.end),
        ]
        for (name, field) in fields { #expect(isNoticed { $0[keyPath: field] += 1e-9 }, "\(name)") }
        #expect(isNoticed { $0.isTorn.toggle() })
        // What only observers use is left out.
        #expect(!isNoticed { $0.revision += 1 })
        #expect(!isNoticed { $0.reported[0] += 1 })
        #expect(organism.stateDigest() == original)

        let branch = organism.root
        branch.membraneCount += 1
        #expect(organism.stateDigest() != original)
        branch.membraneCount -= 1
        branch.membraneRestUntil += 1
        #expect(organism.stateDigest() != original)
        branch.membraneRestUntil -= 1
        organism.economy.membranes.shed += 1
        #expect(organism.stateDigest() != original)
    }

    @Test func membranesSurviveCoding() throws {
        let membranes = Self.grown(seconds: 160).membranes
        #expect(membranes.count > 5)
        for var membrane in membranes {
            let copy = try JSONDecoder().decode(Membrane.self, from: JSONEncoder().encode(membrane))
            // Observers' notes, and what `hang` puts back.
            membrane.handles = []
            membrane.hungAt = 0
            membrane.reported = .zero
            #expect(copy == membrane)
        }
    }
}
