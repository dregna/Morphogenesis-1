import MorphoCore
import simd

/// Places in the open water in and around the organism, and the free ways between them. They lie in
/// the middle of openings, so a way along them keeps far from tissue.
struct Roadmap: Sendable {
    struct Place: Sendable {
        var position: SIMD3<Double>
        /// Distance to the nearest solid.
        var clearance: Double
        /// Share of the directions from it that end on tissue: near 1 deep inside.
        var enclosure: Double
    }

    struct Way: Sendable {
        var to: Int
        var length: Double, clearance: Double
    }

    private(set) var places: [Place] = []
    private(set) var ways: [[Way]] = []
    /// The narrowest way that it knows.
    let least: Double

    init(tree: SolidTree, center: SIMD3<Double>, radius: Double) {
        least = max(0.011 * radius, 0.12)
        // Around the body, where all is open.
        for (shell, count) in [(1.25, 26), (2.0, 20), (3.2, 14)] {
            for index in 0..<count {
                let position = center + shell * radius * evenDirection(index, of: count, turned: shell)
                places.append(Place(position: position, clearance: min(tree.nearest(to: position, within: radius)?.distance ?? radius, radius), enclosure: 0))
            }
        }
        // Within it, from points that fill space evenly, moved to the middle of their opening.
        for index in 1...1100 where places.count < 300 {
            let cube = SIMD3(Self.halton(index, 2), Self.halton(index, 3), Self.halton(index, 5)) * 2 - 1
            guard simd_length_squared(cube) < 1 else { continue }
            var position = center + 1.1 * radius * cube
            guard var near = tree.nearest(to: position, within: 0.4 * radius), near.distance > 0.3 * least else { continue }
            for _ in 0..<3 {
                let next = position + near.away * max(0.5 * near.distance, least)
                guard let there = tree.nearest(to: next, within: 0.4 * radius), there.distance > near.distance else { break }
                (position, near) = (next, there)
            }
            guard near.distance >= 1.3 * least, places.allSatisfy({
                simd_distance($0.position, position) > 0.55 * max(min($0.clearance, 0.2 * radius), near.distance)
            }) else { continue }
            var closed = 0
            for ray in 0..<14 where tree.cast(from: position, along: evenDirection(ray, of: 14), within: 1.5 * radius).limb != nil { closed += 1 }
            places.append(Place(position: position, clearance: near.distance, enclosure: Double(closed) / 14))
        }

        ways = Array(repeating: [], count: places.count)
        for from in places.indices {
            let near = places.indices.filter { $0 != from }.map { (simd_distance_squared(places[$0].position, places[from].position), $0) }.sorted { $0 < $1 }.prefix(9)
            for (square, to) in near where !ways[from].contains(where: { $0.to == to }) {
                let clearance = tree.clearance(from: places[from].position, to: places[to].position, enough: least, within: 0.5 * radius)
                guard clearance >= least else { continue }
                ways[from].append(Way(to: to, length: square.squareRoot(), clearance: clearance))
                ways[to].append(Way(to: from, length: square.squareRoot(), clearance: clearance))
            }
        }
    }

    /// The same elsewhere.
    func moved(by shift: SIMD3<Double>) -> Roadmap {
        var map = self
        for index in map.places.indices { map.places[index].position += shift }
        return map
    }

    private static func halton(_ index: Int, _ base: Int) -> Double {
        var (index, share, result) = (index, 1.0, 0.0)
        while index > 0 {
            share /= Double(base)
            result += share * Double(index % base)
            index /= base
        }
        return result
    }

    /// The places from which a free way leads straight to `point`, nearest first.
    private func doors(to point: SIMD3<Double>, tree: SolidTree, clearance: Double) -> [(place: Int, length: Double)] {
        var doors: [(place: Int, length: Double)] = []
        let sorted = places.indices.map { (simd_distance_squared(places[$0].position, point), $0) }.sorted { $0 < $1 }
        for (square, index) in sorted.prefix(28) where doors.count < 5 {
            if tree.clearance(from: point, to: places[index].position, enough: clearance, within: 4 * clearance) >= clearance {
                doors.append((index, square.squareRoot()))
            }
        }
        return doors
    }

    /// A way from one point to another by known places, those included, or nil if there is none. `clearances`
    /// are what must be kept at the two ends. With `inward`, ways through the inside count for less.
    func route(from start: SIMD3<Double>, to end: SIMD3<Double>, tree: SolidTree, clearances: (Double, Double), inward: Double = 0) -> [SIMD3<Double>]? {
        let entries = doors(to: start, tree: tree, clearance: min(clearances.0, least)), exits = doors(to: end, tree: tree, clearance: min(clearances.1, least))
        guard !entries.isEmpty, !exits.isEmpty else { return nil }
        var cost = [Double](repeating: .infinity, count: places.count), before = [Int](repeating: -1, count: places.count)
        var isDone = [Bool](repeating: false, count: places.count)
        for (place, length) in entries { cost[place] = length }
        while true {
            var here = -1
            for index in places.indices where !isDone[index] && cost[index] < (here < 0 ? .infinity : cost[here]) { here = index }
            guard here >= 0 else { break }
            isDone[here] = true
            for way in ways[here] {
                // Narrow ways are longer than they are.
                let through = (places[here].enclosure + places[way.to].enclosure) / 2
                let price = way.length * (1 + 2 * least / way.clearance) * (1 + inward * (1 - through))
                if cost[here] + price < cost[way.to] { (cost[way.to], before[way.to]) = (cost[here] + price, here) }
            }
        }
        guard let exit = exits.filter({ cost[$0.place] < .infinity }).min(by: { (cost[$0.place] + $0.length, $0.place) < (cost[$1.place] + $1.length, $1.place) }) else { return nil }
        var route = [end], at = exit.place
        while at >= 0 {
            route.append(places[at].position)
            at = before[at]
        }
        route.append(start)
        return route.reversed()
    }
}
