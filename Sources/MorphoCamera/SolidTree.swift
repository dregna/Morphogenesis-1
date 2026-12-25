import MorphoCore
import simd

/// What the camera must not touch and what stands in its view: the organism's limbs as cones and its
/// sheets as triangles, copied, in a tree of boxes. Immutable, so any thread may ask it anything.
struct SolidTree: Sendable {
    /// A cone with round ends from `a` to `b`, whose fourth numbers are its radii, or the triangle `a`, `b`, `c`.
    struct Solid {
        var a: SIMD4<Float>, b: SIMD4<Float>
        /// For a cone, by how much more it is to be kept clear of at its two ends. For a triangle, its
        /// third corner, and that for all of it.
        var c: SIMD4<Float>
        /// The limb, or a sheet's place in the list of sheets.
        var owner: Int
        var kind: Kind
    }

    enum Kind: UInt8 {
        case limb, sheet
        /// Where a tip is about to grow: to be kept clear of, but not seen.
        case ahead
    }

    struct Nearest {
        /// Negative inside tissue.
        var distance: Double
        /// Unit vector from the solid to the point.
        var away: SIMD3<Double>
        var owner: Int
        var kind: Kind
    }

    struct Hit {
        var distance: Double
        /// Toward the side from which the ray came.
        var normal: SIMD3<Double>
        var owner: Int
    }

    private struct Box {
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)

        func squaredDistance(to point: SIMD3<Float>) -> Float {
            simd_length_squared(simd_max(simd_max(low - point, point - high), .zero))
        }

