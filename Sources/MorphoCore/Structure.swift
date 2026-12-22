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
/// however stout the child becomes.
struct Taper: Equatable {
    /// What a child asks its parent to carry.
    struct Support: Equatable {
        let attachS: Double
        /// In units of radius^n.
        var area = 0.0
        /// Distance behind the tip from which the load is carried in full.
        var fade = 0.0
    }

    private let scale: Double
    let tipRadius: Double
    private let thickening: Double
    private let taperExponent: Double
    private let pipeExponent: Double
    /// The length of the branch. Growth keeps this up to date.
    var length = 0.0
    /// Thickening by age and energy flow; 1 at birth.
    private(set) var consolidation = 1.0
    /// One for each child, by ascending attachment.
    private(set) var supports: [Support] = []

    /// Length behind the tip, at scale 1, at which the taper exponent does not matter.
    private static let referenceLength = 21.0
    /// Length of a load's fade, in units of the radius that the load alone calls for.
    private static let fadeRatio = 3.0
    /// Relative change of radius that is worth reporting.
    static let meaningfulChange = 0.01

    /// `config` is the branch's own, as its genome expresses it.
    init(scale: Double, config: SimConfig) {
        self.scale = scale
        tipRadius = config.growthRadius * config.structuralThickness * scale
        thickening = config.thickening
        taperExponent = config.taperExponent
        pipeExponent = config.pipeExponent
    }

    func radius(at s: Double) -> Double {
        let own = ownRadius(at: s), area = supportedArea(at: s)
        return area > 0 ? pow(pow(own, pipeExponent) + area, 1 / pipeExponent) : own
    }

    private func ownRadius(at s: Double) -> Double {
        guard thickening > 0, s < length else { return tipRadius }
        let behindTip = (length - s) / (scale * Self.referenceLength)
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
            // As a radius this is R·x(2 − x) with x = distance / 3R. It rises with R as
            // well as with the distance, so neither growth nor a new load thins the limb,
            // and its slope is at most 2/3 for any load.
            if behindTip < support.fade {
                let x = behindTip / support.fade
                area *= pow(x * (2 - x), pipeExponent)
            }
            total += area
        }
        return total
    }

    mutating func addSupport(attachS: Double) {
        supports.append(Support(attachS: attachS))
    }

    /// Takes on new loads and age, which count only where they exceed the present ones.
    /// Changes too small to matter are left to accumulate. Returns whether it changed.
    mutating func strengthen(areas: [Double], consolidation newConsolidation: Double) -> Bool {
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
            digest.add(support.attachS)
            digest.add(support.area)
        }
    }
}

extension Branch {
    /// Adapts the structure to age, energy flow and what the children have become.
    /// Returns whether radii changed.
    func strengthen(children: [Branch], time: Double, config: SimConfig) -> Bool {
        let radius = self.radius
        // Its own volume, taken as a cone's, and everything it carries.
        mass = .pi / 3 * radius * radius * length + children.reduce(0) { $0 + $1.mass }

        let age = (time - bornAt) * config.growthVelocity
        let consolidation = (1 + config.ageThickening * age / (age + config.ageOfConsolidation)) * energyFlow
        // A child needs its own cross-section, apart from that of a bare tip, so that a
        // newborn asks for nothing at first. And it needs a limb fit to bear its weight:
        // the radius that carries a load grows as the cube root of the load.
        let areas = children.map { child in
            pow(child.radius, config.pipeExponent) - pow(child.taper.tipRadius, config.pipeExponent)
                + pow(config.loadThickening * cbrt(child.mass), config.pipeExponent)
        }
        return taper.strengthen(areas: areas, consolidation: consolidation)
    }
}

extension Branch {
    /// Distance from `point` to the surface along the stretch between a ball's node and
    /// the next ball, or the tip; nil if that is certainly more than `limit`.
    func surfaceDistance(to point: SIMD3<Double>, fromNode first: Int, limit: Double) -> Double? {
        func distance(_ position: SIMD3<Double>, _ s: Double) -> Double {
            simd_distance(position, point) - taper.radius(at: s)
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
        // tissue is at least as thick.
        guard nearest.distance - spacing <= limit else { return nil }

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
