import Foundation
import simd

/// One hollow of the body. It hangs on the wall of its mother and opens to her through a mouth that widens as it ripens.
struct Chamber {
    var ball = SIMD4<Float>()                       // centre, radius
    var axis = SIMD3<Float>(0, 0, 1), side = SIMD3<Float>(1, 0, 0)      // the axis points from the mouth to the growing point; `side` is the zero of azimuth
    var parent: Int32 = -1, depth: Int32 = 0
    var theta: Float = 0, phi: Float = 0           // where it sits on its mother's wall, seen from her growing point
    var size: Float = 0, first: Float = 1          // radius over the mother's radius; `first`: how much larger the first-born buds are
    var mouth: Float = 0, health: Float = 1, burn: Float = 1, fed: Float = 1, clock: Float = 0, birth: Float = 0
    var due: Float = 1, push: Float = 1            // `push`: how much larger the buds of a young chamber are than those of a ripe one, and how much faster its wall flows
    var number: Int32 = 0, buds: Int32 = 0, live = true, fading = false
}

/// The law of growth, the same for every chamber at every size.
/// Wall is made at the growing point and flows from there towards the mouth. A new bud arises on a small ring round the growing point, where the older buds leave most room
/// (Hofmeister's rule, Douady & Couder's experiment). Nothing in it names the golden angle; it is what comes out.
final class Chambers {
    static let golden: Float = 1.6180339887
    var all: [Chamber] = [], old: [Chamber] = [], kids: [[Int32]] = []; private var spare: [Int32] = [], resting: [(Int32, Int)] = []
    var ring: Float = 0.24, near: Float = 0.105, wide: Float = 0.40, flux: Float = 95, end: Float = 1.95, stand: Float = 0.50, lip: Float = 0.62, fill: Float = 1.25, shell: Float = 0.03, young: Float = 13, early: Float = 0.70, calm: Float = 9
    // `young`: for how many births after its own a bud glows
    var finest: Float = 0.10, most = 60000, ticks = 0, base: Float = 0, dice = Dice(5)          // `finest`: how large a chamber must look from the eye to bud; `base`: the generation whose clock runs at one
    var angles: [(Int32, Float)] = [], born = 0, gone = 0, order: [Int32] = [], store: Float = 1e9, spent = 0, wait = 0       // `store`: what the dead gave back, in buds; births spend it
    /// Finds the daughters again after the body has been read from disk.
    func rouse() { old = all; kids = all.map { _ in [] }; spare = []; resting = []; order = []; for k in all.indices { if !all[k].live { spare.append(Int32(k)) } else if all[k].parent >= 0 { kids[Int(all[k].parent)].append(Int32(k)) } }; for k in kids.indices { kids[k].sort { all[Int($0)].number < all[Int($1)].number } } }
    init() { var c = Chamber(); c.ball = SIMD4(0, 0, 0, 1); c.first = 1; all = [c]; kids = [[]]; old = all; order = [0] }

    /// Distance between neighbours at `t` from the growing point, on a wall of radius one.
    @inline(__always) func pitch(_ t: Float) -> Float { near + (wide - near) * simd_smoothstep(ring * 0.6, 1.35, t) }
    /// How fast the wall flows there: just fast enough to make room for `flux` buds in one life.
    @inline(__always) func flow(_ t: Float) -> Float { let a = max(t, ring), v = flux * 0.87 * pitch(a) * pitch(a) / (2 * Float.pi * max(sin(a), 0.2)); return t < ring ? v * t / ring : v }
    static func way(_ c: Chamber, _ t: Float, _ p: Float) -> SIMD3<Float> { let u = simd_cross(c.axis, c.side); return c.axis * cos(t) + (c.side * cos(p) + u * sin(p)) * sin(t) }
    func rate(_ k: Int) -> Float { powf(Chambers.golden, Float(all[k].depth) - base) }

