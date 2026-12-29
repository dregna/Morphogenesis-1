import Foundation
import simd

/// THE DIVE. The eye rests above a living tip, always at the same distance: organs arise around it, one by one, and are carried outwards by their own growth. One of
/// them, born before our eyes, is followed: the eye goes with it while its walls rise, sinks between them, and comes to rest above its own tip, on a head of the
/// same age, at the same relative distance. So the next leg is the same again, with a life of its own. Only one older generation is kept (the others are far
/// beyond sight); all is measured from the eye, so numbers never run out.
final class Dive {
static var ripe: Float = 3.0, start: Float = -0.75, hold = 0.42, q = 1.5          // age of a head when a leg begins; age of the organ kept to (not yet born); share of the leg in which the eye rests; a daughter's clock runs about q times her mother's
    static let entry = 0.25                                    // share of a leg in which the clock takes over the old pace
    var kin = 1; let body: Body, leg: Double                                // seconds
    struct Station { var key: UInt64, target: Int, end: Float; var haste = 1.0 }
    private(set) var stations: [Station] = []
    init(_ b: Body, first: UInt64, leg: Double) { body = b; self.leg = leg; stations = [station(first)] }
    /// Of the organs of the right age, the one that lies in the direction in which the mother herself lay: so the eye need not turn.
    private func station(_ key: UInt64) -> Station {
        let l = body.law(key); var best = 0, d = Float.infinity; for (i, o) in l.organs.enumerated() where abs(Dive.ripe - o.time - Dive.start) < 0.12 { let a = 1 - cos(o.angle); if a < d { d = a; best = i } }
        var lo = Dive.ripe, hi = Law.life - 0.1; for _ in 0..<40 { let m = (lo + hi) / 2; if let o = body.organ(Body.root(key, time: m), best), o.head.time > Dive.ripe { hi = m } else { lo = m } }; return Station(key: key, target: best, end: hi)
    }
    func at(_ n: Int) -> Station {
        while stations.count <= n { let p = stations.last!; var s = station(Body.child(p.key, p.target)); func next(_ t: Float) -> Float { body.organ(Body.root(p.key, time: t), p.target)!.head.time }; let h: Float = 0.01, rate = Double(next(p.end + h) - next(p.end - h)) / Double(2 * h)
            s.haste = rate * Double(p.end - Dive.ripe) / Dive.q / Double(s.end - Dive.ripe); stations.append(s) }
        return stations[n]
    }
    struct Hold { var aim: D3, out: D3, side: D3, up: D3, size: Double }        // an organ kept to: its place; away from the tip; along the rim; up; its size
    func hold(_ h: Apex, _ i: Int) -> Hold { let b = body.law(h.key).organs[i], r = Double(exp(h.time - b.time)), a = Double(cos(b.angle)), c = Double(sin(b.angle)); return Hold(aim: Body.on(h, F2(Float(r * a), Float(r * c))), out: D3(h.x) * a + D3(h.y) * c, side: D3(h.y) * a - D3(h.x) * c, up: D3(h.z), size: r * 0.14 * h.unit) }       // also of an organ not yet born: the place where it will be

    /// What the oldest generation shown in leg `n` was fed by her own mother, at the moment when that mother was left behind: she starts with this, and the eye slowly gets used to it. (Otherwise the light would jump.)
    private var fed: [Int: Float] = [:]
    private func before(_ n: Int) -> Float { if n <= kin { return 1 }; if let f = fed[n] { return f }; let m = n - kin - 1, r = at(m), goal: Float; var lo: Float = 0, hi: Float = 20; func down(_ t: Float) -> Apex? { var h = Body.root(r.key, time: t); for i in 0..<kin { guard let k = body.organ(h, at(m + i).target) else { return nil }; h = k.head }; return h }
        goal = at(n - 1).end; for _ in 0..<44 { let t = (lo + hi) / 2; if let h = down(t), h.time > goal { hi = t } else { lo = t } }; let f = body.organ(Body.root(r.key, time: hi), r.target)!.head.fed; fed[n] = f; return f }

    /// The body and the eye `seconds` after the beginning. `high`: elevation in degrees, `near`: distance in sizes of the organ, `round`: 180 from the tip outwards, 0 towards it; `rise`: how much steeper on the way down.
    func look(_ seconds: Double, high: Double, near: Double, round: Double, rise: Double) -> (root: Apex, eye: D3, aim: D3, up: D3, side: D3, near: Double, sunk: Double, top: D3) {
        let n = Int(floor(seconds / leg)), s = seconds / leg - Double(n), now = at(n), q = Dive.q
        let entry = s < Dive.entry ? s * pow(1 - s / Dive.entry, 3) : 0, part = (1 - pow(q, -s)) / (1 - 1 / q) + (now.haste - 1) * log(q) / (1 - 1 / q) * entry; let age = Dive.ripe + (now.end - Dive.ripe) * Float(part)
        let up = min(n, kin); func down(_ t: Float) -> (Apex, Apex)? { let r = Body.root(at(n - up).key, time: t); var h = r; for i in 0..<up { guard let k = body.organ(h, at(n - up + i).target) else { return nil }; h = k.head }; return (r, h) }
        var root = Body.root(now.key, time: age), head = root
        if up > 0 { var lo = age - 1, hi = age + 9; for _ in 0..<44 { let t = (lo + hi) / 2; if let d = down(t), d.1.time > age { hi = t } else { lo = t } }; (root, head) = down(hi)!; let k = Double(before(n)), w = Double(grow(0, 0.8, Float(s))); root.fed = Float(k + (1 - k) * w); head = root; for i in 0..<up { head = body.organ(head, at(n - up + i).target)!.head } }
        let next = body.organ(head, now.target), going = hold(head, now.target)
        // `rest`: above the tip of this head; `goal`: above that of the daughter (before she has a head of her own, above the place where she is or will be)
        func rest(_ h: Apex) -> Hold { Hold(aim: Body.tip(h), out: D3(h.x), side: D3(h.y), up: D3(h.z), size: h.unit) }
        let A = rest(head), c = min(1, max(0, (s - Dive.hold) / (1 - Dive.hold))); var B = going; if let k = next?.head, k.time > -1 { let r = rest(k), w = Double(grow(-1, 1.0, k.time)); B = Hold(aim: going.aim + (r.aim - going.aim) * w, out: simd_normalize(going.out + (r.out - going.out) * w), side: r.side, up: simd_normalize(going.up + (r.up - going.up) * w), size: r.size) } else { B.size = head.unit * 0.2 }
        let e = c * c * c * (c * (c * 6 - 15) + 10), k = min(1, c / 0.62), turn = k * k * k * (k * (k * 6 - 15) + 10)
        let d = near * exp(log(A.size) + (log(B.size) - log(A.size)) * e), up2 = simd_normalize(A.up + (B.up - A.up) * e), out = simd_normalize(A.out + (B.out - A.out) * e), side = simd_normalize(simd_cross(up2, out)), t = (high + rise * pow(sin(.pi * min(1, e)), 2)) * .pi / 180, r = round * .pi / 180
        let aim = A.aim + (B.aim - A.aim) * turn, flat = simd_normalize(out * cos(r) + side * sin(r)), dir = simd_normalize(flat * cos(t) + up2 * sin(t)), top = simd_normalize(up2 * cos(t) - flat * sin(t))        // `top`: up in the picture; it follows the eye's own arc, so it does not turn over when the eye looks straight down
        return (root, aim + dir * d, aim, up2, side, d, e, top)
    }
}
