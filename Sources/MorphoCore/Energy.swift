import Foundation
import simd

/// What a branch's own genome makes of the economy's prices.
struct Metabolism {
    let collectionRate, maintenanceCost, regenerationRate, lifespan: Double
    /// Inclination to form membranes, and how far they stretch before they tear.
    let membraneTendency, membraneElasticity: Double

    /// `config` is the branch's own, as its genome expresses it.
    init(scale: Double, identity: UInt64, config: SimConfig) {
        collectionRate = config.collectionRate * scale
        maintenanceCost = config.maintenanceCost * scale
        regenerationRate = config.regenerationRate * pow(scale, 1.5)
        membraneTendency = config.membraneDensity
        membraneElasticity = config.membraneElasticity
        // Individuals differ, so that limbs born together do not fail together.
        let constitution = 0.6 + 0.9 * Double(identity >> 20 & 0xFFFF) / 0xFFFF
        lifespan = config.lifespan * pow(scale, 0.8) * constitution
    }
}

/// A branch's accounts for the current turn of the economy. Only `settledLength`,
/// `invested` and `livingChildren` matter to the next.
struct Ledger {
    /// Energy per second that the branch would collect in the richest surroundings, and
    /// the energy that it did collect.
    var asked = 0.0
    var claim = 0.0
    /// Energy passing through, and what the branch and all beyond it still need.
    var pool = 0.0
    var need = 0.0
    var ownNeed = 0.0
    /// Energy used for growth and repair, and energy moved, this turn.
    var work = 0.0
    var throughput = 0.0
    var livingChildren = 0
    /// How far decay may go without letting go of a child that is still there.
    var decayLimit = 1.0
    /// Length already paid for.
    var settledLength = 0.0
    /// Energy that has gone into the tissue so far.
    var invested = 0.0

    init() {}

    mutating func open() {
        let (length, energy) = (settledLength, invested)
        self = Ledger()
        (settledLength, invested) = (length, energy)
    }

    /// Only these carry over from one turn to the next.
    func digest(into digest: inout StateDigest) {
        digest.add(settledLength)
        digest.add(livingChildren)
        digest.add(invested)
    }

    func write(to writer: inout ByteWriter) {
        writer.put(settledLength)
        writer.put(livingChildren)
        writer.put(invested)
    }

    init(reading reader: inout ByteReader) throws {
        settledLength = try reader.double()
        livingChildren = try reader.int(in: 0...Plausible.count, "living children")
        invested = try reader.double()
    }
}

/// State of the economy that belongs to no single branch.
struct Economy {
    var environment: Environment
    /// What is left of the seed's reserve.
    var yolk: Double
    /// Decides where and when growth centres open.
    var random: RandomStream
    /// Budgets in use, as of the latest turn, 0 to about 1.
    var pressure = (living: 0.0, tips: 0.0, retained: 0.0)
    var turns = 0
    /// Time of the latest turn.
    var time = 0.0
    /// Energy collected in the latest turn, per second.
    var income = 0.0
    var deaths = 0
    var mutations = 0
    var membranes = SheetAccounts()
    var fans = SheetAccounts()

    init(config: SimConfig) {
        environment = Environment(config: config)
        yolk = config.yolk
        random = RandomStream(seed: config.seed, label: "regeneration")
    }

    func digest(into digest: inout StateDigest) {
        for value in [yolk, pressure.living, pressure.tips, pressure.retained, time, income] { digest.add(value) }
        for value in [turns, deaths, mutations] { digest.add(value) }
        membranes.digest(into: &digest)
        fans.digest(into: &digest)
        random.digest(into: &digest)
        environment.digest(into: &digest)
    }

    func write(to writer: inout ByteWriter) {
        environment.write(to: &writer)
        for value in [yolk, pressure.living, pressure.tips, pressure.retained, time, income] { writer.put(value) }
        random.write(to: &writer)
        for value in [turns, deaths, mutations] { writer.put(value) }
        membranes.write(to: &writer)
        fans.write(to: &writer)
    }

