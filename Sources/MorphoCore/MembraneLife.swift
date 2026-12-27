import Foundation
import simd

extension Organism {
    /// Distance between the places where a sheet is checked for a twist, at size 1.
    private static let membraneChecks = 0.5

    /// Tends the lot that is due at the present step, if any.
    func runMembranes() {
        let step = tick % config.economyInterval
        for lot in 0..<Self.sheetLots
        where step == (2 * lot + 1) * config.economyInterval / (2 * Self.sheetLots) {
            tendMembranes(lot: lot, for: sheetTurn)
            seekPartners(lot: lot)
        }
    }

    private func tendMembranes(lot: Int, for duration: Double) {
        var lost: [Int] = [], changed: [Int] = []
        for index in membranes.indices where Int(membranes[index].seed) % Self.sheetLots == lot {
            let a = branch(id: membranes[index].branchA)!, b = branch(id: membranes[index].branchB)!
            // It stays as it is on a limb that has given way, and is forgotten with it.
            if a.isOnTheWayOut || b.isOnTheWayOut { continue }
            var membrane = membranes[index]
            tend(&membrane, a, b, for: duration)
            if membrane.vitality <= 0 { lost.append(membrane.id) }
            if membrane.rangeA != membranes[index].rangeA || membrane.hasNews {
                membrane.reported = membrane.attributes
                changed.append(index)
            }
            membranes[index] = membrane
        }
        if !changed.isEmpty { markMembranesChanged(changed) }
        if !lost.isEmpty { loseMembranes(lost) }
    }

    /// One turn in the life of a membrane: what it costs, how it fares, and how it grows.
    private func tend(_ membrane: inout Membrane, _ a: Branch, _ b: Branch, for duration: Double) {
        let holders = SheetHolders(a: a, b: b, accounts: \.membranes, isWithering: !a.abides && (isWithering(a, at: membrane.rangeA.start) || isWithering(b, at: membrane.rangeB.start))), isHeld = holders.isHeld
        membrane.age += duration
        membrane.size = max(membrane.size, membraneSize(a, membrane.rangeA.start, b, membrane.rangeB.start))
        let bulk = membrane.bulk, slowness = membrane.slowness, age = senescence(of: membrane)
        let (supply, left) = feed(&membrane, by: holders, for: duration)
        if mend(&membrane, by: holders, supply: supply, for: duration) { record(.torn, of: membrane, b) }
        let nourishment = membrane.nourishment
        var vitality = vitality(of: membrane, by: holders, supply: supply, left: left, for: duration)
        // Without food the tissue shrinks, which pulls it taut.
        var width = membrane.restWidth
        if isHeld, membrane.span > width {
            width += (membrane.span - width) * (1 - exp(-duration * nourishment / (config.membraneRelaxation * slowness)))
        }
        width *= 1 - (1 - nourishment) * duration / (150 * bulk)
        var reach = membrane.rangeA.length, span = membrane.span
        if isHeld, supply >= 1, membrane.tension < membrane.daring, membrane.tear < 0.2, age < 1,
           let further = extend(membrane.kind, size: membrane.size, a, from: membrane.rangeA.start,
                                b, from: membrane.rangeB.start, length: reach, span: span) {
            (reach, span) = further
        }

        // Tissue is laid down only if it can be paid for, and what is broken down gives
        // back a part of it.
        var wanted = membrane.substance(length: reach, width: width, vitality: vitality, config: config)
        if wanted > membrane.energy, pay(wanted - membrane.energy, from: holders, inFull: true) <= 0 {
            // Then nothing is added in this turn, and it lives as far as there is tissue for it.
            (reach, width) = (membrane.rangeA.length, min(width, membrane.restWidth))
            let whole = membrane.substance(length: reach, width: width, vitality: 1, config: config)
            vitality = min(vitality, membrane.vitality, whole > 0 ? membrane.energy / whole : 1)
            wanted = min(membrane.energy, whole * vitality)
        }
        release(membrane.energy - wanted, to: holders, start: membrane.rangeA.start)
        membrane.energy = wanted
        if reach > membrane.rangeA.length {
            membrane.rangeA.end = membrane.rangeA.start + reach
            membrane.rangeB.end = membrane.rangeB.start + reach
            membrane.span = span
        }
        membrane.restWidth = width
        // One that could not even begin, as its branches have just run out, is lost at once.
        membrane.vitality = reach > 0 ? vitality : 0
        adjust(&membrane, by: holders, age: age, for: duration)
        hang(&membrane, a, b)
    }

