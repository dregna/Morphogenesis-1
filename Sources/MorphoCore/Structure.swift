import Foundation
import simd

/// Structural radius along one branch, by a pipe model: at every point the tissue
/// carries what grew beyond it. With n = `pipeExponent`,
///
///     r(s)^n = own(s)^n + Σ area of the children attached beyond s
///
/// `own` widens behind the tip in step with the branch's growth and with its age. The
/// radius falls continuously and monotonically from base to tip, and at any point it
/// never decreases with time.
///
/// Every load also fades out toward the tip, over a few times the radius that it calls
/// for. A limb that stops growing right where it bore a child thus ends in a fine tip,
/// however stout the child becomes. In lives with a `Succession` it narrows beyond the joint,
/// or is rounded off where it ends too soon for that, so that the joint holds the child.
struct Taper: Equatable {
    /// What a child asks its parent to carry.
    struct Support: Equatable {
        /// The child's ordinal. Nil once the child is gone; the tissue that carried it stays.
        var child: Int?
        let attachS: Double
        /// In units of radius^n.
        var area = 0.0
        /// Distance behind the tip from which the load is carried in full.
        var fade = 0.0
    }

    private let scale: Double
    let tipRadius: Double
    var isThickening: Bool { thickening > 0 }
    private let thickening: Double
    private let taperExponent: Double
    private let pipeExponent: Double
    /// Its reach, for a founder without end, who would else become ever stouter than what it bears; nil for other limbs. Then
    /// what is further behind the tip than this widens ever less, and what carried limbs that are gone serves those that
    /// come after them: the radius follows from the greatest load that there ever was, not from the sum of all.
    private let reach: Double?
    /// From which radius on its girth levels off, and by how much more it can still gain; nil for limbs that do not.
    private let level: SIMD2<Double>?
    /// Whether a load is carried right up to its joint, however soon beyond it the limb ends, see `end`. Else a limb that stops where it
    /// bore a child holds it by a thread. Follows from the settings: only lives with a `Succession` have it.
    private let holdsToTheJoint: Bool
    /// The length of the branch. Growth keeps this up to date.
    var length = 0.0
    /// Thickening by age and energy flow; 1 at birth, or less in a young organism, see `SimConfig.substance`.
    private(set) var consolidation = 1.0
    /// One for each child, by ascending attachment.
    private(set) var supports: [Support] = []

    /// Length behind the tip, at scale 1, at which the taper exponent does not matter.
    private static let referenceLength = 21.0
    /// Length of a load's fade, in units of the radius that the load alone calls for.
    private static let fadeRatio = 3.0
    /// Relative change of radius that is worth reporting.
    static let meaningfulChange = 0.01
    /// Largest relative rise of `consolidation` in one adaptation, so that a surge of
    /// energy thickens a limb gradually.
    private static let largestRise = 0.02

    /// `config` is the branch's own, as its genome expresses it.
    init(scale: Double, config: SimConfig, consolidation: Double = 1, reach: Double? = nil, isLeading: Bool = false) {
        self.scale = scale
        self.reach = reach
        self.consolidation = consolidation
        holdsToTheJoint = config.succession != nil
        tipRadius = config.growthRadius * config.structuralThickness * scale
        thickening = config.thickening
        taperExponent = config.taperExponent
        pipeExponent = config.pipeExponent
        let mature = max(config.matureRadius, 1)
        // One leading axis feeds the next, and so without end: each would have to carry all that come after it.
        level = config.succession?.girth.map { SIMD2(0.7, 0.7) * mature * $0 * scale } ?? (isLeading ? SIMD2(0.7, 0.7) * mature : reach != nil ? SIMD2(2, 0.9) * mature : nil)
    }

    func radius(at s: Double) -> Double {
        let own = ownRadius(at: s), area = supportedArea(at: s)
        let radius = area > 0 ? pow(pow(own, pipeExponent) + area, 1 / pipeExponent) : own
        // A founder without end and leading axes level off within their bends, see `Branch.tightestBend`.
        guard let level, radius > level.x else { return radius }
        return level.x + level.y * (1 - exp((level.x - radius) / level.y))
    }