    init(reading reader: inout ByteReader, config: SimConfig) throws {
        environment = try Environment(reading: &reader, config: config)
        yolk = try reader.double(in: 0...ByteReader.largest, "yolk")
        pressure = (try reader.double(), try reader.double(), try reader.double())
        time = try reader.double()
        income = try reader.double()
        random = try RandomStream(reading: &reader)
        turns = try reader.int(in: 0...Plausible.count, "turns")
        deaths = try reader.int(in: 0...Plausible.count, "deaths")
        mutations = try reader.int(in: 0...Plausible.count, "mutations")
        membranes = try SheetAccounts(reading: &reader)
        fans = try SheetAccounts(reading: &reader)
    }
}

extension Branch {
    /// Share of its capacity that a branch tries to keep in store.
    static let comfort = 0.7

    func capacity(_ config: SimConfig) -> Double { config.energyCapacity * scale }

    /// How much more tissue than a short twig a long limb has to keep and to live by.
    var girth: Double { 1 + 0.02 * standingLength / scale }

    /// Age in lifespans. The founder does not age: it is what everything else grows from.
    func senescence(at time: Double) -> Double {
        parent == nil && !hasSuccession || abides && !isBud ? 0 : (time - bornAt) / (metabolism.lifespan * endurance)
    }
}

extension Organism {
    /// Share of income, and of what passes through, that moves on toward the founder.
    private static let tithe = 0.25
    /// How much resting tissue collects, relative to a growing tip.
    private static let restingActivity = 0.9
    /// What the upkeep of a limb falls to at rest where limbs abide: it is wood by then.
    private static let restingUpkeep = 0.25

    /// The stages of a turn, in order. They fall on different steps, so that no single
    /// step bears the work of a whole turn.
    enum Stage: Int, CaseIterable {
        /// Energy is collected, spent and carried through the body (SPEC §17).
        case accounts
        /// Lifecycle, decay and regeneration act on the outcome.
        case life, decay, regeneration
    }

    /// Runs the stages that are due at the present step.
    func runEconomy() {
        let step = tick % config.economyInterval
        for stage in Stage.allCases where step == stage.rawValue * config.economyInterval / Stage.allCases.count {
            // The first turn begins once there is something to account for.
            guard economy.turns > 0 || stage == .accounts else { continue }
            let duration = Double(config.economyInterval) * config.timeStep
            switch stage {
            case .accounts:
                settleAccounts(for: duration)
                adjustAttributes(for: duration)
            case .life:
                if economy.yolk <= 0 { live() }
            case .decay:
                if economy.yolk <= 0 {
                    wither(for: duration)
                    decay(for: duration)
                }
            case .regeneration:
                if economy.yolk <= 0 { regenerate(for: duration) }
                report()
            }
        }
        if economy.turns > 0 {
            runMembranes()
            runFans()
        }
    }

    private func settleAccounts(for duration: Double) {
        economy.time = time
        economy.turns += 1
        if economy.yolk > 0 {
            liveOnYolk()
        } else {
            economy.environment.recover(for: duration)
            collect(for: duration)
            gather(for: duration)
            distribute()
        }
    }

    /// Everything is provided for, and nothing outside matters yet.
    private func liveOnYolk() {
        let duration = Double(config.economyInterval) * config.timeStep
        for branch in branches {
            branch.ledger.open()
            // The yolk meets what the store cannot, and fills the store up again.
            let before = branch.energy
            let cost = pay(branch, for: duration)
            let shortfall = cost - (before - branch.energy)
            let comfort = Branch.comfort * branch.capacity(config)
            economy.yolk -= shortfall + max(0, comfort - branch.energy)
            branch.energy = max(branch.energy, comfort)
            branch.ledger.throughput = cost
        }
        economy.yolk = max(0, economy.yolk)
    }

