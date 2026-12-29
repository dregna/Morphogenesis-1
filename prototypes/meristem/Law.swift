import Foundation
import simd
typealias F2 = SIMD2<Float>; typealias F3 = SIMD3<Float>; typealias F4 = SIMD4<Float>
@inline(__always) func grow(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
@inline(__always) func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

/// THE LAW. A growing tip with a rim of radius 1, from which the skin flows outwards: r = exp(age). Time is counted in e-folds of growth.
/// Every organ already there inhibits new ones around it (falling with the square of distance), and the mother's own tip does too.
/// Each new organ arises on the rim where the sum of that inhibition is least (Hofmeister; Douady & Couder 1992). While the tip matures, organs follow
/// each other faster (from 0.45 to 0.012 e-folds). No angle is given anywhere; the golden angle comes out (see `main.swift measure`).
struct Born { var time: Float, angle: Float, room: Float }          // room: radius of the patch of rim an organ has to itself = sqrt(2 * interval)

final class Law {
    static let slow: Float = 0.45, fast: Float = 0.012, ripen: Float = 0.87, life: Float = 7.2, silent = 21
    let organs: [Born]; private(set) lazy var sap = Sap(organs)
    init(seed: UInt64) {
        var s = seed | 1; func chance() -> Float { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Float(s >> 40) / Float(1 << 24) - 0.5 }; for _ in 0..<4 { _ = chance() }
        let n = 180, step = 2 * Float.pi / Float(n); let co = (0..<n).map { cos(Float($0) * step) }, si = (0..<n).map { sin(Float($0) * step) }; var all: [Born] = []; all.reserveCapacity(700)
        var t: Float = 0, wait = Law.slow; var x = [Float](repeating: 0, count: 100), y = x, end = Float.infinity
        while t < end {
            var m = 0; for b in all.suffix(98) { let r = exp(t - b.time); x[m] = r * cos(b.angle); y[m] = r * sin(b.angle); m += 1 }
            let r = exp(t + Law.slow); x[m] = -r; y[m] = 0; m += 1                   // the mother's tip, older than all
            func sum(_ px: Float, _ py: Float) -> Float { var v: Float = 0; for i in 0..<m { let a = px - x[i], b = py - y[i]; v += 1 / (a * a + b * b + 1e-6) }; return v }
            var best = 0, low = Float.infinity; for i in 0..<n { let v = sum(co[i], si[i]); if v < low { low = v; best = i } }
            var a = Float(best) - 1, b = Float(best) + 1; for _ in 0..<14 { let c = a + (b - a) * 0.382, d = a + (b - a) * 0.618; if sum(cos(c * step), sin(c * step)) < sum(cos(d * step), sin(d * step)) { b = d } else { a = c } }
            all.append(Born(time: t, angle: (a + b) / 2 * step + chance() * (all.isEmpty ? 0.5 : 0.015), room: (2 * wait).squareRoot()))       // the smallest chance decides left or right, as in plants
            t += wait; wait = Law.fast + (wait - Law.fast) * Law.ripen; if all.count == Law.silent + 1 { end = all.last!.time + Law.life }
        }
        // The first marks set the pattern but are never raised (they stay below the crest, on the flank): the crown begins with number `silent`.
        let zero = all[Law.silent].time; organs = all.dropFirst(Law.silent).map { Born(time: $0.time - zero, angle: $0.angle, room: $0.room) }
    }
    /// Angles from each organ to the next, folded to 0...180 degrees.
    var turns: [Float] { zip(organs, organs.dropFirst()).map { a, b in var d = ((b.angle - a.angle) * 180 / .pi).truncatingRemainder(dividingBy: 360); if d < 0 { d += 360 }; return d > 180 ? 360 - d : d } }
}

struct Cell { var organ: Int; var points: [F2]; var who: [Int] }          // `who[i]`: whose edge runs from point i to i+1 (-1 the bare tip, -2 the crest)
/// Divides a head among its organs and its bare tip: each point of the skin belongs to the organ whose claim is strongest there (a power diagram). Young claims start from nothing.
func partition(_ organs: [Born], time: Float, reach: Float, only: Int? = nil) -> [Cell] {
    var site: [F2] = [], claim: [Float] = [], n = 0
    while n < organs.count, organs[n].time < time { let b = organs[n], x = time - b.time, r = exp(x), w = b.room * r, g = grow(0, 0.30, x); site.append(F2(cos(b.angle), sin(b.angle)) * r); claim.append(w * w * g - 0.30 * (1 - g)); n += 1 }
    let tip: Float = 0.62, sides = 128; var cells: [Cell] = []; cells.reserveCapacity(n + 1); var P: [F2] = [], W: [Int] = [], P2: [F2] = [], W2: [Int] = []
    for i in -1..<n where only == nil || only == i {
        let c = i < 0 ? F2.zero : site[i], w = i < 0 ? tip : claim[i], big = reach * 2; P = [F2(-big, -big), F2(big, -big), F2(big, big), F2(-big, big)]; W = [-2, -2, -2, -2]
        func cut(_ m: F2, _ k: Float, _ who: Int) {            // keep dot(m, p) <= k
            var any = false; for p in P where simd_dot(m, p) > k { any = true; break }; if !any { return }
            P2.removeAll(keepingCapacity: true); W2.removeAll(keepingCapacity: true); let count = P.count
            for j in 0..<count { let p = P[j], q = P[(j + 1) % count], dp = simd_dot(m, p) - k, dq = simd_dot(m, q) - k
                if dp <= 0 { P2.append(p); W2.append(W[j]); if dq > 0 { P2.append(p + (q - p) * (dp / (dp - dq))); W2.append(who) } } else if dq <= 0 { P2.append(p + (q - p) * (dp / (dp - dq))); W2.append(W[j]) } }
            swap(&P, &P2); swap(&W, &W2)
        }
        for j in -1..<n where j != i { let o = j < 0 ? F2.zero : site[j], v = j < 0 ? tip : claim[j]; cut(2 * (o - c), simd_length_squared(o) - v - simd_length_squared(c) + w, j); if P.isEmpty { break } }
        if P.isEmpty { continue }
        let far = P.map { simd_length($0) }.max()!; if far > reach { for k in 0..<sides { let t = 2 * Float.pi * (Float(k) + 0.5) / Float(sides); cut(F2(cos(t), sin(t)), reach * cos(.pi / Float(sides)), -2); if P.isEmpty { break } } }
        if P.count < 3 { continue }; cells.append(Cell(organ: i, points: P, who: W))
    }
    return cells
}

/// THE SAP. The walls between the organs are also the vessels of the body: a net whose knots are the posts, where three organs meet. Sap goes from post to post
/// towards the younger; the organs along the way take it up. Of what an organ takes, a part builds its walls (first those that lack most), the rest it burns, and
/// that is its light. What is left at the end of the way feeds the tip. When a wall dies, all it was built of goes back into the net at its two posts, and becomes
/// walls again further in. A vessel that carries much grows wider and so draws more: arteries. The mother gives sap at the margin, most to a young head.
/// Nothing is lost or added: fed = burnt + standing in walls + on the way (`check`). A wall stands only as high as what it was built of allows (`stand`).
/// Everything is measured in e-folds. `again` = false throws away what the dead give back: the switch that shows what it is good for.
struct Sap {
    static let dt: Float = 0.01, every = 2, flow: Float = 45, half: Float = 0.6, feed: Float = 0.66, build: Float = 0.85; nonisolated(unsafe) static var again = true          // step; kept every so many steps; posts passed per e-fold; half saturation of burning; what each post on the margin gets from the mother in one e-fold; share of what is taken up that becomes walls
    /// A wall gives up its substance when it falls together (see `wall` in Skin.metal): that is sudden, so the sap goes in pulses.
    /// When a wall that stands at age `a` has died, 0...1. `luck` -0.5...0.5.
    static func dead(_ a: Float, _ luck: Float) -> Float { min(max((a - 2.45 - 1.0 * luck) / 0.95, 0), 1) }
    static func wish(_ x: Float) -> Float { 0.28 + 0.72 * exp(-x * x / 1.1) }              // how much an organ of age x would burn: the young most
    /// What a wall of age `a` would like to be built of; and how high it stands for its age, given what it got.
    static func plan(_ a: Float) -> Float { 0.012 + 0.58 * (1 - exp(-0.36 * pow(max(a, 0), 1.35))) }
    static func stand(_ made: Float, _ a: Float) -> Float { let x = made / plan(a), y = x * x; return 0.10 + 1.40 * y / (y + 0.32) }
    static func nurse(_ t: Float) -> Float { 1 + 0.8 * exp(-t * t / 6) }
    struct Three: Hashable { var a: Int16, b: Int16, c: Int16; init(_ i: Int, _ j: Int, _ k: Int) { let s = [i, j, k].sorted(); a = Int16(s[0]); b = Int16(s[1]); c = Int16(s[2]) } }
    struct Two: Hashable { var a: Int16, b: Int16; init(_ i: Int, _ j: Int) { a = Int16(min(i, j)); b = Int16(max(i, j)) } }
    var knot: [Three: Int] = [:], wall: [Two: Int] = [:], luck: [Float] = []
    var count = 0; private(set) var post: [Float] = [], stream: [Float] = [], burn: [Float] = [], eaten: [Float] = [], tip: [Float] = [], tall: [Float] = []; var posts = 0, walls = 0, cells = 0, check = (fed: 0.0, burnt: 0.0, again: 0.0, thrown: 0.0, standing: 0.0, way: 0.0), wallAge: [Float] = [], around: [[Int]] = []
    static func chance(_ a: Int, _ b: Int) -> Float { var h = UInt32(truncatingIfNeeded: a &* 73856093 ^ b &* 19349663) | 1; h ^= h << 13; h ^= h >> 17; h ^= h << 5; h = h &* 2654435761; h ^= h >> 15; return Float(h & 0xFFFFFF) / Float(0x1000000) - 0.5 }
    /// Dying is catching: neighbours go at about the same time, in patches. A smooth chance over the skin (direction, and time of birth of that skin).
    static func patch(_ d: F2, _ t: Float) -> Float { var s: Float = 0; for (i, k) in [(1.0, 2.3), (2.0, 1.6), (3.0, 2.9), (2.0, 4.3)].enumerated() { let a = atan2(d.y, d.x) * Float(k.0) + Float(i) * 1.9, b = t * Float(k.1) * 1.3 + Float(i * i) * 0.7; s += sin(a + b) * (i % 2 == 0 ? 0.20 : 0.16) + sin(a - b * 1.3) * 0.08 }; return s }
    init(_ o: [Born]) {
        // the net: once organs have settled it only grows and never changes
        let end = Law.life - 0.4, n = o.count, big = partition(o, time: Law.life, reach: exp(Law.life) * 1.06); var at: [F2] = [], born: [Float] = [], ends: [(Int, Int)] = [], wborn: [Float] = [], pair: [(Int, Int)] = [], three: [(Int, Int, Int)] = []
        for c in big where c.organ >= 0 { let m = c.points.count; for j in 0..<m { let p = c.who[(j + m - 1) % m], q = c.who[j]; if p < 0 || q < 0 || p == q { continue }; let k = Three(c.organ, p, q); if knot[k] == nil { knot[k] = at.count; at.append(c.points[j]); born.append(o[Int(k.c)].time); three.append((Int(k.a), Int(k.b), Int(k.c))) } } }
        for c in big where c.organ >= 0 { let m = c.points.count; for j in 0..<m { let q = c.who[j]; if q <= c.organ { continue }; let p = c.who[(j + m - 1) % m], r = c.who[(j + 1) % m]; if p < 0 || r < 0 { continue }; guard let a = knot[Three(c.organ, q, p)], let b = knot[Three(c.organ, q, r)] else { continue }; let k = Two(c.organ, q); if wall[k] == nil { wall[k] = ends.count; ends.append((a, b)); wborn.append(max(born[a], born[b])); pair.append((c.organ, q)); let mid = (c.points[j] + c.points[(j + 1) % m]) / 2, r2 = simd_length(mid), sway = Sap.patch(mid / r2, Law.life - log(r2)); luck.append(max(-0.5, min(0.5, 0.75 * sway + 0.3 * Sap.chance(c.organ, q)))) } } }
        posts = at.count; walls = ends.count; cells = n; let age = at.map { log(simd_length($0)) - Law.life }          // plus time: how old the skin is there
        var link = [[(w: Int, to: Int)]](repeating: [], count: posts); for (w, e) in ends.enumerated() { let (a, b) = e; if simd_length(at[a]) > simd_length(at[b]) { link[a].append((w, b)) } else { link[b].append((w, a)) } }
        var round = [[Int]](repeating: [], count: n), mine = round; for (w, p) in pair.enumerated() { mine[p.0].append(w); mine[p.1].append(w) }; for (k, t) in three.enumerated() { round[t.0].append(k); round[t.1].append(k); round[t.2].append(k) }
        var q = [Float](repeating: 0, count: posts), wide = [Float](repeating: 0.3, count: walls), run = [Float](repeating: 0, count: walls), gone = run, made = run, ate = [Float](repeating: 0, count: n), rate = ate, tipHas: Float = 0, tipRate: Float = 0; for w in 0..<walls { wide[w] = 0.3 + 0.15 * luck[w] }
        let steps = Int(end / Sap.dt); count = steps / Sap.every + 1; post.reserveCapacity(count * posts); let outer = (0..<posts).filter { p in o[three[p].0].time < 0.9 }
        for s in 0...steps { let t = Float(s) * Sap.dt
            func old(_ w: Int) -> Float { age[ends[w].0] / 2 + age[ends[w].1] / 2 + t }
            if s % Sap.every == 0 && post.count < count * posts { post += q; stream += run; burn += rate; eaten += ate; tip.append(tipRate); for w in 0..<walls { tall.append(wborn[w] < t ? Sap.stand(made[w] / max(1 - gone[w], 0.02), old(w)) : 0.5) } }
            for w in 0..<walls where wborn[w] < t { let d = grow(0.50, 0.92, Sap.dead(old(w), luck[w])); if d > gone[w] { let m = made[w] * min((d - gone[w]) / max(1 - gone[w], 1e-6), 1); gone[w] = d; made[w] -= m; if Sap.again { q[ends[w].0] += m / 2; q[ends[w].1] += m / 2; check.again += Double(m) } else { check.thrown += Double(m) } } }
            for p in outer where born[p] < t { let m = Sap.feed * Sap.nurse(t) * Sap.dt; q[p] += m; check.fed += Double(m) }
            for i in 0..<n where o[i].time < t { var got: Float = 0; let want = Sap.wish(t - o[i].time) * 2.2; for p in round[i] where born[p] < t { let b = min(want * q[p] / (q[p] + Sap.half) * Sap.dt, q[p]); q[p] -= b; got += b }; ate[i] += got; rate[i] = got / Sap.dt
                var lack: Float = 0; for w in mine[i] where wborn[w] < t && gone[w] == 0 { lack += max(Sap.plan(old(w) + 0.25) - made[w], 0) }; let give = min(got * Sap.build, lack); if give > 0 { for w in mine[i] where wborn[w] < t && gone[w] == 0 { made[w] += give * max(Sap.plan(old(w) + 0.25) - made[w], 0) / lack } }; check.burnt += Double(got - give) }
            // from post to post; from the old to the young, so that what moves in one step moves one post
            let before = q; for p in 0..<posts where born[p] < t && before[p] > 0 { let out = before[p] * min(Sap.flow * Sap.dt, 0.6); var sum: Float = 0; for l in link[p] where born[l.to] < t { sum += wide[l.w] * wide[l.w] }; if sum > 0 { for l in link[p] where born[l.to] < t { let f = out * wide[l.w] * wide[l.w] / sum; q[l.to] += f; run[l.w] += (f / Sap.dt - run[l.w]) * 0.25 }; q[p] -= out } else { tipHas += out; q[p] -= out } }
            for w in 0..<walls where wborn[w] < t { wide[w] += (pow(run[w] + 0.02, 0.45) * 0.4 - wide[w]) * Sap.dt * 4 }
            let b = tipHas * min(12 * Sap.dt, 1); tipHas -= b; tipRate += (b / Sap.dt - tipRate) * 0.2; check.burnt += Double(b)
        }
        check.standing = made.reduce(0) { $0 + Double($1) }; check.way = q.reduce(0) { $0 + Double($1) } + Double(tipHas); around = mine; wallAge = ends.map { age[$0.0] / 2 + age[$0.1] / 2 }
    }
    /// Age of the skin on which a wall stands, at time 0.
    func age(ofWall w: Int) -> Float { wallAge[w] }
    /// Value of `list` (one row of `width` per kept step) at time `t`.
    func at(_ list: [Float], _ width: Int, _ i: Int, _ t: Float) -> Float { let x = min(max(t / (Sap.dt * Float(Sap.every)), 0), Float(count - 1) - 0.001), k = Int(x), f = x - Float(k); return list[k * width + i] * (1 - f) + list[(k + 1) * width + i] * f }
}
