import Foundation
import simd

/// A smooth way through open water: a spline through points at nearly equal distances.
struct Route: Codable, Equatable {
    private(set) var points: [SIMD3<Double>]
    /// Length of the way up to each point.
    private var lengths: [Double]
    var length: Double { lengths.last ?? 0 }

    init(_ points: [SIMD3<Double>]) {
        self.points = points.isEmpty ? [.zero] : points
        lengths = []
        measure()
    }

    private mutating func measure() {
        lengths = [0]
        for (a, b) in zip(points, points.dropFirst()) { lengths.append(lengths.last! + simd_distance(a, b)) }
    }

    /// Through the same places, with `count` points at equal distances.
    func resampled(_ count: Int) -> Route {
        var result: [SIMD3<Double>] = [], segment = 0
        for index in 0..<count {
            let s = length * Double(index) / Double(count - 1)
            while segment < points.count - 2, lengths[segment + 1] < s { segment += 1 }
            let part = points.count < 2 ? 0 : (s - lengths[segment]) / max(lengths[segment + 1] - lengths[segment], 1e-12)
            result.append(points.count < 2 ? points[0] : points[segment] + min(max(part, 0), 1) * (points[segment + 1] - points[segment]))
        }
        return Route(result)
    }

    /// The place after `s` units of the way, and its change per unit.
    func place(at s: Double) -> (point: SIMD3<Double>, tangent: SIMD3<Double>) {
        guard points.count > 1, length > 0 else { return (points[0], .zero) }
        let s = min(max(s, 0), length)
        let next = min(max(lengths.partitioningIndex { $0 >= s }, 1), points.count - 1), k = next - 1
        let span = max(lengths[next] - lengths[k], 1e-12), x = (s - lengths[k]) / span
        // Slopes from the neighbours on both sides, per unit of the way, so that uneven spacing does no harm.
        func slope(_ index: Int) -> SIMD3<Double> {
            let a = max(index - 1, 0), b = min(index + 1, points.count - 1)
            return (points[b] - points[a]) / max(lengths[b] - lengths[a], 1e-12)
        }
        let p = points[k], q = points[next], m = slope(k) * span, n = slope(next) * span
        let d = q - p, c2 = 3 * d - 2 * m - n, c3 = m + n - 2 * d
        return (p + x * (m + x * (c2 + x * c3)), (m + x * (2 * c2 + 3 * x * c3)) / span)
    }

    /// How far each point should keep from tissue: as far as `berth`, but no further than its ends allow.
    private func berth(at index: Int, _ berth: Double, _ ends: (Double, Double)) -> Double {
        min(berth, 0.9 * ends.0 + 0.5 * lengths[index], 0.9 * ends.1 + 0.5 * (length - lengths[index]))
    }

    /// Draws it straight like a rubber band that tissue pushes away. The ends stay where they are.
    mutating func relax(in tree: SolidTree, berth: Double, ends: (Double, Double), tension: Double = 0.5) {
        guard points.count > 2 else { return }
        for index in 1..<points.count - 1 {
            points[index] += tension * ((points[index - 1] + points[index + 1]) / 2 - points[index])
            push(index, in: tree, berth: berth, ends: ends)
        }
        measure()
    }

    private mutating func push(_ index: Int, in tree: SolidTree, berth: Double, ends: (Double, Double)) {
        let need = self.berth(at: index, berth, ends)
        if let near = tree.nearest(to: points[index], within: need) { points[index] += 0.7 * (need - near.distance) * near.away }
    }

    /// Yields a little at one point, where tissue has grown toward the way. `shift` is by how much the way lies elsewhere by now.
    mutating func yield(at index: Int, in tree: SolidTree, berth: Double, ends: (Double, Double), shift: SIMD3<Double>) {
        guard index > 0, index < points.count - 1 else { return }
        let need = self.berth(at: index, berth, ends)
        guard let near = tree.nearest(to: points[index] + shift, within: need) else { return }
        points[index] += 0.1 * (need - near.distance) * near.away
        measure()
    }

    /// The first point that lies beyond `s` units of the way, and how far along each lies.
    func index(beyond s: Double) -> Int { min(lengths.partitioningIndex { $0 > s }, points.count - 1) }
    func length(to index: Int) -> Double { lengths[index] }

    /// How near it comes to anything.
    func clearance(in tree: SolidTree, enough: Double) -> Double {
        zip(points, points.dropFirst()).reduce(.infinity) { least, pair in
            least < enough ? least : min(least, tree.clearance(from: pair.0, to: pair.1, enough: enough, within: 8 * enough + 1))
        }
    }

    mutating func start(at point: SIMD3<Double>) {
        points[0] = point
        measure()
    }

    var isSound: Bool {
        !points.isEmpty && points.count <= 200 && points.allSatisfy(isPlace) && Route(points) == self
    }
}

/// Whether a point can be somewhere about an organism, which may have gone far in its life. How large it is, and where, only the world tells.
func isPlace(_ point: SIMD3<Double>) -> Bool { simd_length(point) < 1e9 }
