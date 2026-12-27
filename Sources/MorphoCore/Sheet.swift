import Foundation
import simd

/// What webs and fans have in common: a thin tissue that limbs feed, that ages, tears and
/// heals, and that fades before it is lost.
protocol Sheet {
    var scale: Double { get }
    var size: Double { get }
    var tension: Double { get }
    var thickness: Double { get set }
    var perforation: Double { get set }
    var ruffle: Double { get }
    var age: Double { get set }
    var vitality: Double { get }
    var tear: Double { get set }
    var energy: Double { get set }
    var seed: UInt32 { get }
    /// How far its upkeep has lately been met, 0 to 1.
    var nourishment: Double { get set }
    /// Whether its latest tear has been recorded and not yet healed.
    var isTorn: Bool { get set }
    /// The attributes as last reported to observers.
    var reported: SIMD8<Float> { get }
}

/// Energy that has passed through all sheets of a kind since the beginning:
/// `paid` = Σ `energy` + `burned` + `returned` + `shed`.
struct SheetAccounts: Codable, Equatable {
    /// By the attached branches.
    var paid = 0.0
    /// Used up by upkeep, by healing, and in breaking tissue down.
    var burned = 0.0
    /// Given back to attached branches.
    var returned = 0.0
    /// Released into the surroundings, where no living branch could take it.
    var shed = 0.0
    var formed = 0
    var lost = 0

    func digest(into digest: inout StateDigest) {
        for value in [paid, burned, returned, shed] { digest.add(value) }
        digest.add(formed)
        digest.add(lost)
    }

    init() {}

    func write(to writer: inout ByteWriter) {
        for value in [paid, burned, returned, shed] { writer.put(value) }
        writer.put(formed)
        writer.put(lost)
    }

    init(reading reader: inout ByteReader) throws {
        (paid, burned) = (try reader.double(), try reader.double())
        (returned, shed) = (try reader.double(), try reader.double())
        formed = try reader.int(in: 0...Plausible.count, "sheets formed")
        lost = try reader.int(in: 0...Plausible.count, "sheets lost")
    }
}

/// The limbs that bear a sheet, and the accounts in which they pay for it.
struct SheetHolders {
    let a: Branch
    /// Nil for a fan, which has but one.
    var b: Branch?
    let accounts: WritableKeyPath<Economy, SheetAccounts>

    /// Whether the tissue on which it hangs withers from behind.
    var isWithering = false

    var isHeld: Bool { a.bearsMembranes && b?.bearsMembranes ?? true && !isWithering }
}

extension Sheet {
    /// How much stouter its branches are than their scale alone would make them: about 1
    /// on fine growth, 3 to 8 on great limbs. Stout sheets live more slowly.
    var bulk: Double { size / scale }
    var slowness: Double { bulk.squareRoot() }

    /// What sets this one apart from others, 0 to 1.
    var temperament: Double { Double(seed >> 8 & 0xFFFF) / 0xFFFF }
    /// The tension up to which it still spreads. Some go further than they can bear.
    var daring: Double { 0.7 + 0.5 * temperament }

    /// What is reported once it has changed enough. The last two are in units of length.
    var attributes: SIMD8<Float> {
        SIMD8(Float(tension), Float(perforation), Float(ruffle), Float(vitality), Float(tear), 0,
              Float(size), Float(thickness))
    }

    /// Shares by 0.05; lengths by 3 % of what was last reported, and thickness by no less
    /// than 2 % of what the sheet could have.
    var hasNews: Bool {
        let now = attributes, change = simd_abs(now - reported)
        return simd_reduce_max(change.lowHalf) > 0.05 || max(change[4], change[5]) > 0.05
            || change[6] > 0.03 * reported[6] || change[7] > max(0.03 * reported[7], 0.001 * now[6])
    }
}

extension Organism {
    /// Webs, and likewise fans, are tended in this many lots, on steps between the stages of a turn.
    static let sheetLots = 4
    /// Share of its capacity below which a branch gives nothing to sheets. At this
    /// level it still has the vigour to grow at full pace, so in a shortage sheets
    /// starve before any branch slows down on their account.
    static let sheetReserve = 0.45
    /// Seconds in which a sheet comes to full vitality.
    private static let sheetRise = 40.0
    /// Fastest change in the thickness of a sheet, as a share of its full thickness per
    /// second. Its tension may leap where a small one that has long rested has far to go.
    private static let sheetThinning = 0.03

    /// Seconds from one tending of a sheet to the next.
    var sheetTurn: Double { Double(config.economyInterval) * config.timeStep }

    /// Whether a branch is fit to start a sheet: well supplied, now and lately.
    func isFlourishing(_ branch: Branch) -> Bool {
        branch.bearsMembranes && branch.vigor > 0.75 && branch.energy > 0.6 * branch.capacity(config)
    }

    /// The age of a sheet in units of its lifespan.
    func senescence(of sheet: some Sheet) -> Double {
        config.succession?.dusk != nil ? 0 : sheet.age / (config.membraneLifespan * sqrt(sheet.size))
    }

