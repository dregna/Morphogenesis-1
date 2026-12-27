import Foundation
import simd

extension Organism {
    /// A fan grows once in this many turns, a third of all at a time.
    static let fanRhythm = 3
    /// A rib that something blocks looks again once in this many turns: a multiple of the above.
    private static let fanPatience = 9
    /// How much longer a margin takes to widen than a web, which has two limbs to feed it.
    private static let marginDelay = 3.0
    /// The most by which a fan gains in size in one turn, relative to what it has.
    private static let fanSwelling = 0.02

    /// Tends the lot of fans that is due at the present step, if any: one step after webs.
    func runFans() {
        let step = tick % config.economyInterval
        for lot in 0..<Self.sheetLots
        where step == (4 * lot + 3) * config.economyInterval / (4 * Self.sheetLots) {
            tendFans(lot: lot, for: sheetTurn)
            seekFans(lot: lot)
        }
    }

    private func tendFans(lot: Int, for duration: Double) {
        var lost: [Int] = [], changed: [Int] = []
        for index in fans.indices where Int(fans[index].seed) % Self.sheetLots == lot {
            let branch = branch(id: fans[index].branch)!
            // It stays as it is on a limb that has given way, and is forgotten with it.
            if branch.isOnTheWayOut { continue }
            var fan = fans[index]
            tend(&fan, branch, for: duration)
            if fan.vitality <= 0 { lost.append(fan.id) }
            if fan.hasNews || zip(fan.ribs, fans[index].ribs).contains(where: { $0.reach != $1.reach }) {
                fan.reported = fan.attributes
                changed.append(index)
            }
            fans[index] = fan
        }
        if !changed.isEmpty { markFansChanged(changed) }
        if !lost.isEmpty { loseFans(lost) }
    }

    /// One turn in the life of a fan. It lives as webs do, but grows along its ribs.
    private func tend(_ fan: inout Fan, _ branch: Branch, for duration: Double) {
        let holders = SheetHolders(a: branch, b: nil, accounts: \.fans, isWithering: !branch.abides && isWithering(branch, at: fan.root.start))
        fan.age += duration
        // A limb may stouten at once when it bears a new load; the fan follows gradually.
        let size = fanSize(branch, radius: branch.surfaceRadius(at: fan.measuredAt))
        fan.size = max(fan.size, min(size, fan.size * (1 + Self.fanSwelling)))
        let age = senescence(of: fan)
        let (supply, left) = feed(&fan, by: holders, for: duration)
        if mend(&fan, by: holders, supply: supply, for: duration) { record(.torn, of: fan, branch) }
        var vitality = vitality(of: fan, by: holders, supply: supply, left: left, for: duration)

        let present = fan.ribs.map(\.reach)
        var reaches = present
        if holders.isHeld, supply >= 1, fan.tension < fan.daring, fan.tear < 0.2, age < 1,
           fan.reach == 0 || (economy.turns + fan.id) % Self.fanRhythm == 0 {
            reaches = extend(&fan, on: branch, for: Double(Self.fanRhythm) * duration)
        }
        // Tissue is laid down only if it can be paid for: first what keeps it alive, and
        // then as much growth as there is energy for.
        let spare = spare(branch) * (1 - 1e-9)
        var wanted = fan.substance(present, vitality: vitality, config: config)
        if wanted - fan.energy > spare {
            let whole = fan.substance(present, vitality: 1, config: config)
            vitality = min(vitality, fan.vitality, whole > 0 ? fan.energy / whole : 1)
            wanted = min(fan.energy, whole * vitality)
            reaches = present
        } else if reaches != present {
            let more = fan.substance(reaches, vitality: vitality, config: config)
            let share = min(1, max(0, spare - max(0, wanted - fan.energy)) / max(more - wanted, .leastNormalMagnitude))
            // The cost rises faster than the reach, so a share of the one costs no more
            // than that share of the other.
            if share < 1 { for k in reaches.indices { reaches[k] = present[k] + share * (reaches[k] - present[k]) } }
            wanted = fan.substance(reaches, vitality: vitality, config: config)
        }
        if wanted > fan.energy {
            // Rounding aside, it is there.
            wanted = fan.energy + pay(wanted - fan.energy, from: holders, inFull: false)
        }
        release(fan.energy - wanted, to: holders, start: fan.root.start)
        fan.energy = wanted
        if reaches != present {
            for k in reaches.indices { fan.ribs[k].reach = reaches[k] }
            fan.margin = margin(of: fan, on: branch)
        }
        // One that could not even begin, as its limb has just run out, is lost at once.
        fan.vitality = fan.reach > 0 ? vitality : 0
        adjust(&fan, by: holders, age: age, for: duration)
        hang(&fan, on: branch)
    }

