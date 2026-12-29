import Foundation
import simd

/// THE WALLS. Between two neighbouring organs the skin rises into a thin fold. How that fold looks is not drawn: it is computed here once, for a number of
/// folds that differ only by chance, and kept in `folds.bin`.
///  1. Mechanics: an elastic sheet held at its foot and at its two posts, whose free rim grows faster than its foot. The rim has more length than room and must
///     buckle; as it grows on, the waves part into finer waves. Stretching, bending, and contact with itself; followed through `stages` steps of growth.
///  2. Veins: a net of vessels that feeds every point of the sheet while demand wanders about. Vessels that carry much widen, the others wither (Hu & Cai; Corson;
///     Katifori). So a hierarchy with loops comes out.
///  3. Death: tissue dies first where it is farthest from a strong vein and from the foot. The time of death of each point is lowered to that of the best way
///     from it to the foot; so whatever is alive, at any moment, hangs together and is rooted.
struct Folds {
    static let kinds = 16, stages = 24, nu = 129, nv = 65, tall: Float = 0.9, fu = 960, fv = 864
    var moved: [SIMD4<Float>], tissue: [SIMD2<Float>]          // displacement along, sideways, up (in lengths of the fold) [kind][stage][v][u]; relief of the veins and time of death (0...1) [kind][v][u]
    static func load(_ path: String) -> Folds {
        let a = kinds * stages * nu * nv, b = kinds * fu * fv; if let d = FileManager.default.contents(atPath: path), d.count == a * 16 + b * 8 { return d.withUnsafeBytes { p in Folds(moved: Array(p.bindMemory(to: SIMD4<Float>.self)[0..<a]), tissue: Array(UnsafeRawBufferPointer(rebasing: p[(a * 16)...]).bindMemory(to: SIMD2<Float>.self))) } }
        var f = Folds(moved: .init(repeating: .zero, count: a), tissue: .init(repeating: .zero, count: b)); let t0 = Date()
        f.moved.withUnsafeMutableBufferPointer { m in f.tissue.withUnsafeMutableBufferPointer { t in nonisolated(unsafe) let m = m, t = t; DispatchQueue.concurrentPerform(iterations: kinds) { k in let v = veins(k); for i in 0..<(fu * fv) { t[k * fu * fv + i] = v[i] }; let s = buckle(k, v); for i in 0..<s.count { m[k * stages * nu * nv + i] = s[i] } } } }
        print("folds computed in", Date().timeIntervalSince(t0), "s"); var d = Data(); f.moved.withUnsafeBytes { d.append(contentsOf: $0) }; f.tissue.withUnsafeBytes { d.append(contentsOf: $0) }; FileManager.default.createFile(atPath: path, contents: d); return f
    }
    struct Chance { var s: UInt64; init(_ k: Int) { s = UInt64(k + 1) &* 0x9E3779B97F4A7C15; for _ in 0..<5 { _ = next() } }; mutating func next() -> Float { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Float(s >> 40) / Float(1 << 24) } }

