import Foundation
import simd

/// Developmental state (SPEC §18).
///
/// The numbers are in every save: never change one or give it to another state.
public enum LifeState: UInt8, Codable, CaseIterable {
    /// Has not yet reached its first milestone.
    case embryonic = 0
    case growing = 1
    /// Growing into open space.
    case exploratory = 2
    /// At rest, sound, and supporting living children.
    case mature = 3
    /// Mature, old enough to have consolidated, and stout.
    case structural = 4
    /// At rest after its closing spiral, or as a bud that has not begun to grow.
    case dormant = 5
    /// Failing from age or want.
    case senescent = 6
    case dead = 7
    /// Thinning and withdrawing toward its base.
    case decaying = 8
    /// A centre of regeneration that has not yet reached its first milestone.
    case regenerating = 9
}

/// Where a limb was lost.
public struct Scar: Codable, Equatable {
    public let s: Double
    /// Unit vector in which the limb had left.
    public let direction: SIMD3<Double>
    public let radius: Double
    public let time: Double

    func write(to writer: inout ByteWriter) {
        writer.put(s)
        writer.put(direction)
        writer.put(radius)
        writer.put(time)
    }
}

extension Scar {
    init(reading reader: inout ByteReader) throws {
        self.init(s: try reader.double(), direction: try reader.vector3(), radius: try reader.double(),
                  time: try reader.double())
    }
}

extension Branch {
    static let scarLimit = 12

    /// Closing or closed vigour thresholds.
    static let closingVigor = 0.3
    /// Below this outlook a tip gives up growing while it still has reserves. Tips differ,
    /// so that a shortage never stops all of them at once, and main limbs, which the
    /// whole body feeds, are not easily put off.
    fileprivate var patience: Double {
        (0.3 + 0.3 * Double(identity >> 40) / Double(1 << 24)) * (1 - scale)
    }
    fileprivate static let failingVigor = 0.25
    static let fatalVigor = 0.05
    /// Velocity changes in this many steps, so that branches in full vigour keep exactly
    /// their full velocity.
    fileprivate static let gears = 8.0

    /// Its place is free again. A limb leaves a scar there, but a bud had no tissue to lose.
    fileprivate func letGo(of child: Branch) {
        if child.length > 0 {
            if scars.count == Self.scarLimit { scars.removeFirst() }
            scars.append(Scar(s: child.attachS, direction: child.base.frame.tangent, radius: child.radius,
                              time: child.diedAt ?? 0))
        }
        children.removeAll { $0 == child.id }
        taper.vacateSupport(of: child.childOrdinal)
    }
}

extension Organism {
    /// Brings vigour, glow and the like up to date with the accounts.
    func adjustAttributes(for duration: Double) {
        let onYolk = economy.yolk > 0
        var living = 0, tips = 0
        for branch in branches where branch.isLiving {
            adjustAttributes(of: branch, for: duration, onYolk: onYolk)
            // What only stands there until it is forgotten takes no room from the others.
            if !branch.isOnTheWayOut { living += 1 }
            if branch.isGrowing { tips += 1 }
        }
        economy.pressure = (Double(living) / Double(config.maxLiving), Double(tips) / Double(config.maxActiveTips),
                            Double(branches.count) / Double(config.maxRetained))
    }