    /// Lets every living branch claim energy where it touches open space, and shares out
    /// what the environment can give.
    private func collect(for duration: Double) {
        var claims: [Environment.Claim] = []
        for (index, branch) in branches.enumerated() where branch.isLiving {
            let carriesLife = branch.ledger.livingChildren > 0  // as of the last turn
            branch.ledger.open()
            guard !branch.isCollapsing, !branch.isBud else { continue }
            // An enduring founder lives by all of its surface, since its tip gains little ground.
            if branch.isGrowing, !branch.endures(config), !branch.isLeading {
                guard !branch.isEngulfed else { continue }
                claims.append(.init(collector: index, place: branch.sample(at: branch.length).position,
                                    rate: branch.metabolism.collectionRate))
                branch.ledger.asked = claims.last!.rate
            } else {
                guard !branch.isEngulfed || carriesLife else { continue }
                // Resting tissue lives on what reaches its surface, here and there in
                // turn; a long limb reaches into several places at once.
                let places = min(1 + Int(branch.standingLength / Environment.cellSize), 16)
                let turn = (Double(branch.id) + Double(economy.turns)) * Golden.phi
                let offset = turn.truncatingRemainder(dividingBy: 1)
                branch.ledger.asked = Self.restingActivity * branch.metabolism.collectionRate * branch.girth
                for k in 0..<places {
                    let s = max(branch.rear, 0) + branch.standingLength * (Double(k) + offset) / Double(places)
                    claims.append(.init(collector: index, place: branch.line.landmark(near: s),
                                        rate: branch.ledger.asked / Double(places)))
                }
            }
        }
        economy.environment.compete(claims)
        var claimed = 0.0
        for index in claims.indices {
            claims[index].rate *= economy.environment.availability(at: claims[index].place, time: time)
            claimed += claims[index].rate
        }
        let share = min(1, config.environmentSupply / max(claimed, .leastNormalMagnitude))
        for claim in claims {
            let energy = claim.rate * share * duration
            branches[claim.collector].ledger.claim += energy
            economy.environment.take(energy, at: claim.place)
        }
        for branch in branches where branch.isLiving && branch.ledger.asked > 0 {
            let yield = branch.ledger.claim / (branch.ledger.asked * duration)
            branch.outlook += (yield - branch.outlook) * (1 - exp(-duration / 15))
            if branch.isGrowing {
                branch.energyOpportunity = economy.environment.opportunity(
                    at: branch.sample(at: branch.length).position, time: time)
            }
        }
        economy.income = claimed * share
    }

    /// Takes this turn's costs from the branch's store, as far as it can pay. Returns them.
    @discardableResult
    private func pay(_ branch: Branch, for duration: Double) -> Double {
        let grown = branch.length - branch.ledger.settledLength
        branch.ledger.settledLength = branch.length
        // Growth becomes dear as tips approach their budget, and life as the living do.
        let crowdOfTips = max(0, economy.pressure.tips - 0.7), crowd = max(0, economy.pressure.living - 0.8)
        // A closing spiral winds up tissue laid down before, at half the cost.
        let growth = config.growthCost * grown / config.growthVelocity * (1 + 8 * crowdOfTips)
            * (branch.closingLength == nil ? 1 : 0.5)
        // A growing tip must be supplied over the whole way.
        let distance = branch.isGrowing ? supplyDistance(of: branch) / config.supportDistance : 0
        // The founder's asks for less the more slowly it goes, or the way would in the end cost more than there is.
        let supply = distance * distance * (branch.endures(config) ? branch.velocity / branch.fullVelocity : 1)
        // Only the last axis that leads ever does so beyond its age, see `live`. Dearer still it could bear no heir.
        let age = branch.isInTheLead ? min(branch.senescence(at: time), 1) : branch.senescence(at: time)
        let maintenance = branch.metabolism.maintenanceCost * duration * (1 + supply)
            * (1 + age * age * age) * (1 + 10 * crowd)
            * branch.girth * (branch.abides && branch.isAtRest ? Self.restingUpkeep : 1)
        var repair = 0.0
        if branch.damage > 0, branch.vigor > 0.3 {
            let healed = min(branch.damage, duration / 300)
            branch.damage -= healed
            repair = healed * branch.scale
        }
        let cost = growth + maintenance + repair
        // On the yolk every cost is met; later only as far as the store reaches.
        branch.ledger.invested += economy.yolk > 0 ? growth : growth * min(1, branch.energy / max(cost, .leastNormalMagnitude))
        branch.energy = max(0, branch.energy - cost)
        branch.ledger.work = growth + repair
        return cost
    }