    // 1
    static func buckle(_ kind: Int, _ tissue: [SIMD2<Float>]) -> [SIMD4<Float>] {
        var c = Chance(kind + 100); let n = nu * nv, du = 1 / Float(nu - 1), dv = tall / Float(nv - 1); typealias V = SIMD3<Float>
        var x = [V](repeating: .zero, count: n), old = x, f = x, lap = x, out: [SIMD4<Float>] = []; out.reserveCapacity(n * stages)
        let w = (0..<6).map { i in (Float(i) + 1.3 + c.next(), c.next() * 6.283, (c.next() - 0.5) / (Float(i) + 1.5)) }
        for j in 0..<nv { for i in 0..<nu { let u = Float(i) * du, v = Float(j) / Float(nv - 1); var s: Float = 0; for q in w { s += q.2 * sin(q.0 * .pi * u + q.1) }; x[j * nu + i] = V(u, s * 0.02 * v * v * sin(.pi * u) * 2, v * tall) } }; old = x
        // how much more each point grows than the foot: most at the rim, and more between the veins than on them
        var soft = [Float](repeating: 0, count: n); for j in 0..<nv { for i in 0..<nu { let a = min(fu - 1, i * (fu - 1) / (nu - 1)), b = min(fv - 1, j * (fv - 1) / (nv - 1)); soft[j * nu + i] = 1 - tissue[b * fu + a].x } }
        for stage in 0..<stages {
            let steps = stage == 0 ? 50 : 700; let g0 = Float(max(stage - 1, 0)) / Float(stages - 1), g1 = Float(stage) / Float(stages - 1)
            for step in 0..<steps {
                let g = g0 + (g1 - g0) * min(1, Float(step) / Float(steps) * 1.6); f.withUnsafeMutableBufferPointer { f in lap.withUnsafeMutableBufferPointer { lap in x.withUnsafeBufferPointer { x in soft.withUnsafeBufferPointer { soft in
                    for i in 0..<n { f[i] = .zero; lap[i] = .zero }
                    @inline(__always) func link(_ a: Int, _ b: Int, _ l: Float, _ k: Float) { let d = x[b] - x[a], r = simd_length(d), q = d * (k * (1 - l / max(r, 1e-9))); f[a] += q; f[b] -= q }
                    for j in 0..<nv { let v = Float(j) / Float(nv - 1), e = 1.7 * g * pow(v, 2.8), up = 1 + 0.12 * g * v; for i in 0..<nu { let a = j * nu + i, more = 0.10 * g * v * soft[a]; let lu = du * (1 + e + more), lv = dv * (up + more), ld = (lu * lu + lv * lv).squareRoot()
                        if i + 1 < nu { link(a, a + 1, lu, 1) }; if j + 1 < nv { link(a, a + nu, lv, 1); if i + 1 < nu { link(a, a + nu + 1, ld, 0.5) }; if i > 0 { link(a, a + nu - 1, ld, 0.5) } } } }
                    let kb: Float = 0.20, ru: Float = 1, rv = (du / dv) * (du / dv)
                    for j in 0..<nv { for i in 1..<(nu - 1) { let a = j * nu + i; lap[a] = (x[a - 1] + x[a + 1] - 2 * x[a]) * ru; if j > 0 && j + 1 < nv { lap[a] += (x[a - nu] + x[a + nu] - 2 * x[a]) * rv } } }
                    for j in 0..<nv { for i in 1..<(nu - 1) { let a = j * nu + i, l = lap[a] * kb; f[a - 1] -= l * ru; f[a + 1] -= l * ru; f[a] += l * 2 * ru; if j > 0 && j + 1 < nv { f[a - nu] -= l * rv; f[a + nu] -= l * rv; f[a] += l * 2 * rv } } }
                } } } }
                // the bodies of the organs on both sides leave it only so much room; and it cannot pass through itself
                for i in 0..<n { let v = x[i].z / tall, room = 0.10 + 0.24 * min(max(v, 0), 1.2), s = x[i].y; if abs(s) > room { f[i].y -= (s > 0 ? 1 : -1) * (abs(s) - room) * 0.15 }; f[i].x += x[i].x < 0.02 ? (0.02 - x[i].x) * 0.05 : x[i].x > 0.98 ? (0.98 - x[i].x) * 0.05 : 0 }
                if step % 4 == 0 { touch(x, &f) }
                let dt: Float = 0.045, keep: Float = 0.994; for j in 1..<nv { for i in 1..<(nu - 1) { let a = j * nu + i, now = x[a]; x[a] = now + (now - old[a]) * keep + f[a] * dt; old[a] = now } }
                for j in 1..<nv { let v = Float(j) / Float(nv - 1); for i in [0, nu - 1] { x[j * nu + i].z = v * tall * (1 + 0.05 * g * v); old[j * nu + i] = x[j * nu + i] } }
            }
            for j in 0..<nv { for i in 0..<nu { let p = x[j * nu + i]; out.append(SIMD4(p.x - Float(i) * du, p.y, p.z - Float(j) * dv, 0)) } }
        }
        return out
    }
    /// Points that come near each other without being neighbours push apart.
    static func touch(_ x: [SIMD3<Float>], _ f: inout [SIMD3<Float>]) {
        let h: Float = 0.032, m = 64; var head = [Int32](repeating: -1, count: m * m * m), next = [Int32](repeating: -1, count: x.count); func cell(_ v: Float, _ o: Float) -> Int { min(max(Int((v + o) / h), 0), m - 1) }
        for i in stride(from: 0, to: x.count, by: 2) { let p = x[i], k = cell(p.x, 0.4) + m * (cell(p.y, 1) + m * cell(p.z, 0.2)); next[i] = head[k]; head[k] = Int32(i) }
        for i in stride(from: 0, to: x.count, by: 2) { let p = x[i], a = cell(p.x, 0.4), b = cell(p.y, 1), c = cell(p.z, 0.2); for dz in -1...1 { for dy in -1...1 { for dx in -1...1 { let u = a + dx, v = b + dy, w = c + dz; if u < 0 || v < 0 || w < 0 || u >= m || v >= m || w >= m { continue }
            var j = Int(head[u + m * (v + m * w)]); while j >= 0 { if j > i { let di = abs(i % nu - j % nu), dj = abs(i / nu - j / nu); if di > 5 || dj > 4 { let d = p - x[j], r = simd_length(d); if r < h && r > 1e-6 { let q = d / r * ((h - r) * 0.6); f[i] += q; f[j] -= q } } }; j = Int(next[j]) } } } } }
    }