        /// Where a ray enters it, or infinity.
        func entry(_ origin: SIMD3<Float>, _ inverse: SIMD3<Float>, _ limit: Float) -> Float {
            // The last leaves may be empty.
            guard low.x <= high.x else { return .infinity }
            let one = (low - origin) * inverse, two = (high - origin) * inverse
            let first = max(simd_min(one, two).max(), 0), last = min(simd_max(one, two).min(), limit)
            return first <= last ? first : .infinity
        }
    }

    private let solids: [Solid]
    /// From where the places of the solids are seen. Everybody else's places are those in the world.
    let origin: SIMD3<Double>
    /// A complete binary tree: the children of `n` are `2n + 1` and `2n + 2`. Its leaves hold `leafSize` solids each.
    private let boxes: [Box]
    private let firstLeaf: Int
    private static let leafSize = 4

    var count: Int { solids.count }

    init(_ unsorted: [Solid], origin: SIMD3<Double> = .zero) {
        self.origin = origin
        // Along a curve that keeps neighbours together.
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        let centers = unsorted.map { solid -> SIMD3<Float> in
            let center = solid.kind == .sheet ? (solid.a.xyz + solid.b.xyz + solid.c.xyz) / 3 : (solid.a.xyz + solid.b.xyz) / 2
            (low, high) = (simd_min(low, center), simd_max(high, center))
            return center
        }
        let size = max((high - low).max(), 1e-6)
        let keys = centers.enumerated().map { index, center -> UInt64 in
            let cell = SIMD3<UInt32>(simd_clamp((center - low) / size * 1023, .zero, SIMD3(repeating: 1023)))
            // The place in the list makes the order, and with it everything, definite.
            return UInt64(Self.spread(cell.x) << 2 | Self.spread(cell.y) << 1 | Self.spread(cell.z)) << 32 | UInt64(index)
        }.sorted()
        let solids = keys.map { unsorted[Int($0 & 0xFFFF_FFFF)] }
        self.solids = solids

        var leaves = 1
        while leaves * Self.leafSize < solids.count { leaves *= 2 }
        firstLeaf = leaves - 1
        var boxes = [Box](repeating: Box(), count: 2 * leaves - 1)
        for (index, solid) in solids.enumerated() {
            let leaf = firstLeaf + index / Self.leafSize
            switch solid.kind {
            case .sheet:
                let pad = SIMD3(repeating: solid.c.w)
                boxes[leaf].low = simd_min(boxes[leaf].low, simd_min(simd_min(solid.a.xyz, solid.b.xyz), solid.c.xyz) - pad)
                boxes[leaf].high = simd_max(boxes[leaf].high, simd_max(simd_max(solid.a.xyz, solid.b.xyz), solid.c.xyz) + pad)
            case .limb, .ahead:
                let (one, two) = (SIMD3(repeating: solid.a.w + solid.c.x), SIMD3(repeating: solid.b.w + solid.c.y))
                boxes[leaf].low = simd_min(boxes[leaf].low, simd_min(solid.a.xyz - one, solid.b.xyz - two))
                boxes[leaf].high = simd_max(boxes[leaf].high, simd_max(solid.a.xyz + one, solid.b.xyz + two))
            }
        }
        for index in stride(from: firstLeaf - 1, through: 0, by: -1) {
            boxes[index].low = simd_min(boxes[2 * index + 1].low, boxes[2 * index + 2].low)
            boxes[index].high = simd_max(boxes[2 * index + 1].high, boxes[2 * index + 2].high)
        }
        self.boxes = boxes
    }

    /// The same solids as seen from the origin of the world, when their places are from `origin`.
    func seen(from origin: SIMD3<Double>) -> SolidTree { SolidTree(self, origin: origin) }

    private init(_ other: SolidTree, origin: SIMD3<Double>) { (solids, boxes, firstLeaf, self.origin) = (other.solids, other.boxes, other.firstLeaf, origin) }

    /// Every third bit of the result is one of the ten lowest of `x`.
    private static func spread(_ x: UInt32) -> UInt32 {
        var x = x & 0x3FF
        x = (x | x << 16) & 0x30000FF
        x = (x | x << 8) & 0x300F00F
        x = (x | x << 4) & 0x30C30C3
        return (x | x << 2) & 0x9249249
    }

    /// The solid nearest to `point`, if any is within `limit`, with what is to be kept clear about it.
    /// Without `padded`, the bare tissue counts.
    func nearest(to point: SIMD3<Double>, within limit: Double, padded: Bool = true) -> Nearest? {
        guard !solids.isEmpty, point.x.isFinite, point.y.isFinite, point.z.isFinite, !limit.isNaN else { return nil }
        let place = SIMD3<Float>(point - origin)
        // However far it may search, it never gets to the leaves that hold nothing: these are infinitely far.
        var best = Float(min(limit, 1e18)), found: (owner: Int, kind: Kind, from: SIMD3<Float>)?
        solids.withUnsafeBufferPointer { solids in
            boxes.withUnsafeBufferPointer { boxes in
                withUnsafeTemporaryAllocation(of: (Int32, Float).self, capacity: 64) { stack in
                    stack[0] = (0, boxes[0].squaredDistance(to: place))
                    var top = 1
                    while top > 0 {
                        top -= 1
                        let (node, square) = stack[top], index = Int(node)
                        if square > max(best, 0) * max(best, 0) { continue }
                        if index >= firstLeaf {
                            let first = (index - firstLeaf) * Self.leafSize
                            for at in first..<min(first + Self.leafSize, solids.count) {
                                guard padded || solids[at].kind != .ahead else { continue }
                                let (distance, from) = Self.distance(solids[at], place, padded: padded)
                                if distance < best { (best, found) = (distance, (solids[at].owner, solids[at].kind, from)) }
                            }
                            continue
                        }
                        let left = 2 * index + 1, one = boxes[left].squaredDistance(to: place), two = boxes[left + 1].squaredDistance(to: place)
                        // The nearer one goes on top.
                        stack[top] = one < two ? (Int32(left + 1), two) : (Int32(left), one)
                        stack[top + 1] = one < two ? (Int32(left), one) : (Int32(left + 1), two)
                        top += 2
                    }
                }
            }
        }
        guard let found else { return nil }
        let offset = place - found.from, length = simd_length(offset)
        return Nearest(distance: Double(best), away: length > 1e-7 ? SIMD3<Double>(offset / length) : SIMD3(0, 1, 0),
                       owner: found.owner, kind: found.kind)
    }

    /// The distance to a solid's surface, and the place on its axis or in its plane that is nearest.
    private static func distance(_ solid: Solid, _ point: SIMD3<Float>, padded: Bool) -> (Float, SIMD3<Float>) {
        let a = solid.a.xyz, b = solid.b.xyz
        if solid.kind == .sheet {
            let nearest = nearestPoint(to: point, a, b, solid.c.xyz)
            return (simd_distance(point, nearest) - (padded ? solid.c.w : 0), nearest)
        }
        let along = b - a, square = simd_length_squared(along)
        let t = square > 0 ? min(max(simd_dot(point - a, along) / square, 0), 1) : 0
        let nearest = a + t * along
        let radius = solid.a.w + (solid.b.w - solid.a.w) * t, pad = padded ? solid.c.x + (solid.c.y - solid.c.x) * t : 0
        return (simd_distance(point, nearest) - radius - pad, nearest)
    }

    /// The point of a triangle that is nearest to `p` (Ericson, Real-Time Collision Detection, 5.1.5).
    private static func nearestPoint(to p: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> SIMD3<Float> {
        let ab = b - a, ac = c - a, ap = p - a
        let d1 = simd_dot(ab, ap), d2 = simd_dot(ac, ap)
        if d1 <= 0 && d2 <= 0 { return a }
        let bp = p - b, d3 = simd_dot(ab, bp), d4 = simd_dot(ac, bp)
        if d3 >= 0 && d4 <= d3 { return b }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0 && d1 >= 0 && d3 <= 0 { return a + d1 / (d1 - d3) * ab }
        let cp = p - c, d5 = simd_dot(ab, cp), d6 = simd_dot(ac, cp)
        if d6 >= 0 && d5 <= d6 { return c }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0 && d2 >= 0 && d6 <= 0 { return a + d2 / (d2 - d6) * ac }
        let va = d3 * d6 - d5 * d4
        if va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0 { return b + (d4 - d3) / ((d4 - d3) + (d5 - d6)) * (c - b) }
        let sum = va + vb + vc
        guard sum != 0 else { return a }
        return a + ab * (vb / sum) + ac * (vc / sum)
    }

    /// What a ray meets first: the limb, and the sheet before it, if any. `direction` is a unit vector.
    func cast(from start: SIMD3<Double>, along direction: SIMD3<Double>, within limit: Double) -> (limb: Hit?, sheet: Hit?) {
        guard !solids.isEmpty else { return (nil, nil) }
        let from = SIMD3<Float>(start - origin), way = SIMD3<Float>(direction)
        // A ray along an axis must not divide by zero.
        let inverse = 1 / way.replacing(with: 1e-12, where: simd_abs(way) .< 1e-12)
        var limb = (distance: Float(limit), index: -1), sheet = (distance: Float(limit), index: -1)
        solids.withUnsafeBufferPointer { solids in
            boxes.withUnsafeBufferPointer { boxes in
                withUnsafeTemporaryAllocation(of: (Int32, Float).self, capacity: 64) { stack in
                    stack[0] = (0, boxes[0].entry(from, inverse, limb.distance))
                    var top = 1
                    while top > 0 {
                        top -= 1
                        let (node, entry) = stack[top], index = Int(node)
                        if entry >= limb.distance { continue }
                        if index >= firstLeaf {
                            let first = (index - firstLeaf) * Self.leafSize
                            for at in first..<min(first + Self.leafSize, solids.count) {
                                switch solids[at].kind {
                                case .limb:
                                    if var t = Self.meetsCone(solids[at], from, way), t < limb.distance {
                                        // Beside the thin end of what tapers one is within the cylinder, but not within the limb.
                                        if t == 0 { t = Self.entersTaper(solids[at], from, way, within: limb.distance) }
                                        if t < limb.distance { limb = (t, at) }
                                    }
                                case .sheet:
                                    if let t = Self.meetsTriangle(solids[at], from, way), t < sheet.distance { sheet = (t, at) }
                                case .ahead: break
                                }
                            }
                            continue
                        }
                        let left = 2 * index + 1
                        let one = boxes[left].entry(from, inverse, limb.distance), two = boxes[left + 1].entry(from, inverse, limb.distance)
                        let (near, far) = one < two ? ((Int32(left), one), (Int32(left + 1), two)) : ((Int32(left + 1), two), (Int32(left), one))
                        if far.1 < .infinity {
                            stack[top] = far
                            top += 1
                        }
                        if near.1 < .infinity {
                            stack[top] = near
                            top += 1
                        }
                    }
                }
            }
        }
        var hits: (limb: Hit?, sheet: Hit?)
        if limb.index >= 0 {
            let solid = solids[limb.index], point = from + limb.distance * way, axis = Self.distance(solid, point, padded: false).1
            let normal = point - axis, length = simd_length(normal)
            hits.limb = Hit(distance: Double(limb.distance), normal: length > 0 ? SIMD3<Double>(normal / length) : -direction, owner: solid.owner)
        }
        if sheet.index >= 0, sheet.distance < limb.distance {
            let solid = solids[sheet.index]
            let normal = simd_cross(solid.b.xyz - solid.a.xyz, solid.c.xyz - solid.a.xyz), length = simd_length(normal)
            let unit = length > 0 ? SIMD3<Double>(normal / length) : -direction
            hits.sheet = Hit(distance: Double(sheet.distance), normal: simd_dot(unit, direction) > 0 ? -unit : unit, owner: solid.owner)
        }
        return hits
    }

    /// Whether no limb stands between two places.
    func sees(_ target: SIMD3<Double>, from eye: SIMD3<Double>, short: Double = 0) -> Bool {
        let way = target - eye, length = simd_length(way)
        guard length > short else { return true }
        return cast(from: eye, along: way / length, within: length - short).limb == nil
    }

    /// Taken as a cylinder of its mean radius with round ends, which is near enough for looking.
    private static func meetsCone(_ solid: Solid, _ from: SIMD3<Float>, _ way: SIMD3<Float>) -> Float? {
        let a = solid.a.xyz, radius = (solid.a.w + solid.b.w) / 2, ba = solid.b.xyz - a, oa = from - a
        let baba = simd_dot(ba, ba), bard = simd_dot(ba, way), baoa = simd_dot(ba, oa)
        let rdoa = simd_dot(way, oa), oaoa = simd_dot(oa, oa)
        let qa = baba - bard * bard, qb = baba * rdoa - baoa * bard, qc = baba * oaoa - baoa * baoa - radius * radius * baba
        if qa > 1e-9 * baba {
            let h = qb * qb - qa * qc
            if h < 0 { return nil }
            let t = (-qb - h.squareRoot()) / qa, y = baoa + t * bard
            if y > 0 && y < baba { return t > 0 ? t : (qc < 0 ? 0 : nil) }
            let end = y <= 0 ? oa : from - solid.b.xyz
            return meetsBall(end, way, radius)
        }
        // Along the axis.
        return [meetsBall(oa, way, radius), meetsBall(from - solid.b.xyz, way, radius)].compactMap { $0 }.min()
    }

    /// Where a way that begins within the cylinder enters the limb itself: at once if it begins in it, and infinitely far if it goes past.
    private static func entersTaper(_ solid: Solid, _ from: SIMD3<Float>, _ way: SIMD3<Float>, within limit: Float) -> Float {
        let slope = abs(solid.b.w - solid.a.w) / max(simd_distance(solid.a.xyz, solid.b.xyz), 1e-6), careful = 1 / (1 + slope * slope).squareRoot()
        let end = min(limit, simd_distance(solid.a.xyz, solid.b.xyz) + 2 * max(solid.a.w, solid.b.w))
        var t: Float = 0
        for _ in 0..<32 {
            let gap = distance(solid, from + t * way, padded: false).0
            if gap <= 1e-3 * max(solid.a.w, solid.b.w) { return t }
            t += careful * gap
            if t >= end { return .infinity }
        }
        return t
    }

    private static func meetsBall(_ offset: SIMD3<Float>, _ way: SIMD3<Float>, _ radius: Float) -> Float? {
        let b = simd_dot(way, offset), c = simd_length_squared(offset) - radius * radius
        if c <= 0 { return 0 }
        let h = b * b - c
        guard h >= 0, b < 0 else { return nil }
        return -b - h.squareRoot()
    }

    private static func meetsTriangle(_ solid: Solid, _ from: SIMD3<Float>, _ way: SIMD3<Float>) -> Float? {
        let e1 = solid.b.xyz - solid.a.xyz, e2 = solid.c.xyz - solid.a.xyz, p = simd_cross(way, e2), det = simd_dot(e1, p)
        guard abs(det) > 1e-12 else { return nil }
        let s = from - solid.a.xyz, u = simd_dot(s, p) / det
        guard u >= 0, u <= 1 else { return nil }
        let q = simd_cross(s, e1), v = simd_dot(way, q) / det
        guard v >= 0, u + v <= 1 else { return nil }
        let t = simd_dot(e2, q) / det
        return t > 0 ? t : nil
    }

    /// How near the way from one place to another comes to anything. Gives up, with what it has, below `enough`.
    func clearance(from start: SIMD3<Double>, to end: SIMD3<Double>, enough: Double, within limit: Double) -> Double {
        let length = simd_distance(start, end), way = length > 0 ? (end - start) / length : .zero
        guard length.isFinite, limit.isFinite, enough.isFinite else { return -1 }
        var along = 0.0, least = limit
        // More steps than any way in or about an organism takes.
        for _ in 0..<20_000 {
            let here = nearest(to: start + along * way, within: limit)?.distance ?? limit
            least = min(least, here)
            if least < enough || along >= length { return least }
            // Within this stretch nothing can come nearer than half of what was just found, or than `enough`.
            along = min(along + max((here - enough) * 0.75, 0.25 * max(enough, 1e-3)), length)
        }
        return min(least, -1)
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