    private func ownRadius(at s: Double) -> Double {
        guard thickening > 0, s < length else { return tipRadius }
        var distance = length - s
        if let reach, distance > reach { distance = reach * (1 + log(distance / reach)) }
        let behindTip = distance / (scale * Self.referenceLength)
        return tipRadius * (1 + consolidation * thickening * Self.referenceLength * pow(behindTip, taperExponent))
    }

    private func supportedArea(at s: Double) -> Double {
        let behindTip = length - s
        guard behindTip > 0 else { return 0 }
        var total = 0.0
        for support in supports.reversed() {
            var area = support.area
            // Beyond the attachment the load is taken over smoothly by what lies there.
            if s > support.attachS {
                let x = (support.attachS * 1.3 - s) / (support.attachS * 0.3)
                guard x > 0 else { break }
                area *= x * x * (3 - 2 * x)
            }
            if behindTip < support.fade {
                if holdsToTheJoint {
                    area *= pow(Self.end(behindTip, joint: length - support.attachS, load: support.fade / Self.fadeRatio), pipeExponent)
                } else {
                    // As a radius this is R·x(2 − x) with x = distance / 3R. It rises with R as
                    // well as with the distance, so neither growth nor a new load thins the limb,
                    // and its slope is at most 2/3 for any load.
                    let x = behindTip / support.fade
                    area *= pow(x * (2 - x), pipeExponent)
                }
            }
            total += area
        }
        return total
    }

    /// The share of the radius R = `load` that is there at `distance` behind the tip, where the joint is `joint` behind it.
    ///
    /// It is made of two parts, joined as 1 − (1 − a)(1 − b). The one narrows as in other lives, but over the way from the
    /// joint to the tip if that is less than 3R, and over no less than R, so that it reaches back past a joint close to the end.
    /// The other is a round cap from the joint to the tip, which carries `held` of the load. Neither falls as the limb grows,
    /// nor their radius as the load does, so that nothing thins the limb. Far from a joint the slope is nearly that of
    /// other lives; the closer the limb ends beyond one, the blunter it is, with no bound.
    private static func end(_ distance: Double, joint: Double, load: Double) -> Double {
        func round(_ x: Double) -> Double { x < 1 ? x * (2 - x) : 1 }
        let narrowing = round(distance / min(max(joint, load), fadeRatio * load))
        let cap = distance < joint ? held * round(distance / joint) : held
        return 1 - (1 - narrowing) * (1 - cap)
    }
    /// Share of a load that the joint carries however soon beyond it the limb ends.
    private static let held = 0.85

    /// Prepares to carry a child. One that emerges from a scar uses the tissue there.
    mutating func addSupport(for child: Int, attachS: Double) {
        let index = supports.partitioningIndex { $0.attachS >= attachS }
        if index < supports.count, supports[index].attachS == attachS, supports[index].child == nil {
            supports[index].child = child
        } else {
            supports.insert(Support(child: child, attachS: attachS), at: index)
        }
    }

    mutating func vacateSupport(of child: Int) {
        if let index = supports.firstIndex(where: { $0.child == child }) { supports[index].child = nil }
    }

