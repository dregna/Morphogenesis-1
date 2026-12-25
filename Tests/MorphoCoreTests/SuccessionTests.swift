import Foundation
@testable import MorphoCore
import simd
import Testing

/// Lives without a centre, see `Succession`. They are in the making: this holds the prototype to what the design promises.
struct SuccessionTests {
    /// Lives by earlier rules know nothing of any of this.
    @Test func earlierRulesHaveNoSuccession() throws {
        for config in [SimConfig(), .standard] {
            #expect(config.succession == nil)
            let text = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
            #expect(!text.contains("succession"))
        }
        let copy = try JSONDecoder().decode(SimConfig.self, from: JSONEncoder().encode(SimConfig.endless))
        #expect(copy == .endless)
    }

    /// Digests taken with the code from before there was a succession.
    @Test(arguments: [(SimConfig(), 0x1fd0_06f1_18c7_aad4), (SimConfig.standard, 0xbcfa_1a60_688b_5ef0)] as [(SimConfig, UInt64)])
    func earlierLivesAreTheSameToTheBit(config: SimConfig, digest: UInt64) {
        let organism = Organism(seed: 396_631_521, config: config)
        organism.advance(ticks: 10_000)
        #expect(organism.stateDigest() == digest)
    }

    @Test func thereIsFoodEverywhere() {
        let environment = Environment(config: .endless), bounded = Environment(config: .standard)
        var richest = 0.0
        for k in 0..<200 {
            let far = SIMD3(1e5 + 7 * Double(k), -3e4, 2e5)
            richest = max(richest, environment.availability(at: far, time: 0))
            #expect(bounded.availability(at: far, time: 0) == 0)
        }
        #expect(richest > 0.5)
    }

    @Test func linesOfHeirsDoNotDriftAway() {
        var genome = Genome(), random = RandomStream(seed: 5, label: "growth"), furthest = 0.0
        for _ in 0..<5000 {
            genome = genome.inheritedByHeir(using: &random, intensity: 1).0
            furthest = max(furthest, Trait.allCases.map { abs(genome[$0] - 1) }.max()!)
        }
        #expect(furthest > 0.05 && furthest < 0.35)
    }

