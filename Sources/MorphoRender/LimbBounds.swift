import simd

/// What is known about a stretch of a limb without looking at its nodes.
struct Stretch: Equatable {
    var center = SIMD3<Float>.zero
    /// Largest distance of the centreline from `center`.
    var reach: Float = 0
    /// Largest radius.
    var girth: Float = 0
    /// How strongly the outline bends at most: curvature of the centreline and of the radius.
    var bend: Float = 0

    init() {}

    /// Around two neighbours.
    init(_ a: Stretch, _ b: Stretch) {
        let distance = simd_distance(a.center, b.center)
        if distance + b.reach <= a.reach {
            (center, reach) = (a.center, a.reach)
        } else if distance + a.reach <= b.reach {
            (center, reach) = (b.center, b.reach)
        } else {
            reach = (distance + a.reach + b.reach) / 2
            center = a.center + (b.center - a.center) * ((reach - a.reach) / distance)
            // Rounding must not let anything out.
            reach *= 1.000_01
        }
        girth = max(a.girth, b.girth)
        bend = max(a.bend, b.bend)
    }
}

/// A binary tree of stretches over a limb. A leaf spans `leafCells` cells, a node of the next
/// level two leaves, and so on up to one that spans the limb.
struct LimbBounds: Equatable {
    static let leafCells = 8

    private(set) var stretches: [Stretch] = []
    /// Where each level starts, leaves first, and where the last one ends.
    private(set) var levels: [Int] = [0]

    var top: Int { levels.count - 2 }
    func count(at level: Int) -> Int { levels[level + 1] - levels[level] }
    subscript(level: Int, index: Int) -> Stretch { stretches[levels[level] + index] }
    var whole: Stretch { stretches[stretches.count - 1] }
    var leaves: ArraySlice<Stretch> { stretches[..<levels[1]] }

    /// `positions` and `girths` have a node before the first and one after the last. The stretches lie as seen from `origin`.
    init(positions: [SIMD3<Double>], girths: [Float], spacing: Double, origin: SIMD3<Double> = .zero) {
        let cells = positions.count - 3
        let perUnit = Float(1 / (spacing * spacing))
        for first in stride(from: 0, to: cells, by: Self.leafCells) {
            let nodes = (first + 1)...(min(first + Self.leafCells, cells) + 1)
            var stretch = Stretch()
            var low = positions[nodes.lowerBound], high = low
            for node in nodes {
                low = simd_min(low, positions[node])
                high = simd_max(high, positions[node])
                stretch.girth = max(stretch.girth, girths[node])
                let turn = simd_length(positions[node - 1] - 2 * positions[node] + positions[node + 1])
                let swell = abs(girths[node - 1] - 2 * girths[node] + girths[node + 1])
                stretch.bend = max(stretch.bend, (Float(turn) + swell) * perUnit)
            }
            let center = (low + high) / 2
            stretch.center = SIMD3<Float>(center - origin)
            for node in nodes { stretch.reach = max(stretch.reach, Float(simd_distance(positions[node], center))) }
            // The spline may leave the hull of its nodes by an eighth of a cell at worst.
            stretch.reach += Float(spacing) / 8 + 1e-5
            stretches.append(stretch)
        }
        levels.append(stretches.count)
        while count(at: top) > 1 {
            let below = levels[top]..<levels[top + 1]
            for index in stride(from: below.lowerBound, to: below.upperBound, by: 2) {
                stretches.append(index + 1 < below.upperBound ? Stretch(stretches[index], stretches[index + 1])
                                     : stretches[index])
            }
            levels.append(stretches.count)
        }
    }
}
