import Foundation
import simd

extension Organism {
    /// Membranes are tended in this many lots, on steps between the stages of a turn.
    static let membraneLots = 4
    /// Share of its capacity below which a branch gives nothing to membranes. At this
    /// level it still has the vigour to grow at full pace, so in a shortage membranes
    /// starve before any branch slows down on their account.
    static let membraneReserve = 0.45
    /// Seconds in which a membrane comes to full vitality.
    private static let membraneRise = 40.0

    /// Fastest change in the thickness of a sheet, as a share of its full thickness per
    /// second. Its tension may leap where a small one that has long rested has far to go.
    private static let membraneThinning = 0.03

    /// Distance between the places where a sheet is checked for a twist, at size 1.
    private static let membraneChecks = 0.5

    /// Seconds from one tending of a membrane to the next.
    private var membraneTurn: Double { Double(config.economyInterval) * config.timeStep }

    /// Tends the lot that is due at the present step, if any.
    func runMembranes() {
        let step = tick % config.economyInterval
        for lot in 0..<Self.membraneLots
        where step == (2 * lot + 1) * config.economyInterval / (2 * Self.membraneLots) {
            tendMembranes(lot: lot, for: membraneTurn)
            seekPartners(lot: lot)
        }
    }

    private func tendMembranes(lot: Int, for duration: Double) {
        var lost: [Int] = [], changed: [Int] = []
        for index in membranes.indices where Int(membranes[index].seed) % Self.membraneLots == lot {
            let a = branch(id: membranes[index].branchA)!, b = branch(id: membranes[index].branchB)!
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
        let isHeld = a.bearsMembranes && b.bearsMembranes
        membrane.age += duration
        membrane.size = max(membrane.size, membraneSize(a, membrane.rangeA.start, b, membrane.rangeB.start))
        // The stouter a web, the slower it lives: it comes, feeds, starves and goes slowly.
        let bulk = membrane.bulk, slowness = bulk.squareRoot()
        // Old tissue is dearer to keep, and in the end it fails.
        let age = membrane.age / (config.membraneLifespan * sqrt(membrane.size))
        let upkeep = config.membraneUpkeep * membrane.energy * duration * (1 + age * age) / bulk
        let paid = isHeld ? pay(upkeep, from: a, b, inFull: false) : 0
        economy.membranes.burned += paid
        // Met in full, rounding aside.
        let supply = !isHeld ? 0 : paid < upkeep * (1 - 1e-9) ? paid / upkeep : 1

        // What its branches fail to give it takes from its own tissue, and grows thinner.
        let eaten = min(membrane.energy, upkeep - paid)
        let left = membrane.energy > 0 ? 1 - eaten / membrane.energy : 1
        membrane.energy -= eaten
        economy.membranes.burned += eaten

        // One lean turn does no harm, and a stout web lives through a famine.
        membrane.nourishment += (supply - membrane.nourishment) * (1 - exp(-duration / (40 * bulk * bulk * slowness)))
        let nourishment = membrane.nourishment

        mend(&membrane, a, b, supply: supply, for: duration)

        // Up to a third of full condition is not enough to live on.
        let condition = nourishment * (1 - membrane.tear) * min(1, max(0, 2 - age))
        let prospect = isHeld ? min(max((condition - 0.3) / 0.7, 0), 1) : 0
        // One that starves takes twice as long to fade as one that has lost its hold.
        let fade = config.membraneFade * (isHeld ? 2 : 1) * slowness
        let risen = supply < 1 ? membrane.vitality * left
            : membrane.vitality + duration / (Self.membraneRise * slowness)
        var vitality = min(max(prospect, membrane.vitality - duration / fade), risen)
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
        if wanted > membrane.energy, pay(wanted - membrane.energy, from: a, b, inFull: true) <= 0 {
            // Then nothing is added in this turn, and it lives as far as there is tissue for it.
            (reach, width) = (membrane.rangeA.length, min(width, membrane.restWidth))
            let whole = membrane.substance(length: reach, width: width, vitality: 1, config: config)
            vitality = min(vitality, membrane.vitality, whole > 0 ? membrane.energy / whole : 1)
            wanted = min(membrane.energy, whole * vitality)
        }
        release(membrane.energy - wanted, to: a, b, at: membrane)
        membrane.energy = wanted
        if reach > membrane.rangeA.length {
            membrane.rangeA.end = membrane.rangeA.start + reach
            membrane.rangeB.end = membrane.rangeB.start + reach
            membrane.span = span
        }
        membrane.restWidth = width
        // One that could not even begin, as its branches have just run out, is lost at once.
        membrane.vitality = reach > 0 ? vitality : 0
        adjust(&membrane, age: age, for: duration)
        hang(&membrane, a, b)
    }

    /// Overstretched tissue tears, and heals at a price once the tension has eased.
    private func mend(_ membrane: inout Membrane, _ a: Branch, _ b: Branch, supply: Double,
                      for duration: Double) {
        if membrane.tension > 1 {
            membrane.tear = min(1, membrane.tear + (membrane.tension - 1) * duration / 15)
            if membrane.tear > 0.15, !membrane.isTorn {
                membrane.isTorn = true
                record(.torn, of: membrane, b)
            }
        } else if membrane.tear > 0, supply >= 1 {
            let healed = min(membrane.tear, duration / 90)
            let price = healed * membrane.energy / 2
            guard price == 0 || pay(price, from: a, b, inFull: true) > 0 else { return }
            economy.membranes.burned += price
            membrane.tear -= healed
        }
        if membrane.tear < 0.03 { membrane.isTorn = false }
    }

    /// How much longer a sheet of `length` could be after a turn, and how wide at its edge.
    /// Its two sides advance together, at no more than the pace of the slower tip. Asked
    /// before a membrane forms, for its first step, and then in every turn.
    func extend(_ kind: Membrane.Kind, size: Double, _ a: Branch, from startA: Double, _ b: Branch, from startB: Double,
                length: Double, span: Double) -> (length: Double, span: Double)? {
        let pace = kind == .frill ? 0.95 : config.membraneGrowth
        let room = min(a.length - 0.5 * a.scale - startA, b.length - 0.5 * b.scale - startB, config.membraneLength * size)
        let further = min(length + pace * min(a.fullVelocity, b.fullVelocity) * membraneTurn, room)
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
    private func adjust(_ membrane: inout Membrane, age: Double, for duration: Double) {
        func approach(_ value: inout Double, _ target: Double, over time: Double) {
            value += (target - value) * (1 - exp(-duration / time))
        }
        // Elastic when young.
        let elasticity = membrane.elasticity(of: self) / (1 + 0.5 * age * age)
        let strain = max(0, membrane.span / membrane.restWidth - 1)
        approach(&membrane.tension, min(2, strain / elasticity), over: 5)
        approach(&membrane.perforation,
                 min(0.9, 0.1 + 0.4 * min(1, age) + 0.15 * membrane.tension + 0.3 * membrane.tear
                    + 0.4 * (1 - membrane.nourishment)),
                 over: 40)
        let slack = min(max(0, 1 - membrane.span / membrane.restWidth), 1)
        let fullness = min(1, membrane.rangeA.length / (3 * membrane.size))
        approach(&membrane.ruffle, membrane.kind == .frill ? fullness * (0.55 + 0.45 * membrane.temperament) : 0.4 * slack,
                 over: 40)
        // It thickens with age, and is drawn thin where it is stretched.
        let body = (0.4 + 0.6 * min(1, 2 * age)) / (1 + 0.3 * membrane.tension)
        let full = config.membraneThickness * membrane.size, most = Self.membraneThinning * duration * full
        let target = full * body * membrane.vitality
        // Gradually, but never thicker than its vitality allows, so that none is left at the end.
        membrane.thickness = min(max(target, membrane.thickness - most), membrane.thickness + most,
                                 full * membrane.vitality)
    }

    // MARK: Accounts

    /// Takes `amount` from the two branches' stores above their reserve, as evenly as they
    /// can. Returns what they gave: `inFull`, all or nothing.
    private func pay(_ amount: Double, from a: Branch, _ b: Branch, inFull: Bool) -> Double {
        func spare(_ branch: Branch) -> Double {
            branch.bearsMembranes ? max(0, branch.energy - Self.membraneReserve * branch.capacity(config)) : 0
        }
        let (spareA, spareB) = (spare(a), spare(b))
        guard spareA + spareB >= amount || !inFull else { return 0 }
        let fromA = min(spareA, max(amount / 2, amount - spareB)), fromB = min(spareB, amount - fromA)
        a.energy -= fromA
        b.energy -= fromB
        economy.membranes.paid += fromA + fromB
        return fromA + fromB
    }

    /// Half of what a membrane was made of is used up in breaking it down. The rest goes to
    /// its branches, or to the surroundings where they are dead or full.
    private func release(_ energy: Double, to a: Branch, _ b: Branch, at membrane: Membrane) {
        guard energy > 0 else { return }
        economy.membranes.burned += energy / 2
        for branch in [a, b] {
            let room = branch.isLiving ? max(0, branch.capacity(config) - branch.energy) : 0
            let returned = min(energy / 4, room)
            branch.energy += returned
            economy.membranes.returned += returned
            economy.membranes.shed += energy / 4 - returned
            if returned < energy / 4 {
                economy.environment.take(returned - energy / 4, at: branch.line.landmark(near: membrane.rangeA.start))
            }
        }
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
        while case let count = membrane.handles.count, count < Membrane.ballLimit,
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
    /// longest that `SimConfig.membraneLength` allows by default.
    static let ballSpacing = 1.5
    static let ballLimit = 8
    /// Young and failing membranes are hardly in the way.
    var ballRadius: Double { 0.4 * size * vitality }

    /// What sets this one apart from others, 0 to 1.
    fileprivate var temperament: Double { Double(seed >> 8 & 0xFFFF) / 0xFFFF }
    /// The tension up to which it still spreads. Some go further than they can bear.
    fileprivate var daring: Double { 0.7 + 0.5 * temperament }

    fileprivate func elasticity(of organism: Organism) -> Double {
        let a = organism.branch(id: branchA)!, b = organism.branch(id: branchB)!
        return (a.metabolism.membraneElasticity + b.metabolism.membraneElasticity) / 2
    }

    /// What is reported once it has changed enough. The last two are in units of length.
    fileprivate var attributes: SIMD8<Float> {
        SIMD8(Float(tension), Float(perforation), Float(ruffle), Float(vitality), Float(tear), 0,
              Float(size), Float(thickness))
    }

    /// Shares by 0.05; lengths by 3 % of what was last reported, and thickness by no less
    /// than 2 % of what the sheet could have.
    fileprivate var hasNews: Bool {
        let now = attributes, change = simd_abs(now - reported)
        return simd_reduce_max(change.lowHalf) > 0.05 || max(change[4], change[5]) > 0.05
            || change[6] > 0.03 * reported[6] || change[7] > max(0.03 * reported[7], 0.001 * now[6])
    }
}
