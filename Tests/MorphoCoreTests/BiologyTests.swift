import Foundation
import Testing
import simd
@testable import MorphoCore

private typealias GeneticTrait = MorphoCore.Trait

@Suite struct BiologyTests {
    /// The standard biology with a smaller seed in poorer surroundings: past its yolk after
    /// some 190 s, and a tenth of the work.
    private static let small: SimConfig = {
        var config = SimConfig.standard
        config.yolk = 170
        config.environmentSupply = 4
        config.maxLiving = 1200
        config.maxActiveTips = 300
        config.maxRetained = 2400
        return config
    }()

    /// In its prime, with limbs in every state: the first of the lives that `FanTests` watches,
    /// which has the same configuration. Tests may read it but not advance it.
    private static let prime = Shared { await FanTests.first() }

    private static func grown(seconds: Double, seed: UInt64 = 1, _ config: SimConfig = small) -> Organism {
        let organism = Organism(seed: seed, config: config)
        organism.advance(ticks: Int((seconds / config.timeStep).rounded()))
        return organism
    }

    /// Milestones up to a branch's length, by the law itself.
    private func lawfulMilestones(_ branch: Branch) -> [Double] {
        let unit = SimConfig.standard.fibonacciUnit * branch.genome[.thresholdScale] * branch.scale
        return (5...).lazy.map { unit * Fibonacci.value($0) }.prefix { $0 <= branch.length }.map { $0 }
    }

    // MARK: The law

    @Test func scarcityNeverSkipsOrMovesAMilestone() {
        let organism = Organism(seed: 1, config: Self.small)
        var archived = 0, regenerations = 0, violations = 0
        for _ in 0..<200 {
            organism.advance(ticks: 100)
            for branch in organism.branches {
                let milestones = lawfulMilestones(branch)
                if branch.milestoneCount != milestones.count { violations += 1; continue }
                for child in branch.children.compactMap({ organism.branch(id: $0) })
                where !child.isRegeneration && child.attachS != milestones[child.childOrdinal] {
                    violations += 1
                }
            }
            for record in organism.drainArchive() {
                archived += record.milestones
                regenerations += record.childOrdinal >= Branch.regenerationOrdinal ? 1 : 0
            }
        }
        #expect(violations == 0)
        // Every milestone bore exactly one child, whatever became of it since.
        let stats = organism.stats
        #expect(stats.milestones == archived + organism.branches.reduce(0) { $0 + $1.milestoneCount })
        #expect(stats.historical == 1 + stats.milestones + stats.regenerations)
        #expect(stats.deaths > 1000)
        #expect(stats.regenerations > 10)
        #expect(stats.regenerations == regenerations + organism.branches.filter(\.isRegeneration).count)
    }

    /// Without steering, everything but the radii is independent of the timestep.
    @Test func thickeningLeavesFormAndBirthsIndependentOfTheTimestep() {
        func organism(_ factor: Double) -> Organism {
            var config = SimConfig.standard
            config.steeringStrength = 0
            config.energyLimited = false
            config.timeStep *= factor
            let result = Organism(seed: 3, config: config)
            result.advance(ticks: Int(2048 / factor))
            return result
        }
        let reference = organism(1)
        #expect(reference.branches.count > 100)
        #expect(reference.root.radius > 1)
        for factor in [0.5, 16, 2048] {
            let other = organism(factor)
            #expect(other.branches.map(Birth.init) == reference.branches.map(Birth.init))
            #expect(other.branches.map(\.length) == reference.branches.map(\.length))
            for (a, b) in zip(other.branches, reference.branches) {
                #expect(a.genome == b.genome)
                #expect(a.line == b.line)
            }
        }
    }

    @Test func theReferenceLawHasNoEconomy() {
        let organism = Self.grown(seconds: 200, .referenceLaw)
        #expect(organism.branches.allSatisfy { $0.isLiving && $0.closingLength == nil && $0.vigor == 1 && $0.glow == 0 })
        #expect(organism.branches.allSatisfy { $0.velocity == $0.fullVelocity })
        #expect(organism.stats.yolk == SimConfig.referenceLaw.yolk)
        #expect(organism.stats.births == organism.branches.count - 1)
    }