    /// One life, watched closely while the lead passes on several times.
    @Test func theLeadPassesOnAndTheOldWithers() {
        let organism = Organism(seed: 1, config: .endless), config = organism.config
        var leads: [BranchID] = [0], milestones: [BranchID: Int] = [:], heirs = 0
        var before: [BranchID: [Double]] = [:], lastSeen: [BranchID: (Double, Bool)] = [:]
        let frontStep = config.succession!.pace * config.growthVelocity * Double(config.economyInterval) * config.timeStep
        // The last that can be left of a withered limb: a horn as long as the front goes in one step, and beyond its stump a rounded
        // end no longer than that, see `Surface.radius` and `Surface.stubLength`.
        let lastBit = stride(from: 0, through: 1, by: 0.01).map { x in
            (config.growthRadius + Surface.hornSlope * frontStep * (1 + x)) * (1 - x * x * (3 - 2 * x))
        }.max()!
        #expect(lastBit < 0.23)
        while organism.time < 4400 {
            let known = organism.branches.last!.id, then = organism.time
            organism.advance(ticks: config.economyInterval)
            // Only what has come to its end comes to rest, and not what stops short of it because it has starved.
            for event in organism.events.recent.reversed().prefix(while: { $0.time > then }) where event.kind == .dormancy {
                let limb = organism.branch(id: event.branch)!
                #expect(limb.length == limb.closingLength, "limb \(limb.id) is said to rest at \(organism.time)")
            }
            let root = organism.root
            if root.id != leads.last { leads.append(root.id) }
            // Nothing vanishes that could be seen, but for the last bit of a horn over which the front of withering goes in one step.
            for (id, (thick, isHead)) in lastSeen where organism.branch(id: id) == nil {
                #expect(thick < 0.03 || isHead && thick < lastBit, "limb \(id) was \(thick) thick when it was last seen")
            }
            lastSeen = [:]
            for branch in organism.branches where !branch.isLiving { lastSeen[branch.id] = (branch.nodeRadii.max() ?? 0, branch.mother == nil) }

            var radii: [BranchID: [Double]] = [:], heads: Set<BranchID> = []
            for branch in organism.branches {
                if branch.isLiving {
                    // All that live hang together: whichever way one goes back, it ends at the same limb.
                    var head = branch
                    while let mother = head.mother { head = mother }
                    heads.insert(head.id)
                    if let mother = branch.mother { #expect(mother.isLiving || branch.succeeds, "limb \(branch.id) lives on what is dead") }
                    // No tissue is there without that on which it stands.
                    if let mother = branch.mother, !branch.succeeds { #expect(mother.rear < branch.attachS) }
                }
                if branch.id > known, let mother = branch.mother {
                    #expect(simd_distance(branch.base.position, mother.sample(at: branch.attachS).position) < 1e-9)
                    if branch.isLeading {
                        heirs += 1
                        #expect(branch.scale == config.heirScale(ofParent: mother.scale))
                        // Only need opens a centre on another limb that is to lead.
                        #expect(mother.isLeading || branch.isRegeneration)
                        if !branch.isRegeneration {
                            let unit = config.expressed(by: mother.genome).fibonacciUnit * mother.scale
                            #expect(abs(branch.attachS - unit * Fibonacci.value(5 + branch.childOrdinal)) < 1e-9)
                            #expect(5 + branch.childOrdinal >= config.succession!.heirIndex)
                        }
                    }
                }
                milestones[branch.id] = max(milestones[branch.id] ?? 0, branch.milestoneCount)
                guard branch.isLeading else { continue }
                // Tissue narrows gradually.
                let now = stride(from: 0, through: branch.length, by: 2).map { branch.surfaceRadius(at: $0) }
                if let old = before[branch.id] {
                    for (a, b) in zip(old, now) { #expect(b > a - 0.35, "limb \(branch.id) leaps from \(a) to \(b)") }
                }
                radii[branch.id] = now
            }
            #expect(heads.count == 1, "the living hang on \(heads.sorted()) at \(organism.time)")
            before = radii
        }
        #expect(leads.count >= 4)
        #expect(leads == leads.sorted())
        #expect(organism.branch(id: 0) == nil, "nothing is left of the beginning")
        #expect(heirs >= leads.count)
        #expect(milestones[0]! >= 7)
        #expect(organism.stats.living > 500)
        #expect(organism.root.nodes[0].birth > 0)
    }

    /// An axis that gives way does not stand bare until the last limb on it is dead: once it has starved it withers from its tip inward,
    /// as far as nothing living stands on it, and what lives keeps its hold.
    @Test func whatFallsWithersFromTheTip() {
        let organism = Organism(seed: 1, config: .endless), config = organism.config
        var fell: [BranchID: Double] = [:], starved: [BranchID: Double] = [:], bare: Set<BranchID> = [], begun: [Double] = [], late: [Double] = [], gone: [Double] = [], held = 0
        while organism.time < 3800 {
            organism.advance(ticks: 5 * config.economyInterval)
            for axis in organism.branches where axis.isLeading && axis.length > 40 {
                if axis.isCollapsing, fell[axis.id] == nil { fell[axis.id] = organism.time }
                guard fell[axis.id] != nil else { continue }
                if axis.vigor < Branch.fatalVigor, starved[axis.id] == nil {
                    starved[axis.id] = organism.time
                    // Nothing lived on it any more, so it died in the same step.
                    if !axis.isLiving { bare.insert(axis.id) }
                }
                if axis.decay > 0, let since = starved[axis.id], since >= 0 {
                    // One that has died stands as long as any dead limb of its scale.
                    let rest = bare.contains(axis.id) ? config.persistenceAfterDeath * (0.5 + axis.scale) / config.succession!.haste : 0
                    begun.append(organism.time - since)
                    late.append(organism.time - since - rest)
                    starved[axis.id] = -1
                }
                guard axis.decay > 0, axis.isLiving else { continue }
                for id in axis.children {
                    guard let child = organism.branch(id: id), child.isLiving, child.decay == 0, axis.rear < 0 || child.attachS > axis.rear + 40 else { continue }
                    held += 1
                    #expect(axis.surfaceRadius(at: child.attachS) > 0.97 * axis.taper.radius(at: child.attachS), "limb \(id) loses its hold")
                }
            }
            for (id, since) in fell.sorted(by: { $0.key < $1.key }) where organism.branch(id: id) == nil {
                gone.append(organism.time - since)
                fell[id] = nil
            }
        }
        #expect(begun.count >= 3 && gone.count >= 3 && held > 0, "\(begun) \(gone) \(held)")
        // Limbs at the very tip hold it for a while; before, it took 400 s and more.
        #expect(late.max()! < 60 && late.count > bare.count, "\(begun) \(late)")
        #expect(gone.max()! < 800, "\(gone)")
    }

    /// Where the front of withering has passed, no limb opens, though places are vacant there. Nor do those places stand in the way of
    /// new ones further on.
    @Test(arguments: [false, true]) func nothingOpensBehindTheFront(isFullAhead: Bool) {
        func bear(on axis: Branch, of organism: Organism) -> [Double] {
            let known = Set(axis.children)
            for _ in 0..<40 {
                axis.energy = axis.capacity(organism.config)
                organism.openCentre(on: axis)
            }
            return axis.children.filter { !known.contains($0) }.compactMap { organism.branch(id: $0)?.attachS }
        }
        // Where there is room and food for limbs, as the same life shows while the front is not there yet.
        let twin = Organism(seed: 3, config: .endless)
        twin.advance(ticks: 9000)
        let open = bear(on: twin.root, of: twin).filter { $0 < 0.6 * twin.root.length }
        #expect(open.count > 3)

        let organism = Organism(seed: 3, config: .endless)
        organism.advance(ticks: 9000)
        let axis = organism.root
        axis.rear = open.max()! + 0.5
        // As in `wither`: what has withered leaves its room.
        axis.refresh(&organism.tissue)
        // More places than one limb may have by its length.
        for k in 0..<60 {
            axis.taper.addSupport(for: 1000 + k, attachS: open[k % open.count] + 0.001 * Double(k))
            axis.taper.vacateSupport(of: 1000 + k)
        }
        // Ahead of the front nothing is vacant; and in one case there are as many limbs as there may be.
        for (k, place) in axis.taper.supports.enumerated() where place.child == nil && place.attachS >= axis.rear {
            axis.taper.addSupport(for: 2000 + k, attachS: place.attachS)
        }
        if isFullAhead {
            for k in 0..<60 { axis.taper.addSupport(for: 3000 + k, attachS: axis.rear + (axis.length - axis.rear) * Double(k + 1) / 62) }
        }
        let born = bear(on: axis, of: organism)
        #expect(born.allSatisfy { $0 >= axis.rear }, "\(born) of \(axis.length), front at \(axis.rear)")
        #expect(born.isEmpty == isFullAhead, "\(born)")
    }

    /// The body between two passings of the lead: rich in limbs, some of them stout, and with nothing that hangs free. Each look is one
    /// of those every 10 s from 1500 s on, or one of those every 100 s where the volume is measured.
    @Test func theBodyIsRichAndHoldsTogether() {
        let organism = Organism(seed: 396_631_521, config: .endless)
        var tissue: [BranchID: [Double]] = [:], lastPlaces: [BranchID: [Double]] = [:]
        var density = 0.0, stout = 0.0, looks = 0.0, living: [Double] = [], hungry = 0.0, width = 0.0
        while organism.time < 3500 {
            organism.advance(ticks: 100)
            expectNothingHangsFree(organism)
            // No structure thins, whatever grows, stops or loads it. Decay and withering are apart from this, see `Surface`.
            var now: [BranchID: [Double]] = [:]
            for branch in organism.branches where branch.isLiving && branch.length > 0 {
                now[branch.id] = stride(from: 0, through: branch.length, by: max(0.1, branch.length / 40)).map { $0 }
            }
            for (id, radii) in tissue {
                guard let branch = organism.branch(id: id), branch.isLiving, let places = lastPlaces[id] else { continue }
                for (s, radius) in zip(places, radii) {
                    #expect(branch.taper.radius(at: s) > 0.999 * radius, "limb \(id) thins from \(radius) at \(s) of \(branch.length)")
                }
            }
            lastPlaces = now
            tissue = Dictionary(uniqueKeysWithValues: now.map { id, places in (id, places.map(organism.branch(id: id)!.taper.radius)) })
            guard organism.time > 1500 else { continue }
            living.append(Double(organism.stats.living))
            if organism.root.vigor <= 0.6 { hungry += 1 }
            guard organism.tick % 1000 == 0 else { continue }
            looks += 1
            let places = organism.branches.flatMap { organism.outline(of: $0) }.filter { $0.w > 0 }
            for k in 0..<3 { width = max(width, Double(places.map { $0[k] }.max()! - places.map { $0[k] }.min()!)) }
            var beside = 0.0, axes = 0.0
            for branch in organism.branches where branch.isLiving {
                if branch.scale > 0.75 { axes += branch.standingLength } else { beside += 1 }
                if (0.35...0.75).contains(branch.scale) {
                    stout += branch.nodeRadii.reduce(0) { $0 + .pi * $1 * $1 * branch.nodeSpacing }
                }
            }
            density += beside / axes
        }
        // The oldest axis has enough to clothe itself for most of the time, see `Organism.regenerate`.
        #expect(hungry / Double(living.count) < 0.35)
        // Places 200 apart are one to `Environment`, so the body has to be narrower.
        #expect(width < 200)
        #expect(density / looks > 6)
        #expect(stout / looks > 9000)
        // When a great side goes, the rest is well under way, and what is left is still a body.
        #expect(living.min()! > 1400 && living.min()! > 0.4 * living.reduce(0, +) / Double(living.count))
    }

    /// A limb without tissue under its base, a stump whose joint has withered, or tissue on both sides of a gap.
    private func expectNothingHangsFree(_ organism: Organism) {
        for branch in organism.branches {
            let radii = branch.nodeRadii
            guard let first = radii.firstIndex(where: { $0 > 0.03 }), let last = radii.lastIndex(where: { $0 > 0.03 }) else { continue }
            #expect(!radii[first...last].contains { $0 < 0.01 }, "limb \(branch.id) is broken at \(organism.time)")
            if let mother = branch.mother {
                // The horn of the withering takes a sixth of the mother's radius where it is as wide as she is. For the rest a joint is
                // as stout as what it holds.
                let base = branch.surfaceRadius(at: 0), joint = mother.surfaceRadius(at: branch.attachS)
                #expect(base < 0.03 || base <= 1.25 * joint, "limb \(branch.id), \(base) thick, hangs on \(joint) at \(organism.time)")
            } else if !branch.isLiving {
                #expect(branch.successor.map(branch.children.contains) ?? false, "a rest of \(branch.id) hangs free at \(organism.time)")
            }
        }
    }

    /// Descent does not end where an heir is let go, though it then has no parent any more. In a life the last of the limb that it
    /// stood on goes in that same step, so this looks in between: when the front has passed, and before what has withered is cleared away.
    @Test func historyGoesOnPastAnHeirThatWasLetGo() throws {
        var config = SimConfig.endless
        // By the same rules, but limbs last for less and the body is small.
        config.maxLiving = 300
        (config.succession!.span, config.succession!.notice, config.succession!.foresight) = (900, 300, 400)
        let organism = Organism(seed: 1, config: config)
        let turn = Double(config.economyInterval) * config.timeStep
        let step = config.succession!.pace * config.growthVelocity * turn
        var seen = false
        while !seen, organism.time < 4000 {
            organism.advance(ticks: config.economyInterval)
            for head in organism.branches where head.mother == nil && !head.mutations.isEmpty {
                guard let id = head.successor, let heir = organism.branch(id: id), heir.attachS - head.rear < 2 * step else { continue }
                organism.wither(for: 2 * turn)
                guard heir.parent == nil else { continue }
                let before = organism.mutationHistory(of: head.id).map(\.branch)
                #expect(before.contains(head.id))
                #expect(organism.mutationHistory(of: heir.id).map(\.branch) == before + heir.mutations.map { _ in heir.id })
                for child in heir.children { #expect(organism.mutationHistory(of: child).map(\.branch).starts(with: before)) }
                seen = true
            }
        }
        #expect(seen, "no heir of a mutated limb was let go")
    }

    /// However soon beyond a joint a limb ends, the joint holds what it carries, and the end is round. Limbs of earlier lives narrow there.
    @Test(arguments: [(0.02, 1.1), (0.13, 1.1), (0.19, 1.34), (0.5, 0.8), (1.5, 0.8), (6, 0.8)])
    func aJointHoldsTheChildAndTheEndIsRound(beyond: Double, child: Double) {
        func limb(_ config: SimConfig) -> Taper {
            var taper = Taper(scale: 0.4, config: config)
            taper.length = 2 + beyond
            taper.addSupport(for: 0, attachS: 2)
            while taper.strengthen(consolidation: 1, area: { _ in pow(child, config.pipeExponent) }) {}
            #expect(taper.radius(at: taper.length) == taper.tipRadius)
            let radii = (0...400).map { taper.radius(at: taper.length * Double($0) / 400) }
            #expect(zip(radii, radii.dropFirst()).allSatisfy { $0 >= $1 - 1e-12 })
            return taper
        }
        let taper = limb(.endless)
        #expect(child <= 1.25 * taper.radius(at: 2))
        // It is round at the end: well on its way in at a quarter of the stretch beyond the joint.
        if beyond > 0.1 { #expect(taper.radius(at: 2 + 0.75 * beyond) < 0.9 * taper.radius(at: 2)) }
        // Where that stretch is short, the narrowing begins before the joint, about a radius from the end.
        if beyond < 0.5 * child { #expect(taper.radius(at: 2) < 0.95 * taper.radius(at: taper.length - child)) }
        if beyond < 0.15 * child {
            let share = taper.radius(at: 2) / child, halfway = taper.radius(at: 2 + beyond / 2) / child
            #expect(share > 0.85 && share < 0.91 && halfway > 0.6 && halfway < 0.72, "\(share) \(halfway)")
        }
        if beyond < child { #expect(limb(.standard).radius(at: 2) < 0.75 * child) }
    }

    /// Neither as the limb grows on beyond the joint, nor as its child grows stouter, does it thin anywhere.
    @Test func nothingThinsALimbAboutAJoint() {
        let config = SimConfig.endless
        var taper = Taper(scale: 0.4, config: config)
        taper.length = 2.001
        taper.addSupport(for: 0, attachS: 2)
        var before: [Double] = []
        func look(_ what: String) {
            let radii = (0...300).map { taper.radius(at: min(Double($0) / 100, taper.length)) }
            #expect(zip(before, radii).allSatisfy { $0 <= $1 + 1e-12 }, "\(what) thins a limb of \(taper.length)")
            before = radii
        }
        var child = 0.1
        for step in 0..<300 {
            if step % 3 == 0 { child += 0.02 }
            while taper.strengthen(consolidation: 1, area: { _ in pow(child, config.pipeExponent) }) {}
            look("a load")
            let end = taper.length
            taper.length += step < 100 ? 0.002 : 0.03
            // Beyond the former end there is only more.
            before = before.enumerated().map { Double($0.offset) / 100 <= end ? $0.element : 0 }
            look("growth")
        }
    }

    /// A leading axis gathers all along its length, so its tip costs no more the longer it is.
    @Test func anAxisIsItsOwnSource() {
        let organism = Organism(seed: 3, config: .endless)
        organism.advance(ticks: 6000)
        for branch in organism.branches {
            #expect(organism.supplyDistance(of: branch) == (branch.isLeading ? 0 : branch.axisDistance + branch.standingLength))
        }
    }

    /// What a limb far out on an axis is given does not depend on where the axis began: that end will not last.
    @Test func anAxisFeedsAllThatStandsOnItAlike() {
        let organism = Organism(seed: 3, config: .endless), bounded = Organism(seed: 3, config: .standard)
        for life in [organism, bounded] { life.advance(ticks: 6000) }
        for branch in organism.branches where branch.mother?.isLeading == true {
            #expect(organism.arrival(at: branch, along: branch.mother!) == 1)
        }
        for branch in organism.branches + bounded.branches {
            // Vessels without an end are for axes alone, and nothing arrives that was not sent.
            guard let mother = branch.mother, !mother.isLeading else { continue }
            let life = mother.hasSuccession ? organism : bounded
            #expect(branch.attachS == 0 || life.arrival(at: branch, along: mother) < 1)
        }
    }

    /// Decay begins at the tip, and the base stands until three quarters of the time are over. Limbs of earlier lives thin more evenly.
    @Test func aLimbWithdrawsFromTheTipInward() {
        func left(_ decay: Double, at s: Double, wave: Double) -> Double { 1 - Surface.localDecay(decay, at: s, length: 40, wave: wave) }
        #expect(left(0.25, at: 40, wave: Succession.wave) == 0)
        #expect(left(0.74, at: 0, wave: Succession.wave) == 1)
        #expect(left(0.5, at: 40, wave: Surface.usualWave) > 0.1 && left(0.5, at: 0, wave: Surface.usualWave) < 1)
        #expect(left(1, at: 0, wave: Succession.wave) == 0)

        // In life: from when a great limb begins to decay until it is gone, and whether it shortens all the while.
        let organism = Organism(seed: 1, config: .endless)
        // What is dead stands for a while before it decays, but what gives way may begin at once, even while it lives, and then waits for
        // the limbs on it, which do stand. So how long it lingers counts for both from when a dead limb would begin.
        var begun: [BranchID: Double] = [:], due: [BranchID: Double] = [:], length: [BranchID: Double] = [:]
        var times: [Double] = [], lingers: [Double] = []
        while organism.time < 3200 {
            organism.advance(ticks: organism.config.economyInterval)
            for branch in organism.branches where branch.decay > 0 && branch.decay < 1 && branch.scale > 0.6 && branch.length > 20 && branch.stump == nil {
                if begun[branch.id] == nil { begun[branch.id] = organism.time }
                if let diedAt = branch.diedAt {
                    due[branch.id] = max(begun[branch.id]!, diedAt + organism.config.persistenceAfterDeath * (0.5 + branch.scale) / branch.haste)
                }
                let standing = Double(branch.nodeRadii.lastIndex { $0 > 0.03 } ?? 0) * branch.nodeSpacing
                #expect(standing <= length[branch.id, default: .infinity])
                length[branch.id] = standing
                // The base is whole for as long as more than a third stands.
                let sound = Surface(taper: branch.taper, hasHorn: branch.surface.hasHorn, decay: 0, rear: branch.rear, worn: branch.surface.worn,
                                    isSeedling: branch.surface.isSeedling)
                if standing > 0.36 * branch.length {
                    #expect(branch.surfaceRadius(at: 0) > 0.98 * sound.radius(at: 0), "limb \(branch.id) thins all over")
                }
            }
            for (id, start) in begun.sorted(by: { $0.key < $1.key }) where organism.branch(id: id) == nil {
                times.append(organism.time - start)
                lingers.append(organism.time - (due[id] ?? start))
                begun[id] = nil
            }
        }
        #expect(times.count > 5)
        #expect(times.min()! > 200 && lingers.max()! < 600, "\(times) \(lingers)")
        // All in all, with what it waits for while it lives. The longest seen was 806 s, in the life of seed 2; here it is some 650 to 700 s.
        #expect(times.max()! < 900, "\(times)")
    }

    /// With hardly any axes in the lead the last one once starved, old and alone, and bore no heir: after 3600 s one limb was left.
    @Test func theLastAxisIsNotTheEnd() {
        var config = SimConfig.endless
        config.succession!.leaders = 2
        let organism = Organism(seed: 1, config: config)
        organism.advance(ticks: 36_000)
        #expect(organism.stats.living > 500 && organism.soundLeaders > 0)
    }

    /// A body moves on by some three million units in a year. The same body that far away, with the same water about it, must sense,
    /// touch and hang its sheets as it would have here.
    @Test func aLifeGoesOnAsWellFarAway() {
        // A multiple of the 200 units after which the cells of the water come again. The body then lies across a corner at which
        // eight blocks of the hash meet.
        let shift = SIMD3<Double>(59, -27, 5) * 51_200
        let lives = (0..<2).map { _ in Organism(seed: 1, config: .endless) }
        for life in lives { life.advance(ticks: 20_000) }
        lives[1].move(by: shift)
        #expect(lives[0].membranes.count > 20 && lives[0].fans.count > 20)
        let births = lives[0].events.count(of: .branch)
        for life in lives { life.advance(ticks: 1000) }
        #expect(lives[0].events.count(of: .branch) > births + 50)
        #expect(lives[0].branches.map(\.id) == lives[1].branches.map(\.id))
        #expect(lives[0].branches.map(\.contact) == lives[1].branches.map(\.contact))
        #expect(lives[0].membranes.map(\.id) == lives[1].membranes.map(\.id) && lives[0].fans.map(\.id) == lives[1].fans.map(\.id))
        #expect(zip(lives[0].membranes, lives[1].membranes).allSatisfy { abs($0.size - $1.size) < 1e-3 })
        let strays = zip(lives[0].branches, lives[1].branches).map {
            simd_distance($0.sample(at: $0.length).position + shift, $1.sample(at: $1.length).position)
        }
        #expect(strays.max()! < 1e-3)
    }

    @Test func theSameSeedGivesTheSameLife() {
        let lives = (0..<2).map { _ in Organism(seed: 3, config: .endless) }
        for life in lives { life.advance(ticks: 20_000) }
        #expect(lives[0].stateDigest() == lives[1].stateDigest())
    }
}

private extension Organism {
    /// The same body elsewhere, and what waves there are in the water along with it.
    func move(by shift: SIMD3<Double>) {
        for branch in branches {
            branch.move(by: shift)
            for (index, handle) in branch.tissueHandles.enumerated() {
                let node = index * Branch.tissueStride
                Self.replace(handle, in: &tissue, at: branch.line.station(node).position, branch: branch.id, node: node)
            }
        }
        for web in membranes {
            for (index, handle) in web.handles.enumerated() {
                Self.replace(handle, in: &veil, at: veil.position(of: handle) + shift, branch: web.id, node: index)
            }
        }
        for fan in fans {
            for (index, handle) in fan.handles.enumerated() {
                Self.replace(handle, in: &veil, at: veil.position(of: handle) + shift, branch: -fan.id, node: index)
            }
        }
        economy.environment.move(by: shift)
    }

    /// Whatever is put in after something was taken out gets the same handle.
    static func replace(_ handle: SpatialHash.Handle, in hash: inout SpatialHash, at place: SIMD3<Double>, branch: Int, node: Int) {
        let radius = hash.radius(of: handle)
        hash.remove(handle)
        #expect(hash.insert(position: place, radius: radius, branch: branch, node: node) == handle)
    }
}