    /// Growth, rest, age and death follow from each branch's vigour.
    func live() {
        var living = 0, fused = 0
        for branch in branches where branch.isLiving {
            living += 1
            if branch.fusedTo != nil { fused += 1 }
        }
        // The last axis that leads goes on through hunger and age, or there would soon be none. Only one that has resigned does not: it
        // no longer counts as leading, and the front of withering waits until another limb has borne an heir.
        var leaders = config.succession == nil ? 0 : self.leaders
        var changed: [Branch] = []
        for branch in branches where branch.isLiving {
            let before = (branch.state, branch.fusedTo, branch.isEngulfed)
            defer { if before != (branch.state, branch.fusedTo, branch.isEngulfed) { changed.append(branch) } }
            if branch.feeder?.isCollapsing == true { branch.isCollapsing = true }
            // A falling limb tears loose from what its twigs had joined. Otherwise they
            // would live on by that, and the limb could never finish dying.
            if branch.isCollapsing { branch.fusedTo = nil }
            if branch.isBud {
                tend(branch)
            } else if branch.isAtRest {
                lookAround(branch)
                rest(branch)
            } else if branch.endures(config) {
                // It may take long to reach the next place where it would look around by itself.
                lookAround(branch)
                pace(branch)
            } else if branch.isLeading {
                lookAround(branch)
                let led = branch.isInTheLead
                pace(branch, isLast: led && leaders == 1)
                if led, !branch.isInTheLead { leaders -= 1 }
                waste(branch)
            } else {
                if fuse(branch, fused: fused, living: living) { fused += 1; continue }
                pace(branch)
                waste(branch)
            }
        }
        if !changed.isEmpty { markChanged(changed) }
    }

    private func adjustAttributes(of branch: Branch, for duration: Double, onYolk: Bool) {
        func approach(_ value: inout Double, _ target: Double, over time: Double) {
            value += (target - value) * (1 - exp(-duration / time))
        }
        approach(&branch.vigor, min(1, branch.energy / (Branch.comfort * branch.capacity(config))), over: 20)
        let size = branch.scale * duration * config.growthCost
        let throughput = branch.ledger.throughput / size
        approach(&branch.glow, min(1, (branch.ledger.work + 0.3 * branch.ledger.throughput) / size), over: 10)
        // Phases start apart and advance at each branch's own pace.
        branch.pulsePhase = (branch.pulsePhase + branch.pulseVelocity * duration)
            .truncatingRemainder(dividingBy: 2 * .pi)
        let temperament = 0.7 + 0.6 * Double(branch.identity & 0xFFFF) / 0xFFFF
        approach(&branch.pulseVelocity, temperament * (0.2 + 1.8 * throughput / (1 + throughput)), over: 30)
        if !onYolk { approach(&branch.energyFlow, 0.85 + 0.3 * throughput / (0.7 + throughput), over: 60) }
        let age = (time - branch.bornAt) / branch.metabolism.lifespan
        branch.porosity = 0.85 * (1 - exp(-0.7 * age - branch.damage))
    }

    /// A growing branch keeps the pace its vigour allows, or closes.
    private func pace(_ branch: Branch, isLast: Bool = false) {
        let endures = branch.endures(config) || isLast && !branch.isCollapsing
        if !endures, branch.closingLength == nil,
           branch.vigor < Branch.closingVigor || branch.outlook < branch.patience || branch.isCollapsing || branch.hasResigned
               || branch.senescence(at: time) > 1 || branch.hasReachedOut(config) {
            branch.close(config: config, open: branch.inclinesToOpen(config))
        }
        let full = branch.fullVelocity * (branch.endures(config) ? config.founderPace(atLength: branch.length) : 1)
        let present = min((branch.velocity / full * Branch.gears).rounded(), Branch.gears)
        let wanted = branch.closingLength != nil ? 4
            : min(max((min((branch.vigor - 0.2) / 0.4, branch.outlook / 0.6 + branch.scale) * Branch.gears).rounded(), 1),
                  Branch.gears)
        setVelocity(full * (present + min(max(wanted - present, -1), 1)) / Branch.gears, of: branch)
        if branch.milestoneCount > 0 { branch.state = branch.isCrowded ? .growing : .exploratory }
    }

    /// A closing branch has reached the end of its spiral.
    func settle(_ branch: Branch) {
        halt(branch)
        events.record(.dormancy, time: time, branch: branch, at: branch.sample(at: branch.length).position)
    }

    private func halt(_ branch: Branch) {
        setVelocity(0, of: branch)
        branch.isAtRest = true
        branch.state = .dormant
    }