    /// From the tips to the founder: every branch settles its accounts and passes on what
    /// it can spare and what those beyond it lack.
    private func gather(for duration: Double) {
        for branch in branches.reversed() where branch.isLiving {
            if let partner = branch.fusedTo {
                if let other = self.branch(id: partner), other.isLiving {
                    exchange(branch, other)
                } else {
                    branch.fusedTo = nil
                    markChanged([branch])
                }
            }
            // A part of all income serves the whole, however poor the branch itself is.
            branch.energy += (1 - Self.tithe) * branch.ledger.claim
            branch.ledger.pool += Self.tithe * branch.ledger.claim
            pay(branch, for: duration)
            if branch.isCollapsing { branch.energy *= exp(-duration / 30) }

            let comfort = Branch.comfort * branch.capacity(config)
            if branch.energy > comfort {
                branch.ledger.pool += branch.energy - comfort
                branch.energy = comfort
            }
            let deserted = branch.isEngulfed && branch.ledger.livingChildren == 0
            if !branch.isCollapsing && !deserted {
                let age = branch.senescence(at: time)
                // Main limbs are served before twigs.
                let priority = 1 + (config.succession?.favour ?? 20) * branch.scale * branch.scale * branch.scale
                branch.ledger.ownNeed = (comfort - branch.energy) * priority / (1 + age * age * age * age)
                branch.ledger.need += branch.ledger.ownNeed
            }
            guard let mother = branch.feeder else { continue }
            mother.ledger.livingChildren += 1
            // What it carries feeds its own part of the body first.
            let kept = min((1 - Self.tithe) * branch.ledger.pool, branch.ledger.need)
            let surplus = (branch.ledger.pool - kept) * arrival(at: branch, along: mother)
            branch.ledger.throughput += surplus
            branch.ledger.pool = kept
            mother.ledger.pool += surplus
            mother.ledger.need += branch.ledger.need - kept
        }
    }

    /// From the founder to the tips: what is there is shared according to need.
    private func distribute() {
        for branch in branches where branch.isLiving {
            if let mother = branch.feeder, mother.isLiving {
                // The mother has already reduced her pool to the share that can be met.
                let unmet = branch.ledger.need - branch.ledger.pool
                let inflow = unmet * mother.ledger.pool * arrival(at: branch, along: mother)
                branch.ledger.pool += inflow
                branch.ledger.throughput += inflow
            }
            let need = branch.ledger.need
            let share = need > 0 ? min(1, branch.ledger.pool / need) : 0
            branch.energy = min(branch.energy + branch.ledger.ownNeed * share, branch.capacity(config))
            branch.ledger.throughput += branch.ledger.claim
            branch.ledger.pool = share
        }
    }

    /// Fused limbs even out their stores.
    private func exchange(_ a: Branch, _ b: Branch) {
        let (roomA, roomB) = (a.capacity(config), b.capacity(config))
        let flow = 0.25 * (a.energy / roomA - b.energy / roomB) * min(roomA, roomB)
        a.energy -= flow
        b.energy += flow
        a.ledger.throughput += abs(flow)
    }
}