    // MARK: Closing

    @Test(arguments: [3.1, 6, 12.9, 30, 60])
    func aClosingBranchWindsIntoAFiddlehead(length: Double) {
        var config = SimConfig.standard
        config.energyLimited = false
        config.steeringStrength = 0
        let organism = Organism(seed: 2, config: config)
        let root = organism.root
        while root.length < length - 1e-6 {
            organism.step()
            for child in organism.branches.dropFirst() { organism.setVelocity(0, of: child) }
        }
        root.close(config: config)
        let end = root.closingLength!
        // The clock runs on: births on the way still happen, on the exact spot.
        let expected = [5.0, 8, 13, 21, 34, 55, 89, 144, 233].filter { $0 <= end }
        while root.velocity > 0 {
            organism.step()
            // Only this limb is of interest; its offspring would become too many.
            for child in organism.branches.dropFirst() { organism.setVelocity(0, of: child) }
        }
        #expect(root.length == end)
        #expect(root.state == .dormant)
        #expect(root.children.map { organism.branch(id: $0)!.attachS } == expected)
        if let last = expected.last { #expect(end - last > 2) }

        // One to two turns, ever tighter, without a kink.
        let nodes = root.nodes.filter { $0.s >= length }
        let turns = zip(nodes, nodes.dropFirst()).map { a, b in
            2 * asin(min(1, simd_distance(a.frame.tangent, b.frame.tangent) / 2))
        }
        let total = turns.reduce(0, +) / (2 * .pi)
        #expect(total >= 1 && total <= 2, "\(total) turns")
        let last = turns.suffix(turns.count / 3)
        #expect(zip(last, last.dropFirst()).allSatisfy { $1 > $0 })
        #expect(turns.last! > 2 * turns[0])
        // It stays closed.
        organism.advance(ticks: 500)
        #expect(root.length == end)
    }

    /// Such an end is there for a fan, but the law holds as it does for any other.
    @Test(arguments: [3.1, 6, 12.9, 30, 60])
    func anOpenEndRunsOutInASweep(length: Double) {
        func ended(open: Bool) -> (organism: Organism, root: Branch) {
            var config = SimConfig.standard
            config.energyLimited = false
            config.steeringStrength = 0
            let organism = Organism(seed: 2, config: config), root = organism.root
            func rest() { for child in organism.branches.dropFirst() { organism.setVelocity(0, of: child) } }
            while root.length < length - 1e-6 {
                organism.step()
                rest()
            }
            root.close(config: config, open: open)
            while root.velocity > 0 {
                organism.step()
                rest()
            }
            return (organism, root)
        }
        let (organism, root) = ended(open: true), curled = ended(open: false)
        #expect(root.endsOpen && !curled.root.endsOpen)
        #expect(root.length == root.closingLength && root.state == .dormant)
        // The same children in the same places as with a fiddlehead, and some way to go after the last.
        #expect(root.children.map { organism.branch(id: $0)!.attachS }
                    == curled.root.children.map { curled.organism.branch(id: $0)!.attachS })
        #expect(root.length <= curled.root.length && root.length - max(length, root.previousThreshold) > 2)
        // Well under a turn, without a kink where it begins or later.
        let turned = turns(of: root, from: root.closingStart!)
        #expect(turned > 0.05 && turned <= 0.35 + 1e-9, "\(turned) turns")
        let bends = (0..<Int(root.length / root.spacing)).map {
            simd_length(root.line.bend(at: (Double($0) + 0.5) * root.spacing))
        }
        let from = Int(root.closingStart! / root.spacing) - 2
        #expect(zip(bends[from...], bends[(from + 1)...]).allSatisfy { abs($0 - $1) < 0.02 })
        // It opens: at the end it is hardly bent.
        #expect(bends.last! < bends[from] + 1e-9)
        // And it stays at rest.
        organism.advance(ticks: 500)
        #expect(root.length == root.closingLength)
    }