    /// Takes on new loads and age, which count only where they exceed the present ones.
    /// Changes too small to matter are left to accumulate. Returns whether it changed.
    /// `area` gives what the child with a given ordinal asks for.
    mutating func strengthen(consolidation wanted: Double, area: (Int) -> Double) -> Bool {
        var areas = supports.map { support in support.child.map(area) ?? 0 }
        if let reach {
            // Its limbs come and go, and the longer it is the more seldom all of them are at their greatest together. It is
            // always fit for the greatest one, and from φ reaches on for a share of the others that soon hardly counts.
            let share = length > Golden.phi * reach ? pow(Golden.phi * reach / length, 8) : 1
            // From the tip inward, each place adds only what is still missing of all that has to be carried there.
            var sum = 0.0, greatest = 0.0, present = 0.0
            for index in areas.indices.reversed() {
                sum += areas[index]
                greatest = max(greatest, areas[index])
                let needed = greatest + share * (sum - greatest)
                let missing = max(0, needed - present - supports[index].area)
                areas[index] = supports[index].area + missing
                present += areas[index]
            }
        }
        let newConsolidation = min(wanted, consolidation * (1 + Self.largestRise))
        var changes = newConsolidation > consolidation * (1 + Self.meaningfulChange)
        // From the tip inward, compare the added area with all that is there already.
        var present = 0.0, added = 0.0
        for (support, area) in zip(supports, areas).reversed() where !changes {
            present += support.area
            added += max(0, area - support.area)
            let own = pow(ownRadius(at: support.attachS), pipeExponent)
            changes = added > pipeExponent * Self.meaningfulChange * (own + present)
        }
        guard changes else { return false }
        consolidation = max(consolidation, newConsolidation)
        for (index, area) in areas.enumerated() where area > supports[index].area {
            supports[index].area = area
            supports[index].fade = Self.fadeRatio * pow(area, 1 / pipeExponent)
        }
        return true
    }

    func digest(into digest: inout StateDigest) {
        for value in [scale, tipRadius, thickening, taperExponent, pipeExponent, length, consolidation] {
            digest.add(value)
        }
        for support in supports {
            digest.add(support.child ?? -1)
            digest.add(support.attachS)
            digest.add(support.area)
        }
    }

    /// The rest follows from the genome and the length of the branch.
    func write(to writer: inout ByteWriter) {
        writer.put(consolidation)
        writer.put(supports.count)
        for support in supports {
            writer.put(support.child)
            writer.put(support.attachS)
            writer.put(support.area)
            writer.put(support.fade)
        }
    }

    init(reading reader: inout ByteReader, scale: Double, length: Double, config: SimConfig, reach: Double?, isLeading: Bool) throws {
        self.init(scale: scale, config: config, reach: reach, isLeading: isLeading)
        self.length = length
        consolidation = try reader.double(in: 0...100, "consolidation")
        for _ in 0..<(try reader.count(ofSize: 25, "supports")) {
            let child = try reader.optionalInt(in: 0...Plausible.count, "ordinal")
            supports.append(Support(child: child, attachS: try reader.double(in: 0...Plausible.extent, "attachment"),
                                    area: try reader.double(in: 0...ByteReader.largest, "load"),
                                    fade: try reader.double(in: 0...ByteReader.largest, "load")))
        }
        // New ones are put in by binary search.
        try reader.require(zip(supports, supports.dropFirst()).allSatisfy { $0.attachS <= $1.attachS }, "order of supports")
    }
}

/// The radius that is really there: the structural radius, less what the founder's horn
/// and decay take away.
struct Surface: Equatable {
    let taper: Taper
    /// The founder has no limb behind it. Its free end narrows to a fine horn.
    let hasHorn: Bool
    let decay: Double
    /// Where the horn begins: how far the tissue has withered from behind, see `Branch.rear`.
    var rear = 0.0
    /// Up to here a limb that has died keeps its tissue, for the heir that stands there, until it withers from behind.
    var stump: Double?
    /// How much longer decay takes to get from the tip to the base than it takes at any one place.
    var wave = Surface.usualWave
    static let usualWave = 0.5
    /// The chance by which the end wears that withers from behind, see `wear`. Nil where nothing withers so, and the horn begins at `rear`.
    var worn: UInt64?
    /// Whether it began as the horn of a seed. Where it withers, that stays as it is up to where it breaks off.
    let isSeedling: Bool
    /// Length of the rounded end beyond that. It draws in as the withering comes near, or the last of it would be parted from the rest.
    var stubLength: Double { stump.map { max(min(2 * taper.radius(at: $0), $0 - rear), 1e-6) } ?? 0 }

    /// Widening of the horn per unit length.
    static let hornSlope = 0.3

