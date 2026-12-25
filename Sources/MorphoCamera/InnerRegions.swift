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

    /// Places from where great limbs are seen to arch overhead, with open water between them. One goes in beneath them, looks along the
    /// hall at first (`foot`), and then up into its roof (`center`).
    func vaults() -> [Region] {
        let isGreat = { (limb: WorldSample.Limb) in limb.radius > 0.012 * bodyRadius }
        let courses = sample.limbs.filter { isGreat($0) && $0.length > 0.1 * bodyRadius }.map { limb in (0...8).map { place(limb, at: Double($0) / 8) } }
        // First by where the limbs run: how many stand high above a place, how stout they look from there, and to how many sides of it.
        let under = roadmap.places.compactMap { place -> (worth: Double, place: Roadmap.Place)? in
            guard place.clearance > 0.02 * bodyRadius, simd_distance(place.position, center) < 0.85 * bodyRadius else { return nil }
            var stout = 0.0, count = 0, sides: UInt8 = 0
            for course in courses {
                var most = 0.0
                for point in course {
                    let way = SIMD3(point.x, point.y, point.z) - place.position, distance = max(simd_length(way), 1e-6)
                    guard distance < 0.7 * bodyRadius, way.y > 0.45 * distance else { continue }
                    sides |= 1 << ((way.x > 0 ? 1 : 0) + (way.z > 0 ? 2 : 0) + (abs(way.x) > abs(way.z) ? 4 : 0))
                    if way.y > 0.65 * distance { most = max(most, min(point.w / distance / 0.05, 1)) }
                }
                (stout, count) = (stout + most, count + (most > 0 ? 1 : 0))
            }
            guard count >= 3 else { return nil }
            return (min(stout, 5) / 5 + Double(sides.nonzeroBitCount) / 8 + place.enclosure, place)
        }.sorted { ($0.worth, $1.place.position.x) > ($1.worth, $0.place.position.x) }

        var regions: [Region] = []
        for (_, place) in under.prefix(10) {
            var best: (worth: Double, region: Region)?
            for step in 0..<6 {
                // Not straight up, where a picture has no horizon. First across the middle of the body, and from there all around: by where it is in the body
                // and not in the world, or the halls would hang on how far that has gone.
                let turn = Double(step) * .pi / 3 + atan2(center.z - place.position.z, center.x - place.position.x), level = SIMD3(cos(turn), 0, sin(turn)), forward = 0.6 * level + SIMD3(0, 0.8, 0)
                let right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0))), up = simd_cross(right, forward)
                var limbs: [BranchID: (count: Int, look: Double)] = [:], over: Set<BranchID> = [], points: [SIMD3<Double>] = [], sum = 0.0, films = 0, glow = 0.0
                for ray in 0..<28 {
                    let x = (Double(ray % 7) - 3) / 3 * 0.7, y = (Double(ray / 7) - 1.5) / 1.5 * 0.4, way = simd_normalize(forward + x * right + y * up)
                    let hits = tree.cast(from: place.position, along: way, within: 1.2 * bodyRadius)
                    if hits.sheet != nil { films += 1 }
                    guard let hit = hits.limb, let owner = index(hit.owner), isGreat(sample.limbs[owner]) else { continue }
                    limbs[hit.owner, default: (0, 0)].count += 1
                    // In the upper half, where the roof should be.
                    if ray >= 14 { over.insert(hit.owner) }
                    limbs[hit.owner]!.look = max(limbs[hit.owner]!.look, min(sample.limbs[owner].radius / max(hit.distance, 1e-6) / 0.08, 1))
                    glow += sample.limbs[owner].glow / 28
                    points.append(place.position + hit.distance * way)
                    sum += hit.distance
                }
                // Several, and open water between them.
                guard limbs.count >= 3, (7...21).contains(points.count),
                      let stoutest = limbs.max(by: { ($0.value.look * Double($0.value.count), $1.key) < ($1.value.look * Double($1.value.count), $0.key) }), let owner = index(stoutest.key) else { continue }
                // Along the hall there must be something, and no wall. Over empty water the gaze begins higher.
                var low = level, rise = 0.0, ahead: [Double] = []
                for height in [0.15, 0.4, 0.7] where ahead.count < 2 {
                    (low, rise) = (simd_normalize(level + SIMD3(0, height, 0)), height - 0.15)
                    ahead = (0..<6).compactMap { ray in
                        let way = simd_normalize(low + (Double(ray % 3) - 1) * 0.5 * right + SIMD3(0, ray < 3 ? -0.15 : 0.25, 0))
                        return tree.cast(from: place.position, along: way, within: bodyRadius).limb?.distance
                    }
                }
                let distance = min(sum / Double(points.count), 0.6 * bodyRadius), isBarred = (ahead.min() ?? 0) < 0.15 * distance || ahead.count < 2
                let worth = Double(min(limbs.count, 6)) / 6 + limbs.values.reduce(0) { $0 + $1.look } / 4 + Double(min(films, 8)) / 12 + glow + Double(min(over.count, 4)) / 4 - (isBarred ? 0.6 : 0) - 0.6 * rise
                guard worth > best?.worth ?? 0 else { continue }
                var region = region(.vault, stoutest.key, of: owner, stride(from: 0, to: points.count, by: 2).map { SIMD4(points[$0], 0) }, size: distance)
                (region.center, region.radius, region.stand, region.foot) = (place.position + distance * forward, 0.5 * distance, place.position, place.position + distance * low)
                (region.rank, region.rarity, region.activity) = (min(worth / 3, 1), 0.7, 0)
                best = (worth, region)
            }
            // Under each great limb the best place.
            guard let best else { continue }
            if let known = regions.firstIndex(where: { $0.key == best.region.key }) {
                if best.region.rank > regions[known].rank { regions[known] = best.region }
            } else {
                regions.append(best.region)
            }
        }
        return regions
    }
}