    /// The reaches of the ribs after a turn of growth, if it can be paid for. Each has a pace
    /// of its own. It slows down before an obstacle and stops short of it.
    private func extend(_ fan: inout Fan, on branch: Branch, for duration: Double) -> [Double] {
        var reaches = fan.ribs.map(\.reach)
        let full = config.fanReach * fan.size, last = fan.ribs.count - 1
        let isLooking = (economy.turns + fan.id) % Self.fanPatience == 0
        let pace = config.fanGrowth * branch.fullVelocity * duration * fan.nourishment
        let near = 0.5 * fan.gauge, nearest = 0.15 * fan.gauge
        var lines = [(base: Fan.Base, course: Fan.Course)?](repeating: nil, count: 2 * last + 1)
        /// At a rib, or halfway to the next.
        func point(_ half: Int, _ distance: Double) -> SIMD3<Double> {
            let u = Double(half) / Double(2 * last)
            let (base, course) = lines[half] ?? (fan.base(at: u, on: branch), fan.course(at: u))
            lines[half] = (base, course)
            return base.point(on: course, distance: distance)
        }
        var advances: [(rib: Int, step: Double, line: [SIMD3<Double>])] = []
        for k in fan.ribs.indices {
            let rib = fan.ribs[k]
            // The tissue holds together: none runs far ahead of the ribs beside it, so that a
            // rib that is stopped makes a cleft and not a rent.
            let beside = min(k > 0 ? fan.ribs[k - 1].reach : .infinity, k < last ? fan.ribs[k + 1].reach : .infinity)
            let goal = min(rib.bound, full * rib.share, beside + Fan.lead * fan.gauge)
            guard goal - rib.reach > 0.02 * fan.gauge, !rib.isStalled || isLooking else { continue }
            // The margin of a young fan spreads fast and slows down as it nears its goal.
            let ease = min(1, 0.25 + 2 * (1 - rib.reach / goal))
            // Never so far at once that something fine could lie in between unnoticed.
            let step = min(goal - rib.reach, pace * rib.share * ease, near)
            let distance = rib.reach + step
            // Tissue follows on both sides as far as the next ribs, which may lag behind.
            let line = (max(0, 2 * k - 2)...min(2 * last, 2 * k + 2)).map { point($0, distance) }
            advances.append((k, step, line))
        }
        // Neighbours have much the same surroundings, and looking for those is dear.
        var around = Surroundings()
        for first in stride(from: 0, to: advances.count, by: 3) {
            let group = advances[first..<min(first + 3, advances.count)]
            look(around: group.flatMap(\.line), within: near, size: fan.gauge, except: fan.id, into: &around)
            for (k, step, line) in group {
                let radius = lines[2 * k]!.base.radius
                let room = room(about: line, in: around, on: branch, distance: fan.ribs[k].reach + step, radius: radius,
                                own: fan.ownStretch(radius: radius), within: near)
                fan.ribs[k].isStalled = room < nearest
                if room >= nearest { reaches[k] = fan.ribs[k].reach + step * min(1, room / near) }
            }
        }
        return reaches
    }

    /// Balls that may be in the way of a sheet: of limbs, and of other sheets.
    struct Surroundings {
        var limbs: [SpatialHash.Entry] = [], sheets: [SpatialHash.Entry] = []
    }

    /// Finds what lies within `within` of any line through `points`, and more, for a sheet of
    /// a given size. Twigs are no obstacle: the sheet grows around them.
    func look(around points: [SIMD3<Double>], within: Double, size: Double, except own: Int?,
              into result: inout Surroundings) {
        let middle = points.reduce(.zero, +) / Double(points.count)
        let reach = points.reduce(0) { max($0, simd_distance($1, middle)) } + within + 1e-4 * size
        let finest = config.fanIndifference * size
        tissue.collect(around: middle, reach: reach, finest: finest, into: &result.limbs)
        result.limbs.removeAll { Double($0.radius) <= finest }
        guard veil.count > 0 else { return result.sheets.removeAll() }
        veil.collect(around: middle, reach: reach, finest: finest, into: &result.sheets)
        result.sheets.removeAll { Double($0.radius) <= finest || $0.branch == own.map { -$0 } }
    }