    func radius(at s: Double) -> Double {
        var radius = taper.radius(at: s)
        if hasHorn {
            // A smooth minimum of limb and cone. Neither ever shrinks in life, so this
            // does not either.
            guard s >= rear else { return 0 }
            if let worn {
                if isSeedling { radius = Self.narrowed(radius, to: taper.tipRadius + Self.hornSlope * s) }
                // The seed itself is whole until it begins to wither, and then the break sets in little by little.
                let onset = isSeedling ? (rear > 0 ? 1 + 2 / rear : .infinity) : 1, plain = Self.hornSlope * (s - rear) * onset
                // Where the break is much wider than the limb it says nothing.
                if plain < 8 * radius { radius = Self.narrowed(radius, to: taper.tipRadius + Self.wear(at: s, seed: worn) * plain) }
            } else {
                radius = Self.narrowed(radius, to: taper.tipRadius + Self.hornSlope * (s - rear))
            }
        }
        guard decay > 0 else { return radius }
        guard let stump else { return radius * (1 - Self.localDecay(decay, at: s, length: taper.length, wave: wave)) }
        guard s > stump else { return radius }
        let x = min((s - stump) / stubLength, 1)
        return radius * (1 - Self.localDecay(decay, at: s - stump, length: taper.length - stump, wave: wave) * x * x * (3 - 2 * x))
    }

    /// The radius of the skin where the end is a hollow wall. What withers from behind loses its substance from within, long before its wall falls: that
    /// stands nearly as far out as it ever did, up to where it is broken off. The same as `radius` where nothing withers, and less only beyond an heir. Behind the front,
    /// where nothing is left of the wall, it sinks away over `wallMemory`, so slowly that no girth leaps.
    func standingRadius(at s: Double) -> Double {
        let radius = radius(at: s)
        guard hasHorn, let worn, s > rear - Self.wallMemory, s < rear + Self.wallReach else { return radius }
        // The horn of a seed hollows out little by little.
        let onset = isSeedling ? min(max(rear / 8, 0), 1) : 1, x = min((s - rear) / Self.wallMemory + 1, 1)
        let whole = Surface(taper: taper, hasHorn: isSeedling, decay: decay, rear: isSeedling ? 0 : rear, stump: stump, wave: wave, isSeedling: isSeedling)
        let wall = whole.radius(at: s) * x * x * (3 - 2 * x) * (0.75 + 0.25 * min(Self.wear(at: s, seed: worn), 1)), standing = max(radius, radius + onset * (wall - radius))
        guard let stump, s > stump else { return standing }
        // What is left beyond the heir has sunk into its foot before the break comes there.
        let left = Self.shareBeyondFork(stump - rear), beyond = min((s - stump) / 1.5, 1)
        return standing * (1 - (1 - left) * beyond * beyond * (3 - 2 * beyond))
    }

    /// How much is left of what an axis has beyond its heir, by how far the front still is from there.
    static func shareBeyondFork(_ gap: Double) -> Double { min(max((gap - 3.5) / 11.5, 0), 1) }

    static let wallMemory = 24.0, wallReach = 40.0

    /// The smooth minimum of limb and cone.
    private static func narrowed(_ radius: Double, to cone: Double) -> Double {
        let ratio = min(radius, cone) / max(radius, cone)
        return min(radius, cone) / pow(1 + ratio * ratio * ratio * ratio, 0.25)
    }

    /// What withers from behind goes sooner in some places than in others, so that the end has knots and waists and is no smooth point. This is how many
    /// times wider it is at a place than a horn that began at the front: 0.55 to 1.1, and no more, or the tissue would fall away in leaps as the front
    /// goes on. It belongs to the tissue and never changes, so that nothing becomes thicker again.
    static func wear(at s: Double, seed: UInt64) -> Double {
        func noise(_ x: Double, _ octave: UInt64) -> Double {
            let cell = x.rounded(.down), t = x - cell
            func value(_ index: Double) -> Double {
                Double(RandomStream.identity(ofChild: Int(index), of: seed ^ octave) >> 11) * 0x1p-53
            }
            return value(cell) + (value(cell + 1) - value(cell)) * t * t * (3 - 2 * t)
        }
        return 0.55 + 0.38 * noise(s / 5, 1) + 0.17 * noise(s / 2, 2)
    }