    /// How often the tangent goes round between `start` and the tip.
    private func turns(of branch: Branch, from start: Double) -> Double {
        var s = start, angle = 0.0
        while s < branch.length {
            // Cell by cell, since within each the bend is constant.
            let next = min(((s / branch.spacing + 1e-9).rounded(.down) + 1) * branch.spacing, branch.length)
            angle += 2 * asin(min(1, simd_distance(branch.sample(at: s).frame.tangent,
                                                   branch.sample(at: next).frame.tangent) / 2))
            s = next
        }
        return angle / (2 * .pi)
    }

    @Test(arguments: [1, 2] as [UInt64])
    func everyClosingSpiralWindsOnceToTwiceAndEveryOpenEndWellUnderATurn(seed: UInt64) {
        let organism = Organism(seed: seed, config: Self.small)
        var starts: [BranchID: Double] = [:], found: [Double] = [], open: [Double] = [], large = 0
        for _ in 0..<15_000 {
            organism.step()
            // A branch decides to close at the end of a step and closes from there.
            for branch in organism.branches where branch.closingLength != nil {
                if branch.isGrowing {
                    if starts[branch.id] == nil { starts[branch.id] = branch.length }
                } else if let start = starts.removeValue(forKey: branch.id), branch.length == branch.closingLength {
                    let turns = turns(of: branch, from: start)
                    if branch.endsOpen { open.append(turns); continue }
                    found.append(turns)
                    if branch.scale > 0.45 { large += 1 }
                }
            }
        }
        #expect(found.count > 1000 && large > 10)
        // The plan follows the lattice exactly, so rounding is all there is to allow for.
        let outside = found.filter { $0 < 1 - 1e-9 || $0 > 2 + 1e-9 }
        // Limbs that end in a sweep for a fan bend, but never close.
        #expect(open.count > 50 && open.count < found.count / 2, "\(open.count)")
        #expect(open.allSatisfy { $0 > 0.05 && $0 <= 0.35 + 1e-9 }, "\(open.min() ?? 0) to \(open.max() ?? 0)")
        #expect(outside.count == 0, "\(outside.count) of \(found.count), \(found.min()!) to \(found.max()!)")
    }