    /// How much longer a sheet of `length` could be after a turn, and how wide at its edge.
    /// Its two sides advance together, at `SimConfig.membraneGrowth` times the pace of the slower tip: more slowly than that
    /// tip as a rule, but up to 2.4 times as fast in `SimConfig.endless`. There a sheet catches up with limbs that have
    /// grown ahead of it, and in every life it ends short of both tips. Asked before a
    /// membrane forms, for its first step, and then in every turn.
    func extend(_ kind: Membrane.Kind, size: Double, _ a: Branch, from startA: Double, _ b: Branch, from startB: Double,
                length: Double, span: Double) -> (length: Double, span: Double)? {
        let pace = kind == .frill ? 0.95 : config.membraneGrowth
        let room = min(a.length - 0.5 * a.scale - startA, b.length - 0.5 * b.scale - startB, config.membraneLength * size)
        let further = min(length + pace * min(a.fullVelocity, b.fullVelocity) * sheetTurn, room)
        guard further > length else { return nil }
        let (endA, endB) = (startA + further, startB + further)
        let tightest = config.membraneCurl * size
        guard a.admitsMembrane(at: endA, radius: tightest), b.admitsMembrane(at: endB, radius: tightest) else { return nil }
        let gap = membraneGap(a, endA, b, endB).width
        guard gap <= membraneReach(size) else { return nil }
        // Mother and child overlap in their crotch, until the sheet has opened. From then on,
        // and between others from the start, the edge stays outside the tissue.
        if b.parent == a.id, span == 0, gap <= 0 { return (further, 0) }
        // Both sides must go forward, or the sheet would fold over itself on the inside of a
        // curl.
        guard gap > 0, membraneAdvance(a, endA, b, endB) > 0.2 else { return nil }
        // Nor may the sides change places: no chord lies opposite to any other outside the
        // tissue. It is not enough to look at the last one. A sheet could wind round a narrow
        // place, and what still shows of it would be reversed once its branches, as they
        // thicken, have closed that place.
        let chord = simd_normalize(membraneChord(a, endA, b, endB))
        let parts = Int((length / (Self.membraneChecks * size)).rounded(.up))
        for part in 0...parts {
            let s = parts > 0 ? length * Double(part) / Double(parts) : 0
            let nodeA = a.sample(at: startA + s), nodeB = b.sample(at: startB + s)
            let other = nodeB.position - nodeA.position, distance = simd_length(other)
            // The slack is for the places between these.
            if distance > nodeA.radius + nodeB.radius, simd_dot(other, chord) <= 0.15 * distance { return nil }
        }
        return (further, gap)
    }

    /// Brings what can be seen of a membrane into line with its condition, gradually.
    private func adjust(_ membrane: inout Membrane, by holders: SheetHolders, age: Double, for duration: Double) {
        func approach(_ value: inout Double, _ target: Double, over time: Double) {
            value += (target - value) * (1 - exp(-duration / time))
        }
        let strain = max(0, membrane.span / membrane.restWidth - 1)
        approach(&membrane.tension, min(2, strain / elasticity(of: holders, age: age)), over: 5)
        let slack = min(max(0, 1 - membrane.span / membrane.restWidth), 1)
        let fullness = min(1, membrane.rangeA.length / (3 * membrane.size))
        approach(&membrane.ruffle, membrane.kind == .frill ? fullness * (0.55 + 0.45 * membrane.temperament) : 0.4 * slack,
                 over: 40)
        adjustTissue(of: &membrane, for: duration)
    }

    // MARK: Presence

    /// Brings its balls in `veil` up to date: one in the middle between its sides at every
    /// `ballSpacing`, as far as it reaches. They move outward as it gains in size. At the end
    /// of every turn they depend on nothing but the ranges, the size and the vitality, so
    /// that this can also put them back after loading.
    func hang(_ membrane: inout Membrane, _ a: Branch, _ b: Branch) {
        if membrane.hungAt != membrane.size {
            membrane.handles.forEach { veil.remove($0) }
            membrane.handles = []
            membrane.hungAt = membrane.size
        }
        for handle in membrane.handles { veil.setRadius(membrane.ballRadius, of: handle) }
        while case let count = membrane.handles.count, count < Membrane.ballLimit(config),
              case let s = Double(count + 1) * Membrane.ballSpacing * membrane.size, s <= membrane.rangeA.length {
            let middle = membraneGap(a, membrane.rangeA.start + s, b, membrane.rangeB.start + s).middle
            membrane.handles.append(veil.insert(position: middle, radius: membrane.ballRadius,
                                                branch: membrane.id, node: count))
        }
    }

    /// Ends membranes that have faded away.
    func loseMembranes(_ ids: [Int]) {
        for id in ids {
            let membrane = self.membrane(id: id)!
            // Nothing is left by now but rounding.
            economy.membranes.burned += membrane.energy
            economy.membranes.lost += 1
            for branch in [membrane.branchA, membrane.branchB].compactMap({ self.branch(id: $0) }) {
                restFromMembranes(branch)
            }
            record(.lost, of: membrane, branch(id: membrane.branchB)!)
        }
        removeMembranes(ids)
    }

    /// `b` is the membrane's `branchB`, at whose end of the free edge the event is placed.
    private func record(_ change: BioEvent.MembraneChange.Change, of membrane: Membrane, _ b: Branch) {
        events.record(.membrane, time: time, branch: b, magnitude: membrane.size,
                      at: b.sample(at: membrane.rangeB.end).position,
                      membrane: .init(id: membrane.id, change: change))
    }
}

extension Membrane {
    /// Distance between balls, at size 1, and how many there are at most: enough for the
    /// longest that `SimConfig.membraneLength` allows by default, and in lives with a `Succession` for any length.
    static let ballSpacing = 1.5
    static func ballLimit(_ config: SimConfig) -> Int {
        config.succession == nil ? 8 : max(8, Int(config.membraneLength / ballSpacing))
    }
    /// Young and failing membranes are hardly in the way.
    var ballRadius: Double { 0.4 * size * vitality }
}