    /// Resting tips and the founder's find out now and then whether other limbs have grown over them.
    private func lookAround(_ branch: Branch) {
        guard (branch.id + economy.turns) % 16 == 0 else { return }
        let tip = branch.sample(at: branch.length)
        var entries: [SpatialHash.Entry] = []
        tissue.collect(around: tip.position, reach: tip.radius, opaque: true, into: &entries)
        branch.examine(entries, tip: tip)
    }

    private func rest(_ branch: Branch) {
        let age = branch.senescence(at: time)
        let bearing = branch.ledger.livingChildren > 0
        if branch.abides {
            let consolidated = time - branch.bornAt > config.ageOfConsolidation / config.growthVelocity
            branch.state = !bearing ? .dormant : consolidated && branch.radius > 8 * branch.taper.tipRadius ? .structural : .mature
            return
        }
        if branch.vigor < Branch.failingVigor || age > 1 {
            branch.state = .senescent
        } else if bearing && branch.vigor > 0.4 {
            let consolidated = time - branch.bornAt > config.ageOfConsolidation / config.growthVelocity
            branch.state = consolidated && branch.radius > 8 * branch.taper.tipRadius ? .structural : .mature
        } else if branch.state == .senescent {
            branch.state = .dormant
        }

        // The founder never dies, so that there is always something to grow from. Where the lead passes on, that is the one from which
        // all others hang, until it gives way.
        guard branch.hasSuccession ? branch.feeder != nil || branch.isCollapsing : branch.parent != nil else { return }
        if bearing {
            if age > 1, branch.vigor < Branch.failingVigor, !branch.isCollapsing, !carriesLead(branch) {
                // Its base gives way, and all that it carries fails from the tips inward.
                branch.isCollapsing = true
                if branch.scale > 0.3 { events.record(.collapse, time: time, branch: branch) }
            }
        } else if branch.vigor < Branch.fatalVigor {
            die(branch)
        }
    }

    /// One that has given way does not first come to its end: it stops as soon as it has starved, and dies once nothing lives on it.
    /// That is no coming to rest, and is not reported as such.
    private func waste(_ branch: Branch) {
        guard branch.isWasting, !branch.abides else { return }
        halt(branch)
        if branch.ledger.livingChildren == 0 { die(branch) }
    }

    func die(_ branch: Branch) {
        branch.diedAt = time
        branch.state = .dead
        branch.isCollapsing = false
        branch.fusedTo = nil
        // What it had left and what its tissue took return to its surroundings.
        economy.environment.take(-branch.energy - branch.ledger.invested, at: branch.sample(at: branch.length).position)
        branch.energy = 0
        branch.vigor = 0
        branch.glow = 0
        branch.pulseVelocity = 0
        branch.energyFlow = 1
        economy.deaths += 1
        events.record(.death, time: time, branch: branch)
        if branch.length > 0, let mother = branch.mother {
            let share = branch.radius / max(mother.taper.radius(at: branch.attachS), branch.radius)
            mother.damage = min(1, mother.damage + 0.5 * share * share)
        }
    }

