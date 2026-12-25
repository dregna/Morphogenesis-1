import Foundation
import MorphoCore
import simd

/// What there is to see from inside the body.
extension RegionFinder {
    /// Limbs that wind about themselves by a whole turn or more with room in the middle for the eye to pass.
    func coils() -> [Region] {
        let least = roadmap.least
        var found: [(size: Double, index: Int, middle: SIMD3<Double>, axis: SIMD3<Double>, turn: Range<Int>, room: Double)] = []
        for (index, limb) in sample.limbs.enumerated() where limb.isLiving && limb.points.count > 8 && limb.length > 12 * least {
            let course = outline(limb), points = course.map { SIMD3<Double>($0.xyz) }, girths = course.map { Double($0.w) }, last = points.count - 2
            let ways = (0..<last).map { simd_normalize(points[$0 + 1] - points[$0] + SIMD3(1e-12, 0, 0)) }
            var best: (room: Double, middle: SIMD3<Double>, axis: SIMD3<Double>, turn: Range<Int>)?
            var from = 0
            while from < last - 5 {
                // One turn from there.
                var angle = 0.0, axis = SIMD3<Double>.zero, to = from
                while to < last - 1, angle < 2 * .pi {
                    let across = simd_cross(ways[to], ways[to + 1])
                    angle += atan2(simd_length(across), simd_dot(ways[to], ways[to + 1]))
                    axis += across
                    to += 1
                }
                guard angle >= 2 * .pi, simd_length(axis) > 1e-9 else { break }
                axis = simd_normalize(axis)
                // Those that are left in place by the turn: the middle of its places, each as heavy as the way that it stands for.
                let turn = from..<to + 1, middle = points[turn].reduce(.zero, +) / Double(turn.count)
                var room = Double.infinity
                for place in turn {
                    let offset = points[place] - middle
                    room = min(room, simd_length(offset - simd_dot(offset, axis) * axis) - girths[place])
                }
                if room > best?.room ?? 2 * least { best = (room, middle, axis, turn) }
                from += max(turn.count / 6, 1)
            }
            if let best { found.append((best.room, index, best.middle, best.axis, best.turn, best.room)) }
        }
        return largest(10, of: found.enumerated().map { ($1.size, $0) }).map { size, at, rank in
            let coil = found[at], limb = sample.limbs[coil.index], points = Array(outline(limb))
            let step = max(coil.turn.count / 10, 1)
            var region = region(.coil, limb.id, of: coil.index, stride(from: coil.turn.lowerBound, to: coil.turn.upperBound, by: step).map { SIMD4<Double>(points[$0]) }, size: limb.length)
            (region.center, region.normal, region.rank, region.rarity) = (coil.middle, coil.axis, rank, 0.5 + 0.3 * rank)
            return region
        }
    }

    /// Places deep inside from where great limbs are seen to cross overhead.
    func vaults() -> [Region] {
        // Neither at the edge nor in a cleft. A slender body closes in few places by half; what stands overhead the rays tell.
        let deep = roadmap.places.filter { $0.enclosure > 0.28 && $0.clearance > 0.03 * bodyRadius && simd_distance($0.position, center) < 0.7 * bodyRadius }
            .sorted { ($0.enclosure * $0.clearance.squareRoot(), $1.position.x) > ($1.enclosure * $1.clearance.squareRoot(), $0.position.x) }.prefix(8)
        var regions: [Region] = []
        for place in deep {
            var best: (worth: Double, region: Region)?
            for step in 0..<8 {
                let turn = Double(step) * .pi / 4, forward = SIMD3(0.77 * cos(turn), 0.64, 0.77 * sin(turn)), right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0))), up = simd_cross(right, forward)
                var limbs: [BranchID: (count: Int, girth: Double)] = [:], points: [SIMD3<Double>] = [], sum = 0.0, films = 0
                for ray in 0..<28 {
                    let x = (Double(ray % 7) - 3) / 3 * 0.62, y = (Double(ray / 7) - 1.5) / 1.5 * 0.36, way = simd_normalize(forward + x * right + y * up)
                    let hits = tree.cast(from: place.position, along: way, within: 1.2 * bodyRadius)
                    if hits.sheet != nil { films += 1 }
                    guard let hit = hits.limb, let owner = index(hit.owner), sample.limbs[owner].radius > 0.012 * bodyRadius else { continue }
                    limbs[hit.owner, default: (0, sample.limbs[owner].radius)].count += 1
                    points.append(place.position + hit.distance * way)
                    sum += hit.distance
                }
                // Several, and open water between them.
                guard limbs.count >= 3, (9...23).contains(points.count),
                      let stoutest = limbs.max(by: { ($0.value.girth * Double($0.value.count), $1.key) < ($1.value.girth * Double($1.value.count), $0.key) }), let owner = index(stoutest.key) else { continue }
                let distance = sum / Double(points.count), worth = Double(min(limbs.count, 7)) / 7 + limbs.values.reduce(0) { $0 + min($1.girth, 3) } / 9 + Double(min(films, 8)) / 12 + min(distance / bodyRadius, 0.5)
                guard worth > best?.worth ?? 0 else { continue }
                let target = place.position + distance * simd_normalize(forward)
                var region = region(.vault, stoutest.key, of: owner, stride(from: 0, to: points.count, by: 2).map { SIMD4(points[$0], 0) }, size: distance)
                (region.center, region.radius, region.stand) = (target, 0.5 * distance, place.position)
                (region.rank, region.rarity, region.activity) = (min(worth / 2, 1), 0.7, 0)
                best = (worth, region)
            }
            // Under each great limb the best place.
            guard let best = best else { continue }
            if let known = regions.firstIndex(where: { $0.key == best.region.key }) {
                if best.region.rank > regions[known].rank { regions[known] = best.region }
            } else {
                regions.append(best.region)
            }
        }
        return regions
    }
}