    /// How far out a place lies on the part that decays from the tip, 0 to 1.
    func shareToTip(at s: Double) -> Double {
        guard let stump else { return s / taper.length }
        return max(s - stump, 0) / max(taper.length - stump, 1e-9)
    }

    /// Decay withdraws the limb from its tip toward its base. It reaches the base when `decay` passes w / (1 + w), where w is
    /// `wave`, and is complete everywhere at 1.
    static func localDecay(_ decay: Double, at s: Double, length: Double, wave: Double = usualWave) -> Double {
        let toBase = length > 0 ? 1 - s / length : 1
        let x = min(max((1 + wave) * decay - wave * toBase, 0), 1)
        return x * x * (3 - 2 * x)
    }
}

extension Branch {
    var surface: Surface {
        guard hasSuccession else { return Surface(taper: taper, hasHorn: parent == nil && taper.isThickening, decay: decay, isSeedling: true) }
        // Further ahead of the front than this the break is wider than any limb.
        return Surface(taper: taper, hasHorn: rear > -100 && taper.isThickening, decay: abides ? 0 : decay, rear: rear, stump: stump, wave: Succession.wave,
                       worn: identity, isSeedling: forebear == nil)
    }

    /// Radius of the tissue at arc length `s`.
    func surfaceRadius(at s: Double) -> Double { surface.radius(at: s) }

    /// Adapts the structure to age, energy flow and what the children have become.
    /// Returns whether radii changed.
    func strengthen(children: [Branch], time: Double, config: SimConfig) -> Bool {
        let radius = self.radius
        // Its own volume, taken as a cone's, and everything it carries.
        mass = .pi / 3 * radius * radius * length + children.reduce(0) { $0 + $1.mass * (1 - $1.decay) }

        let age = (time - bornAt) * config.growthVelocity
        let consolidation = (1 + config.ageThickening * age / (age + config.ageOfConsolidation)) * energyFlow
            * config.substance(atAge: time * config.growthVelocity, isFounder: forebear == nil)
        // A child needs its own cross-section, apart from that of a bare tip, so that a
        // newborn asks for nothing at first. And it needs a limb fit to bear its weight:
        // the radius that carries a load grows as the cube root of the load.
        return taper.strengthen(consolidation: consolidation) { ordinal in
            guard let child = children.first(where: { $0.childOrdinal == ordinal }), child.isLiving else { return 0 }
            return pow(child.radius, config.pipeExponent) - pow(child.taper.tipRadius, config.pipeExponent)
                + pow(config.loadThickening * cbrt(child.mass), config.pipeExponent)
        }
    }
}

extension Branch {
    /// Distance from `point` to the surface along the stretch between a ball's node and
    /// the next ball, or the tip; nil if that is certainly more than `limit`.
    func surfaceDistance(to point: SIMD3<Double>, fromNode first: Int, limit: Double) -> Double? {
        func distance(_ position: SIMD3<Double>, _ s: Double) -> Double {
            simd_distance(position, point) - surfaceRadius(at: s)
        }
        let end = min(Double(first + Self.tissueStride) * spacing, length)
        var station = line.station(first)
        var nearest = (distance: Double.infinity, node: first)
        for node in first..<min(first + Self.tissueStride + 1, line.count) {
            if node > first { station = line.following(station, cell: node - 1, for: spacing) }
            let here = distance(station.position, Double(node) * spacing)
            if here < nearest.distance { nearest = (here, node) }
        }
        // Nothing on the stretch is further than one cell from a node before it, whose
        // tissue is at least as thick, or in the founder's horn at most half a cell thinner.
        guard nearest.distance - 1.5 * spacing <= limit else { return nil }

        // The limb is nearly straight over two cells, so there is one minimum.
        var low = max(Double(nearest.node - 1), Double(first)) * spacing
        var high = min(Double(nearest.node + 1) * spacing, end)
        for _ in 0..<16 {
            let third = (high - low) / 3
            let below = distance(sample(at: low + third).position, low + third)
            let above = distance(sample(at: high - third).position, high - third)
            if below <= above { high -= third } else { low += third }
        }
        let s = (low + high) / 2
        return min(nearest.distance, distance(sample(at: s).position, s))
    }
}