    /// Dead tissue stands for a while and then withdraws, children before parents. A limb that wastes away does so while it still
    /// lives, at once, from its tip to the outermost limb that stands on it. Should energy reach it again, this pauses until it has
    /// starved once more; what has withered stays so.
    func decay(for duration: Double) {
        if let dusk = config.succession?.dusk { return sink(for: duration, dusk: dusk) }
        let hurry = 1 + 4 * max(0, economy.pressure.retained - 0.7)
        let wave = config.succession == nil ? Surface.usualWave : Succession.wave
        var retired: [Branch] = [], changed: [Branch] = []
        /// The mother's tissue at the attachment outlasts the child's base. In lives with a `Succession` what lies beyond the child may
        /// go in any case.
        func hold(_ branch: Branch) {
            guard let mother = branch.mother, !branch.succeeds else { return }
            let toTip = mother.length > 0 ? mother.surface.shareToTip(at: branch.attachS) : 0
            let beyond = branch.hasSuccession ? (1 - toTip) / ((1 + wave) / wave) : 0
            mother.ledger.decayLimit = min(mother.ledger.decayLimit, max(beyond, branch.decay - toTip / ((1 + wave) / wave)))
        }
        for branch in branches.reversed() {
            guard branch.diedAt != nil || branch.isWasting else {
                if branch.hasSuccession {
                    hold(branch)
                    branch.ledger.decayLimit = 1
                }
                continue
            }
            if let mother = branch.feeder, mother.haste > branch.haste { branch.haste = mother.haste }
            let hurry = hurry * branch.haste
            if branch.length == 0 {
                // Of a bud there is nothing that could stand.
                branch.decay = 1
            } else if branch.decay > 0 && branch.hasSuccession
                        || branch.diedAt.map({ time - $0 > config.persistenceAfterDeath * (0.5 + branch.scale) / hurry }) ?? true {
                if !branch.isLiving, branch.state != .decaying {
                    branch.state = .decaying
                    changed.append(branch)
                }
                let progress = duration / (config.decayTime * branch.scale) * hurry
                branch.decay = max(branch.decay, min(branch.decay + progress, branch.ledger.decayLimit))
                branch.porosity = max(branch.porosity, branch.decay)
                branch.refresh(&tissue)
            }
            if branch.hasSuccession, branch.rear >= branch.length { branch.decay = 1 }
            if branch.decay >= 1, !branch.isLiving, branch.children.isEmpty, branch.hasWithered {
                retired.append(branch)
            } else {
                hold(branch)
            }
            branch.ledger.decayLimit = 1
        }
        if !retired.isEmpty {
            for branch in retired {
                branch.mother?.letGo(of: branch)
                if let mother = branch.mother { changed.append(mother) }
            }
            retire(retired)
        }
        if !changed.isEmpty { markChanged(changed) }
    }

    /// What has given way stands there in its full form with all that is on it, and is forgotten after `dusk` seconds, children before parents. Sooner only
    /// where there would be more than can be held.
    private func sink(for duration: Double, dusk: Double) {
        let hurry = 1 + 10 * max(0, economy.pressure.retained - 0.8)
        var retired: [Branch] = [], changed: [Branch] = [], bearing: Set<BranchID> = []
        for branch in branches.reversed() {
            let hasChildren = bearing.contains(branch.id)
            if branch.isCollapsing || !branch.isLiving { branch.decay = branch.length == 0 ? 1 : min(branch.decay + hurry * duration / dusk, 1) }
            if branch.decay >= 1, !hasChildren, branch.stump.map({ branch.rear >= min($0 + 1, branch.length) }) ?? true {
                if branch.isLiving { die(branch) }
                retired.append(branch)
            } else if let mother = branch.mother {
                bearing.insert(mother.id)
            }
        }
        guard !retired.isEmpty else { return }
        for branch in retired {
            branch.mother?.letGo(of: branch)
            if let mother = branch.mother { changed.append(mother) }
        }
        retire(retired)
        let gone = Set(retired.map(\.id))
        markChanged(changed.filter { !gone.contains($0.id) })
    }

    /// Tells observers of gradual changes once they could notice them. Single events, such
    /// as a change of state, are reported in the step in which they happen.
    func report() {
        var changed: [Branch] = []
        for branch in branches {
            let now = SIMD8<Float>(Float(branch.glow), Float(branch.vigor), Float(branch.damage),
                                   Float(branch.porosity), Float(5 * branch.decay), Float(branch.pulseVelocity / 2),
                                   0, 0)
            guard simd_reduce_max(simd_abs(now - branch.reported)) > 0.05 else { continue }
            branch.reported = now
            changed.append(branch)
        }
        if !changed.isEmpty { markChanged(changed) }
    }
}