    // 2, 3
    static func veins(_ kind: Int) -> [SIMD2<Float>] {
        var ch = Chance(kind + 7); let W = 256, H = 230, n = W * H, off = [1, W, W + 1, W - 1]; var C = [Float](repeating: 1, count: n * 4), long = C, p = [Float](repeating: 0, count: n), mean = [Float](repeating: 0, count: n * 4)
        for i in 0..<(n * 4) { long[i] = (i % 4 < 2 ? 1 : 1.414) * (0.75 + 0.5 * ch.next()); C[i] = 0.5 + ch.next() }
        func has(_ i: Int, _ k: Int) -> Bool { let x = i % W, y = i / W; switch k { case 0: return x + 1 < W; case 1: return y + 1 < H; case 2: return x + 1 < W && y + 1 < H; default: return x > 0 && y + 1 < H } }
        var feed = Set<Int>(); for q in 0..<5 { feed.insert(Int((Float(q) + 0.25 + 0.5 * ch.next()) / 5 * Float(W - 1))) }; for h in [Float(0.35), 0.72] { feed.insert(Int((h + 0.12 * (ch.next() - 0.5)) * Float(H)) * W); feed.insert(Int((h + 0.12 * (ch.next() - 0.5)) * Float(H)) * W + W - 1) }     // where vessels come up from the foot and out of the posts
        func fixed(_ i: Int) -> Bool { feed.contains(i) }; let isFed = (0..<n).map { feed.contains($0) }
        for it in 0..<140 {
            // demand: everywhere a little, and strongest around a few wandering places
            var b = [Float](repeating: 0, count: n); let spots = (0..<9).map { _ in (ch.next() * Float(W), ch.next().squareRoot() * Float(H)) }; for i in 0..<n where !isFed[i] { let x = Float(i % W), y = Float(i / W); var d: Float = 0.25; for s in spots { let u = x - s.0, v = y - s.1; d += 7 * exp(-(u * u + v * v) / 230) }; b[i] = d }
            var g = [Float](repeating: 0, count: n * 4), diag = [Float](repeating: 1e-6, count: n); for i in 0..<n { for k in 0..<4 where has(i, k) { let v = (C[i * 4 + k] + 1e-4) / long[i * 4 + k]; g[i * 4 + k] = v; diag[i] += v; diag[i + off[k]] += v } }
            func mul(_ v: [Float], _ o: inout [Float]) { for i in 0..<n { o[i] = 1e-6 * v[i] }; for i in 0..<n { for k in 0..<4 { let w = g[i * 4 + k]; if w > 0 { let j = i + off[k], d = (v[i] - v[j]) * w; o[i] += d; o[j] -= d } } }; for i in 0..<n where isFed[i] { o[i] = 0 } }
            var r = [Float](repeating: 0, count: n), Ap = r; for i in 0..<n where isFed[i] { p[i] = 0 }; mul(p, &Ap); for i in 0..<n { r[i] = isFed[i] ? 0 : b[i] - Ap[i] }; var z = r; for i in 0..<n { z[i] = r[i] / diag[i] }; var d = z, rz: Float = 0; for i in 0..<n { rz += r[i] * z[i] }; let first = rz
            for _ in 0..<800 { mul(d, &Ap); var dA: Float = 0; for i in 0..<n { dA += d[i] * Ap[i] }; if !(dA > 0) { break }; let a = rz / dA; for i in 0..<n { p[i] += a * d[i]; r[i] -= a * Ap[i] }; var q: Float = 0; for i in 0..<n { z[i] = r[i] / diag[i]; q += r[i] * z[i] }; if q < first * 1e-7 { break }; let be = q / rz; rz = q; for i in 0..<n { d[i] = z[i] + be * d[i] } }
            let blend: Float = it < 20 ? 0.3 : 0.06; for i in 0..<n { for k in 0..<4 where has(i, k) { let q = (p[i] - p[i + off[k]]) * g[i * 4 + k]; mean[i * 4 + k] += (q * q - mean[i * 4 + k]) * blend; let to = pow(mean[i * 4 + k], 0.66) * 0.012; C[i * 4 + k] += (to - C[i * 4 + k]) * 0.35 } }
        }
        // from the net to a smooth field: how strong the nearest vein is
        var field = [Float](repeating: 0, count: fu * fv), thick = field; let sx = Float(fu - 1) / Float(W - 1), sy = Float(fv - 1) / Float(H - 1); var top: Float = 0; for v in C { top = max(top, v) }; var sorted = C; sorted.sort(); let big = sorted[Int(Float(sorted.count) * 0.995)]
        var jig = [SIMD2<Float>](repeating: .zero, count: n); for i in 0..<n { jig[i] = SIMD2(ch.next() - 0.5, ch.next() - 0.5) * 0.7 }
        func at(_ i: Int) -> SIMD2<Float> { let x = i % W, y = i / W, e: Float = x == 0 || x == W - 1 || y == 0 ? 0 : 1; return SIMD2((Float(x) + jig[i].x * e) * sx, (Float(y) + jig[i].y * e) * sy) }
        for i in 0..<n { for k in 0..<4 where has(i, k) { let s = pow(min(C[i * 4 + k] / big, 1.6), 0.36); if s < 0.10 { continue }; let a = at(i), b = at(i + off[k]), e = b - a, L2 = max(simd_length_squared(e), 1e-6), rad = 1.4 + 6.0 * s, far = 19 * s + 4
            let x0 = max(0, Int(min(a.x, b.x) - far)), x1 = min(fu - 1, Int(max(a.x, b.x) + far)), y0 = max(0, Int(min(a.y, b.y) - far)), y1 = min(fv - 1, Int(max(a.y, b.y) + far)); if x0 > x1 || y0 > y1 { continue }
            for y in y0...y1 { for x in x0...x1 { let q = SIMD2<Float>(Float(x), Float(y)), t = min(max(simd_dot(q - a, e) / L2, 0), 1), dd = simd_length(q - a - e * t); let c = y * fu + x; field[c] = max(field[c], s * (1 - dd / far)); if dd < rad * 2.5 { thick[c] = max(thick[c], s * exp(-dd * dd / (rad * rad))) } } } } }
        // time of death, then the best way to the foot (a flood from the foot, always over the point that dies last)
        var life = [Float](repeating: 0, count: fu * fv); for y in 0..<fv { for x in 0..<fu { let v = Float(y) / Float(fv - 1), u = Float(x) / Float(fu - 1), post = min(u, 1 - u); let f = field[y * fu + x]; var l = 0.62 * min(f * 1.25, 1) + 0.38 * (1 - v); let hold = max(0, 1 - post / 0.05); l = l + (max(l, 0.95 - 0.45 * v) - l) * hold; if hold > 0 { l = l * (1 - hold * hold) + (0.95 - 0.45 * v) * hold * hold }; if y < 8 { l = 1 }; life[y * fu + x] = l } }
        var best = [Float](repeating: -1, count: fu * fv), heap: [(Float, Int32)] = []; func push(_ v: Float, _ i: Int) { heap.append((v, Int32(i))); var c = heap.count - 1; while c > 0 { let q = (c - 1) / 2; if heap[q].0 >= heap[c].0 { break }; heap.swapAt(q, c); c = q } }
        func pop() -> (Float, Int32) { let r = heap[0]; let l = heap.removeLast(); if !heap.isEmpty { heap[0] = l; var c = 0; while true { var m = c; for q in [2 * c + 1, 2 * c + 2] where q < heap.count && heap[q].0 > heap[m].0 { m = q }; if m == c { break }; heap.swapAt(m, c); c = m } }; return r }
        for x in 0..<fu { best[x] = 1; push(1, x) }; while !heap.isEmpty { let (v, i32) = pop(), i = Int(i32); if v < best[i] { continue }; let x = i % fu, y = i / fu; for (a, b) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where a >= 0 && b >= 0 && a < fu && b < fv { let j = b * fu + a, w = min(v, life[j]); if w > best[j] { best[j] = w; push(w, j) } } }
        return (0..<(fu * fv)).map { SIMD2(thick[$0], best[$0]) }
    }
}