    /// How far the nearest obstacle is from a line across a sheet, if closer than `within`.
    /// `distance` is how far out on its ribs the line lies, and `radius` the limb's there.
    ///
    /// Within the limb nothing is in its way, and the limb itself only past `stretch`, where
    /// the sheet would come back to it.
    func room(about line: [SIMD3<Double>], in around: Surroundings, on branch: Branch, distance: Double, radius: Double,
              own stretch: Double, within: Double) -> Double {
        guard distance > radius else { return .infinity }
        let middle = line[line.count / 2], extent = line.reduce(0) { max($0, simd_distance($1, middle)) }
        var room = Double.infinity
        func look(_ entry: SpatialHash.Entry) {
            let place = entry.position
            // Most are further away than what counts, wherever on the line that is taken.
            let beyond = min(room, within) + Double(entry.radius) + extent
            guard beyond > 0, simd_distance_squared(place, middle) < beyond * beyond else { return }
            var square = simd_distance_squared(place, line[0])
            for k in 1..<max(1, line.count) {
                let from = line[k - 1], way = line[k] - from, length = simd_length_squared(way)
                let x = length > 0 ? min(max(simd_dot(place - from, way) / length, 0), 1) : 0
                square = min(square, simd_distance_squared(place, from + x * way))
            }
            let gap = square.squareRoot() - Double(entry.radius)
            if gap < within { room = min(room, gap) }
        }
        for entry in around.limbs where entry.branch != branch.id || distance >= stretch { look(entry) }
        around.sheets.forEach(look)
        return room
    }

    /// Brings margin, ruffles and tissue into line with the fan's condition, gradually.
    private func adjust(_ fan: inout Fan, by holders: SheetHolders, age: Double, for duration: Double) {
        let margin = fan.margin
        // The margin outgrows the rest of the sheet, more so in some than in others, until
        // age dries it out. Without food it shrinks, which pulls it taut.
        let surplus = Fan.fullness * (0.15 + 0.8 * fan.temperament) * (1 - 1.4 * age * age)
        let goal = max(margin * (1 + surplus), 0.3 * margin)
        if holders.isHeld {
            fan.restMargin += (goal - fan.restMargin)
                * (1 - exp(-duration * fan.nourishment / (Self.marginDelay * config.membraneRelaxation * fan.slowness)))
        }
        fan.restMargin *= 1 - (1 - fan.nourishment) * duration / (150 * fan.bulk)
        let strain = max(0, margin / fan.restMargin - 1)
        fan.tension += (min(2, strain / elasticity(of: holders, age: age)) - fan.tension) * (1 - exp(-duration / 5))
        let folds = min(1, max(0, fan.restMargin / margin - 1) / Fan.fullness)
        fan.ruffle += (folds - fan.ruffle) * (1 - exp(-duration / 40))
        adjustTissue(of: &fan, for: duration)
    }

    /// The length of the free margin, from rib to rib.
    private func margin(of fan: Fan, on branch: Branch) -> Double {
        let ends = fan.ribs.indices.map { k in
            fan.base(at: Double(k) / Double(fan.ribs.count - 1), on: branch)
                .point(on: fan.ribs[k].course, distance: fan.ribs[k].reach)
        }
        return zip(ends, ends.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }

    // MARK: Presence

    /// Brings its balls in `veil` up to date: on every second rib one at every `ballSpacing`,
    /// as far as it reaches. They depend on nothing but the root, the ribs, `gauge` and
    /// `vitality`, so that this can also put them back after loading. In `veil` a fan goes by
    /// its ID with a minus sign.
    func hang(_ fan: inout Fan, on branch: Branch) {
        for handle in fan.handles { veil.setRadius(fan.ballRadius, of: handle) }
        if fan.placed.isEmpty { fan.placed = Array(repeating: 0, count: fan.ribs.count) }
        for k in stride(from: 0, to: fan.ribs.count, by: 2) {
            while case let count = fan.placed[k], count < Fan.ballsPerRib,
                  case let distance = Double(count + 1) * Fan.ballSpacing * fan.gauge, distance <= fan.ribs[k].reach {
                let base = fan.base(at: Double(k) / Double(fan.ribs.count - 1), on: branch)
                fan.handles.append(veil.insert(position: base.point(on: fan.ribs[k].course, distance: distance),
                                               radius: fan.ballRadius, branch: -fan.id,
                                               node: k * Fan.ballsPerRib + count))
                fan.placed[k] += 1
            }
        }
    }

    /// Ends fans that have faded away.
    func loseFans(_ ids: [Int]) {
        for id in ids {
            let fan = self.fan(id: id)!, branch = branch(id: fan.branch)!
            // Nothing is left by now but rounding.
            economy.fans.burned += fan.energy
            economy.fans.lost += 1
            restFromFans(branch)
            record(.lost, of: fan, branch)
        }
        removeFans(ids)
    }

    /// The event is placed at the middle of the margin.
    private func record(_ change: BioEvent.MembraneChange.Change, of fan: Fan, _ branch: Branch) {
        events.record(.fan, time: time, branch: branch, magnitude: fan.size, at: fan.point(along: 0.5, out: 1, on: branch),
                      fan: .init(id: fan.id, change: change))
    }
}