    @Test func closedLimbsEndWellPastTheirLastChild() async {
        let organism = await Self.prime.value
        let closed = organism.branches.filter { $0.isAtRest }
        #expect(closed.count > 500)
        for branch in closed {
            if branch.fusedTo == nil, let closing = branch.closingLength { #expect(branch.length == closing) }
            #expect(branch.milestoneCount == 0 || branch.length - branch.previousThreshold >= 2 * branch.scale)
        }
    }

    @Test func thickLimbsBendWidelyAndFineOnesTightly() {
        let config = SimConfig.standard
        #expect(config.expectedRadius(scale: 1) * 1.5 >= 9)
        let organism = Self.grown(seconds: 220)
        for branch in organism.branches where branch.length > branch.scale {
            let first = branch.nodes[0].frame.tangent, second = branch.nodes[1].frame.tangent
            let radius = branch.spacing / simd_distance(first, second)
            // Traits may curl a branch up to 30% more tightly than the configuration.
            #expect(radius * branch.genome[.spiralCurvature] > 0.95 * 1.5 * config.expectedRadius(scale: branch.scale))
            if branch.scale < 0.25 { #expect(radius < 3 * branch.scale) }
        }
    }

    // MARK: Structure

    @Test func theFounderBeginsInAFineHorn() {
        let root = Self.grown(seconds: 600).root
        #expect(root.nodes[0].radius < 1.01 * root.taper.tipRadius)
        #expect(root.radius > 4)
        // It opens steadily into the full limb.
        let opening = root.nodes.prefix(100).map(\.radius)
        #expect(zip(opening, opening.dropFirst()).allSatisfy { $1 > $0 && $1 - $0 < 0.05 })
        #expect(root.sample(at: 25).radius > 0.8 * root.taper.radius(at: 25))
    }

    @Test func aSurgeOfEnergyThickensALimbGradually() {
        var config = SimConfig.standard
        config.fibonacciUnit = 1000
        let organism = Organism(seed: 1, config: config)
        organism.advance(ticks: 1000)
        organism.setVelocity(0, of: organism.root)
        organism.advance(ticks: 100)
        organism.root.energyFlow = 2
        var previous = organism.root.radius
        let start = previous
        for _ in 0..<1200 {
            organism.step()
            #expect(organism.root.radius <= previous * 1.021)
            previous = organism.root.radius
        }
        #expect(previous > 1.4 * start)
    }

    // MARK: Economy

    @Test func theYolkPaysEveryCostOnce() {
        let organism = Organism(seed: 1, config: .standard)
        func stores() -> Double { organism.branches.reduce(0) { $0 + $1.energy } }
        /// What membranes and fans hold, and what they have used up or let go.
        func sheets() -> Double {
            let webs = organism.economy.membranes, fans = organism.economy.fans
            return organism.membranes.reduce(0) { $0 + $1.energy } + webs.burned + webs.shed
                + organism.fans.reduce(0) { $0 + $1.energy } + fans.burned + fans.shed
        }
        let provided = organism.economy.yolk + stores()
        var spent = 0.0, turns = 0
        while true {
            organism.advance(ticks: 16)
            guard organism.economy.yolk > 0 else { break }
            // On the yolk, throughput is what a branch has just used.
            spent += organism.branches.reduce(0) { $0 + $1.ledger.throughput }
            turns += 1
            #expect(abs(organism.economy.yolk + stores() + sheets() + spent - provided) < 1e-6)
        }
        #expect(sheets() > 1)
        #expect(turns > 100 && spent > 50)
    }

    @Test func energyStaysWithinBounds() {
        let organism = Organism(seed: 4, config: Self.small)
        var largest = 0.0, violations = 0
        for _ in 0..<900 {
            organism.advance(ticks: 16)
            var total = 0.0
            for branch in organism.branches {
                let shares = [branch.energy / branch.capacity(organism.config) / (1 + 1e-9), branch.vigor, branch.glow,
                              branch.damage, branch.porosity, branch.decay, branch.pulsePhase / (2 * .pi),
                              branch.velocity / branch.fullVelocity]
                // Also false for NaN.
                if !shares.allSatisfy({ $0 >= 0 && $0 <= 1 }) { violations += 1 }
                total += branch.energy
            }
            largest = max(largest, total)
        }
        #expect(violations == 0)
        #expect(largest > 20 && largest < 5000)
    }

    @Test(arguments: [GeneticTrait.energyCollection, .maintenanceCost, .regenerationTendency, .longevity])
    fileprivate func theTraitsOfTheEconomyMatterOnceTheYolkIsUsedUp(trait: GeneticTrait) {
        func history(_ genome: Genome) -> [Int] {
            var config = Self.small
            config.mutationIntensity = 0
            config.yolk = 40  // enough for some 60 branches
            let organism = Organism(seed: 3, config: config, founder: genome)
            organism.advance(ticks: 9000)
            let stats = organism.stats
            return [stats.births, stats.deaths, stats.regenerations, stats.living]
        }
        var genome = Genome()
        genome[trait] = trait.range.upperBound
        #expect(history(genome) != history(Genome()))
    }

    /// `tangentsAreContinuous` covers open spirals; this covers life after the yolk.
    @Test func onlyClosingSpiralsBendMoreThanOpenOnes() async {
        let organism = await Self.prime.value, config = organism.config
        var open = 0.0, closing = 0.0
        for branch in organism.branches {
            for (a, b) in zip(branch.nodes, branch.nodes.dropFirst()) {
                let turn = acos(min(1, simd_dot(a.frame.tangent, b.frame.tangent)))
                if branch.closingLength == nil { open = max(open, turn) } else { closing = max(closing, turn) }
            }
        }
        #expect(open < 1.01 * config.latticeSpacing / (config.sectionStartRadius * (1 - config.formVariation)))
        // The smallest fiddleheads have a heart of radius 0.15, and guidance adds a little.
        #expect(closing > open && closing < config.latticeSpacing * (1 / 0.15 + config.steeringCurvature))
    }

    @Test func theDeadReturnWhatTheirTissueTook() {
        let organism = Self.grown(seconds: 700), config = organism.config
        let limit = config.growthCost / config.growthVelocity
        let twigs = organism.branches.filter { $0.isLiving && $0.children.isEmpty && $0.length > 0 }
        #expect(twigs.count > 100)
        for twig in twigs {
            // Growth costs half as much while closing, and up to 8 × 0.8 times more under
            // pressure of tips, which stays below 1.5.
            #expect(twig.ledger.invested <= limit * twig.ledger.settledLength * 7.4 + 1e-9)
        }
        // From an empty place, all of it can be seen to return.
        let twig = twigs.min { $0.ledger.invested < $1.ledger.invested }!
        let tip = twig.sample(at: twig.length).position
        organism.economy.environment.take(1000, at: tip)
        let before = organism.economy.environment.deficits.reduce(0) { $0 + Double($1) }
        let due = twig.energy + twig.ledger.invested
        #expect(twig.ledger.invested < twig.scale / 2)
        organism.die(twig)
        let after = organism.economy.environment.deficits.reduce(0) { $0 + Double($1) }
        #expect(abs((before - after) * config.environmentCapacity - due) < 1e-3)
    }

    @Test func engulfedTipsStarve() {
        // Few are engulfed in one small organism, so this takes several.
        let organisms = (1...4).map { Self.grown(seconds: 400, seed: $0) }
        var count = (engulfed: 0, open: 0), survivors = (engulfed: 0, open: 0), fed = 0
        for organism in organisms { for _ in 0..<6 {
            let resting = organism.branches.filter {
                $0.isLiving && $0.isAtRest && $0.ledger.livingChildren == 0 && $0.senescence(at: organism.time) < 0.5
            }
            let engulfed = resting.filter(\.isEngulfed), open = resting.filter { !$0.isEngulfed }
            // They get nothing, neither from outside nor from the rest of the body.
            let stores = engulfed.map(\.energy)
            organism.advance(ticks: 16)
            for (branch, store) in zip(engulfed, stores)
            where branch.isEngulfed && branch.fusedTo == nil && branch.ledger.livingChildren == 0 {
                if store > 0 && branch.energy >= store { fed += 1 }
            }
            organism.advance(ticks: 1984)
            count.engulfed += engulfed.count
            count.open += open.count
            survivors.engulfed += engulfed.filter(\.isLiving).count
            survivors.open += open.filter(\.isLiving).count
        } }
        #expect(count.engulfed > 50 && count.open > 50)
        #expect(fed == 0)
        let share = Double(survivors.engulfed) / Double(count.engulfed)
        #expect(share < 0.6 * Double(survivors.open) / Double(count.open), "\(survivors) of \(count)")
    }

    @Test func glowFollowsWorkAndPulsesAreNotInStep() async {
        let organism = await Self.prime.value
        func mean(_ branches: [Branch]) -> Double { branches.map(\.glow).reduce(0, +) / Double(branches.count) }
        let living = organism.branches.filter(\.isLiving)
        let tips = living.filter { $0.isGrowing && $0.closingLength == nil }
        #expect(mean(tips) > 1.5 * mean(living.filter { $0.isAtRest && $0.ledger.livingChildren == 0 }))
        #expect(organism.branches.filter { !$0.isLiving }.allSatisfy { $0.glow == 0 })
        // Phases on the unit circle nearly cancel.
        let sum = living.reduce(SIMD2<Double>.zero) { $0 + SIMD2(cos($1.pulsePhase), sin($1.pulsePhase)) }
        #expect(simd_length(sum) / Double(living.count) < 0.1)
        #expect(Set(living.map(\.pulseVelocity)).count > living.count / 2)
    }

    // MARK: Death and what follows

    @Test func theDeadStandAndThenWithdrawGradually() {
        let organism = Self.grown(seconds: 800)
        let config = organism.config
        var last: [BranchID: (decay: Double, radius: Double, revision: Int)] = [:]
        var retired = 0
        var violations: [String: Int] = [:]
        func check(_ holds: Bool, _ what: String) { if !holds { violations[what, default: 0] += 1 } }
        for _ in 0..<400 {
            organism.advance(ticks: 16)
            var present: Set<BranchID> = []
            for branch in organism.branches where !branch.isLiving {
                present.insert(branch.id)
                check(branch.velocity == 0, "the dead rest")
                let waited = organism.time - branch.diedAt!
                if waited < config.persistenceAfterDeath * 0.5 { check(branch.decay == 0, "they stand for a while") }
                let radius = branch.nodes[0].radius
                if let before = last[branch.id] {
                    check(branch.decay >= before.decay && branch.decay - before.decay < 0.05, "decay is gradual")
                    if branch.decay - before.decay > 0.011 { check(branch.revision > before.revision, "it is reported") }
                    check(radius <= before.radius, "bases only thin")
                    check(before.radius - radius < 0.12 * branch.radius, "bases thin gradually")
                }
                last[branch.id] = (branch.decay, radius, branch.revision)
            }
            for (id, state) in last where !present.contains(id) {
                // Nothing pops out of existence.
                check(state.decay > 0.95, "none goes before its time")
                check(state.radius < 0.02, "nothing pops")
                last[id] = nil
                retired += 1
            }
        }
        #expect(violations == [:])
        #expect(retired > 500)
    }

    @Test func deadTissueStillBlocksTheWay() async {
        let organism = await Self.prime.value
        let standing = organism.branches.filter { $0.state == .dead && $0.length > 2 * $0.scale }
        #expect(standing.count > 20)
        for branch in standing.prefix(50) {
            let point = branch.sample(at: branch.length / 2).position
            #expect(organism.tissue.query(point, reach: branch.spacing * 10).contains { $0.branch == branch.id })
            #expect(organism.nearestSurface(to: point, within: 1)!.distance < 0)
        }
    }

    @Test func ancestryStaysTraceableAndNothingRefersToTheRetired() async {
        let organism = await Self.prime.value
        #expect(organism.stats.archived > 1000)
        let present = Set(organism.branches.map(\.id))
        #expect(organism.branches.map(\.id) == present.sorted())
        var violations = 0
        for branch in organism.branches {
            if !branch.children.allSatisfy(present.contains) { violations += 1 }
            var ancestor = branch
            while let mother = ancestor.mother {
                if organism.branch(id: ancestor.parent!) !== mother || (branch.isLiving && !mother.isLiving) { violations += 1 }
                ancestor = mother
            }
            if ancestor !== organism.root { violations += 1 }
        }
        #expect(violations == 0)
        #expect(Set(organism.tissue.query(.zero, reach: 1000).map(\.branch)) == present)
        for (id, mutation) in organism.mutationHistory(of: organism.branches.last!.id) {
            #expect(present.contains(id) && mutation.from != mutation.to)
        }
    }

    @Test func lostLimbsLeaveScars() async {
        let organism = await Self.prime.value
        let scarred = organism.branches.filter { !$0.scars.isEmpty }
        #expect(scarred.count > 50)
        for branch in scarred {
            #expect(branch.scars.count <= Branch.scarLimit)
            for scar in branch.scars {
                #expect(scar.s >= 0 && scar.s <= branch.length && scar.radius > 0 && scar.time <= organism.time)
                #expect(abs(simd_length(scar.direction) - 1) < 1e-9)
            }
        }
    }

    @Test func limbsCollapseFromTheTipsInward() throws {
        // Without membranes, which have no part in this law, but shift the few fusions about.
        var config = Self.small
        config.maxMembranes = 0
        // Fusions are rare: the first life that has one at that age.
        let organism = try #require((1...8).lazy.map { Self.grown(seconds: 1000, seed: $0, config) }.first { $0.branches.contains { $0.fusedTo != nil } })
        let limb = organism.branches.filter { $0.generation == 1 && $0.isAtRest && $0.ledger.livingChildren > 3 }.first!
        let carried = organism.branches.filter { $0.mother === limb && $0.isLiving }
        limb.isCollapsing = true
        #expect(organism.branches.contains { $0.fusedTo != nil })
        var died: [BranchID: Double] = [:]
        for _ in 0..<600 where limb.isLiving {
            organism.advance(ticks: 16)
            for branch in carried + [limb] where !branch.isLiving && died[branch.id] == nil {
                died[branch.id] = organism.time
            }
        }
        try #require(!limb.isLiving)
        #expect(died[limb.id]! - 1000 > 30)
        for branch in carried { #expect(died[branch.id]! < died[limb.id]!) }
    }

    // MARK: Regeneration, fusion, records

    @Test func growthCentresOpenOnLivingTissueWithRoomToGrow() {
        let organism = Self.grown(seconds: 700)
        var seen = Set(organism.branches.map(\.id)), found = 0
        for _ in 0..<1200 {
            organism.advance(ticks: 16)
            for branch in organism.branches where !seen.contains(branch.id) {
                seen.insert(branch.id)
                guard branch.isRegeneration else { continue }
                found += 1
                let mother = branch.mother!
                #expect(mother.isLiving)
                #expect(branch.lineage == branch.id)
                // Asked at once: the log keeps only the latest events.
                #expect(organism.events.recent.contains { $0.kind == .regeneration && $0.branch == branch.id })
                #expect(branch.generation == mother.generation + 1)
                #expect(mother.children.filter { $0 == branch.id }.count == 1)
                #expect(simd_distance(branch.base.position, mother.sample(at: branch.attachS).position) < 1e-9)
                // The founder has more places the longer it is, and no other limb has.
                #expect(mother.taper.supports.count <= 16 + mother.furtherSites(organism.config))
                let ordinals = mother.children.map { organism.branch(id: $0)!.childOrdinal }
                #expect(Set(ordinals).count == ordinals.count)
            }
        }
        #expect(found > 10)
        #expect(organism.events.count(of: .lineage) == organism.stats.regenerations)
    }

    @Test func fusionIsRareAndRefersToLivingLimbs() {
        let organism = Self.grown(seconds: 700)
        var most = 0
        for _ in 0..<60 {
            organism.advance(ticks: 160)
            let fused = organism.branches.filter { $0.isLiving && $0.fusedTo != nil }
            most = max(most, fused.count)
            #expect(Double(fused.count) <= 0.012 * Double(organism.stats.living) + 1)
            for branch in fused { #expect(branch.velocity == 0 && branch.isAtRest) }
        }
        #expect(most > 0)
    }

    @Test func eventsAreNumberedPersistentlyAndBounded() async throws {
        let organism = await Self.prime.value
        let events = organism.events.recent
        #expect(events.count == EventLog.capacity)
        #expect(zip(events, events.dropFirst()).allSatisfy { $0.time <= $1.time + 1.6 })
        #expect(Set(events.map(\.id)).count == events.count)
        let last = events.last { $0.kind == .branch }!
        #expect(last.id == "BRANCH-" + String(format: "%06d", organism.events.count(of: .branch)))
        #expect(try JSONDecoder().decode(BioEvent.self, from: JSONEncoder().encode(last)) == last)
        #expect(organism.events.count(of: .death) == organism.stats.deaths)
    }

    @Test func theArchiveIsBoundedIfNobodyReadsIt() {
        let organism = Self.grown(seconds: 100)
        var queue = ArchiveQueue()
        for _ in 0..<20_000 { queue.append(ArchivedBranch(organism.root, at: 100)) }
        #expect(queue.count <= ArchiveQueue.capacity)
        #expect(queue.count >= ArchiveQueue.capacity / 2)
        #expect(queue.total == 20_000)
        #expect(queue.total == queue.dropped + queue.count)
        #expect(queue.drain().count > 0)
        #expect(queue.count == 0)
    }

    @Test func observersLearnWhatHasRetired() {
        let organism = Self.grown(seconds: 900)
        let before = Set(organism.branches.map(\.id)), seen = organism.revision
        organism.advance(ticks: 800)
        let after = Set(organism.branches.map(\.id))
        #expect(Set(organism.retiredBranches(since: seen)!).intersection(before) == before.subtracting(after))
        #expect(!before.subtracting(after).isEmpty)
        #expect(organism.retiredBranches(since: organism.revision) == [])
    }
}