    /// Meets the upkeep of a sheet for one turn. Returns how far it was met, 0 to 1, and
    /// what share of its own tissue the sheet has kept.
    func feed(_ sheet: inout some Sheet, by holders: SheetHolders, for duration: Double) -> (supply: Double, left: Double) {
        let bulk = sheet.bulk
        // Old tissue is dearer to keep, and in the end it fails.
        let age = senescence(of: sheet)
        let upkeep = config.membraneUpkeep * sheet.energy * duration * (1 + age * age) / bulk
        let paid = holders.isHeld ? pay(upkeep, from: holders, inFull: false) : 0
        economy[keyPath: holders.accounts].burned += paid
        // Met in full, rounding aside.
        let supply = !holders.isHeld ? 0 : paid < upkeep * (1 - 1e-9) ? paid / upkeep : 1

        // What its branches fail to give it takes from its own tissue, and grows thinner.
        let eaten = min(sheet.energy, upkeep - paid)
        let left = sheet.energy > 0 ? 1 - eaten / sheet.energy : 1
        sheet.energy -= eaten
        economy[keyPath: holders.accounts].burned += eaten

        // One lean turn does no harm, and a stout sheet lives through a famine.
        sheet.nourishment += (supply - sheet.nourishment) * (1 - exp(-duration / (40 * bulk * bulk * sheet.slowness)))
        return (supply, left)
    }

    /// Overstretched tissue tears, and heals at a price once the tension has eased.
    /// Returns whether it has just torn.
    func mend(_ sheet: inout some Sheet, by holders: SheetHolders, supply: Double, for duration: Double) -> Bool {
        var hasTorn = false
        if sheet.tension > 1 {
            sheet.tear = min(1, sheet.tear + (sheet.tension - 1) * duration / 15)
            if sheet.tear > 0.15, !sheet.isTorn {
                sheet.isTorn = true
                hasTorn = true
            }
        } else if sheet.tear > 0, supply >= 1 {
            let healed = min(sheet.tear, duration / 90)
            let price = healed * sheet.energy / 2
            guard price == 0 || pay(price, from: holders, inFull: true) > 0 else { return false }
            economy[keyPath: holders.accounts].burned += price
            sheet.tear -= healed
        }
        if sheet.tear < 0.03 { sheet.isTorn = false }
        return hasTorn
    }

    /// The vitality that a sheet comes to in this turn, if there is tissue for it.
    func vitality(of sheet: some Sheet, by holders: SheetHolders, supply: Double, left: Double,
                  for duration: Double) -> Double {
        // Up to a third of full condition is not enough to live on.
        let condition = sheet.nourishment * (1 - sheet.tear) * min(1, max(0, 2 - senescence(of: sheet)))
        let prospect = holders.isHeld ? min(max((condition - 0.3) / 0.7, 0), 1) : 0
        // One that starves takes twice as long to fade as one that has lost its hold.
        let fade = config.membraneFade * (holders.isHeld ? 2 : 1) * sheet.slowness
        let risen = supply < 1 ? sheet.vitality * left
            : sheet.vitality + duration / (Self.sheetRise * sheet.slowness)
        return min(max(prospect, sheet.vitality - duration / fade), risen)
    }

    /// How far tissue of this age stretches before it tears. It is elastic when young.
    func elasticity(of holders: SheetHolders, age: Double) -> Double {
        let (a, b) = (holders.a, holders.b ?? holders.a)
        return (a.metabolism.membraneElasticity + b.metabolism.membraneElasticity) / 2 / (1 + 0.5 * age * age)
    }

    /// Brings openings and thickness into line with a sheet's condition, gradually.
    func adjustTissue(of sheet: inout some Sheet, for duration: Double) {
        let age = senescence(of: sheet)
        let openness = min(0.9, 0.1 + 0.4 * min(1, age) + 0.15 * sheet.tension + 0.3 * sheet.tear
                               + 0.4 * (1 - sheet.nourishment))
        sheet.perforation += (openness - sheet.perforation) * (1 - exp(-duration / 40))
        // It thickens with age, and is drawn thin where it is stretched.
        let body = (0.4 + 0.6 * min(1, 2 * age)) / (1 + 0.3 * sheet.tension)
        let full = config.membraneThickness * sheet.size, most = Self.sheetThinning * duration * full
        let target = full * body * sheet.vitality
        // Gradually, but never thicker than its vitality allows, so that none is left at the end.
        sheet.thickness = min(max(target, sheet.thickness - most), sheet.thickness + most,
                              full * sheet.vitality)
    }

    // MARK: Accounts

    /// What a branch can give to its sheets at present.
    func spare(_ branch: Branch) -> Double {
        branch.bearsMembranes ? max(0, branch.energy - Self.sheetReserve * branch.capacity(config)) : 0
    }

    /// Takes `amount` from the holders' stores above their reserve, as evenly as they
    /// can. Returns what they gave: `inFull`, all or nothing.
    func pay(_ amount: Double, from holders: SheetHolders, inFull: Bool) -> Double {
        let spareA = spare(holders.a), spareB = holders.b.map(spare) ?? 0
        guard spareA + spareB >= amount || !inFull else { return 0 }
        let fromA = min(spareA, max(amount / 2, amount - spareB)), fromB = min(spareB, amount - fromA)
        holders.a.energy -= fromA
        holders.b?.energy -= fromB
        economy[keyPath: holders.accounts].paid += fromA + fromB
        return fromA + fromB
    }

    /// Half of what a sheet was made of is used up in breaking it down. The rest goes to
    /// its branches, or to the surroundings where they are dead or full. `start` is where
    /// on the first of them the sheet begins.
    func release(_ energy: Double, to holders: SheetHolders, start: Double) {
        guard energy > 0 else { return }
        economy[keyPath: holders.accounts].burned += energy / 2
        let share = holders.b == nil ? energy / 2 : energy / 4
        for branch in [holders.a, holders.b].compactMap({ $0 }) {
            let room = branch.isLiving ? max(0, branch.capacity(config) - branch.energy) : 0
            let returned = min(share, room)
            branch.energy += returned
            economy[keyPath: holders.accounts].returned += returned
            economy[keyPath: holders.accounts].shed += share - returned
            if returned < share {
                economy.environment.take(returned - share, at: branch.line.landmark(near: start))
            }
        }
    }
}