    func step(_ dt: Float, eye: SIMD3<Float>, move: SIMD3<Float> = .zero) {
        ticks += 1; old = all; born = 0; gone = 0; resting.removeAll { if $0.1 + 3 < ticks { spare.append($0.0); return true }; return false }
        // mothers before daughters
        var level: [Int32] = [0]; order = []; while !level.isEmpty { order += level; var next: [Int32] = []; for k in level { next += kids[Int(k)] }; level = next }
        all[0].ball += SIMD4(move, 0); all[0].clock += dt * rate(0); all[0].burn = 1
        for q in order { let k = Int(q); if !all[k].live { continue }; if k > 0 { grow(k, dt) }; if all[k].live { bud(k, dt, eye) } }
    }
    private func grow(_ k: Int, _ dt: Float) {
        var c = all[k]; let m = all[Int(c.parent)]; if !m.live { drop(k); return }
        let h = dt * rate(Int(c.parent)) * min(m.fed, 1.2) * (m.fading ? 0.3 : 1), v = flow(c.theta) * m.push * m.push; c.theta += v * h; c.clock += dt * rate(k)
        let full = 0.5 * fill * pitch(c.theta) * c.first, ripe = simd_smoothstep(end, end + 0.22, c.theta), goal = full * (1 - 0.93 * ripe) * min(0.55 + 0.45 * c.fed, 1.1); c.birth += h * flux
        let s = goal * simd_smoothstep(0, 5, c.birth); c.size += (s - c.size) * min(h * 40, 1); c.fading = ripe > 0.02
        c.health = 1 - 1.15 * simd_smoothstep(0, 0.75, ripe); let x = c.birth / young; c.burn = x * exp(1 - x) * (1 - ripe)          // a bud burns most while it widens fastest, not at the moment it is born
       
        c.axis = Chambers.way(m, c.theta, c.phi); c.side = simd_normalize(simd_cross(simd_cross(c.axis, m.axis), c.axis) + 1e-9)
        let r = m.ball.w * c.size; c.ball = SIMD4(m.ball.xyz + c.axis * (m.ball.w * (1 + shell) + stand * r - shell * m.ball.w * simd_smoothstep(0, 0.12, c.size)), max(r, 1e-7)); c.mouth = r * lip * simd_smoothstep(0.42, 1.0, c.theta) * (1 - simd_smoothstep(0, 0.6, ripe))
        // Where the way is barred by her mother's mother, a daughter stays small: the great hollow is not hers to grow into.
        if m.parent >= 0 { let g = all[Int(m.parent)].ball, room = simd_length(c.ball.xyz - g.xyz) - g.w * (1.03 + shell), free = max(room / max(c.ball.w, 1e-9), 0); if free < 1 { c.ball.w *= max(free, 0.12); c.mouth *= max(free, 0.12); c.health = min(c.health, simd_smoothstep(0, 0.5, free)); c.burn *= free } }
        all[k] = c; if ripe > 0.98 { store += 1; drop(k) }
    }
    private func drop(_ k: Int) { all[k].live = false; all[k].health = 0; gone += 1; resting.append((Int32(k), ticks)); if all[k].parent >= 0 { kids[Int(all[k].parent)].removeAll { $0 == Int32(k) } }; for q in kids[k] { drop(Int(q)) }; kids[k] = [] }
    private func bud(_ k: Int, _ dt: Float, _ eye: SIMD3<Float>) {
        all[k].push = 1 + (early / near - 1) * exp(-Float(all[k].buds) / calm); let c = all[k]; if c.fading || (k > 0 && c.theta < 0.45) || c.ball.w < finest * simd_length(c.ball.xyz - eye) || all.count - spare.count >= most { return }
        all[k].due += dt * rate(k) * flux * min(c.fed, 1.2); if all[k].due < 1 { return }; if store < 1 { wait += 1; return }; all[k].due -= 1; store -= 1; spent += 1
        let d = near * c.push, st = sin(ring), ct = cos(ring), spin = dice.next(); var best = Float.infinity, at: Float = 0
        let mine = kids[k].map { (all[Int($0)].theta, all[Int($0)].phi) }.filter { $0.0 < ring + 4 * d }
        for i in 0..<360 { let p = (Float(i) + spin) / 360 * 2 * Float.pi; var e: Float = 0; for q in mine { let x = ct * cos(q.0) + st * sin(q.0) * cos(p - q.1), l = 2 * (1 - x) / (d * d); e += 1 / (l * l * l + 1e-6); if e > best { break } }; if e < best { best = e; at = p } }
        var b = Chamber(); b.parent = Int32(k); b.depth = c.depth + 1; b.theta = ring; b.phi = at + (dice.next() - 0.5) * 0.02; b.first = min(c.push, 1.7); b.number = c.buds; b.size = 1e-4; b.axis = Chambers.way(c, ring, at); b.side = simd_normalize(simd_cross(simd_cross(b.axis, c.axis), b.axis)); let r = c.ball.w * b.size; b.ball = SIMD4(c.ball.xyz + b.axis * c.ball.w * (1 + shell), r)
        let to: Int; if let s = spare.popLast() { to = Int(s); all[to] = b; if to < old.count { old[to] = b } } else { to = all.count; all.append(b); kids.append([]) }; while old.count < all.count { old.append(b) }
        if let last = kids[k].last, all[Int(last)].number == b.number - 1 { angles.append((c.buds, (at - all[Int(last)].phi) * 180 / Float.pi)) }
        kids[k].append(Int32(to)); all[k].buds += 1; born += 1
    }
}
