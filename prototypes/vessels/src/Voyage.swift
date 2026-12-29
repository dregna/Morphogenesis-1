import simd
import Foundation

/// The way of the eye. It is always inside one chamber of the body. First it rests at `seat` and watches; then it picks a daughter of the chamber, and goes in through her mouth. There is no last chamber.
/// The body lives on while the eye moves, so the way is found anew in every tick. The eye itself stays at the origin; what is returned is how far the body has to shift.
struct Voyage {
    var room = 0, next = -1, pace: Float, going = SIMD3<Float>.zero, with = SIMD3<Float>.zero, look: SIMD3<Float>, up = SIMD3<Float>(0, 1, 0), turning = SIMD3<Float>.zero, scale: Float = 1
    var seat = SIMD3<Float>(0, 0, 0), gaze = SIMD3<Float>(0, 0, 1), free: Float = 1, drift: Float = 0       // `seat`, `gaze`: in the frame of the first chamber (side, across, axis), her radius is one; `free`: 0 at rest, 1 on the way
    init(_ c: Chambers, pace: Float) { self.pace = pace; look = simd_normalize(c.all[0].ball.xyz + c.all[0].axis * c.all[0].ball.w) }
    private func local(_ a: Chamber, _ p: SIMD3<Float>) -> SIMD3<Float> { a.ball.xyz + (a.side * p.x + simd_cross(a.axis, a.side) * p.y + a.axis * p.z) * a.ball.w }
    /// Sits down at once.
    mutating func sit(_ c: Chambers) -> SIMD3<Float> { let a = c.all[0], s = local(a, seat); look = simd_normalize(local(a, gaze) - s); up = simd_normalize(simd_cross(simd_cross(look, up), look)); return -s }
    /// The daughter that will be widest open, and least out of the way, when the eye gets there.
    static func choose(_ c: Chambers, _ k: Int, _ look: SIMD3<Float>, ripe: Float) -> Int { var best = -1, least = Float.infinity; for q in c.kids[k] { let d = c.all[Int(q)]; if d.theta < 0.55 || d.theta > 1.25 { continue }; let away = 1 - simd_dot(simd_normalize(d.ball.xyz), look), e = abs(d.theta - ripe) * 2 + away * 1.0 + 6 / Float(4 + c.kids[Int(q)].count) - d.size * 1.5; if e < least { least = e; best = Int(q) } }; return best }
    mutating func step(_ c: Chambers, ripe: Float, beats: Float) -> SIMD3<Float> {
        let A = c.all[room], size = A.ball.w * 0.3; func own(_ k: Int) -> SIMD3<Float> { k == 0 || k >= c.old.count || !c.old[k].live ? .zero : (c.all[k].ball.xyz - c.old[k].ball.xyz) * beats + going + with }        // how the chamber itself moves in one picture: the eye goes along
        var want = local(A, seat + SIMD3(drift, 0, drift * 0.5)) * 0.022, sight = simd_normalize(local(A, gaze)), far = size, along = own(room); if simd_length(want) > 3 * pace * size { want *= 3 * pace * size / simd_length(want) }; scale = 2 * size
        if free > 0 {
            if next < 0 || !c.all[next].live { next = Voyage.choose(c, room, look, ripe: ripe) }
            if next >= 0 { let B = c.all[next], r = B.ball.w, p = -(B.ball.xyz - B.axis * r * 0.85), a = simd_dot(p, B.axis), side = p - B.axis * a, off = simd_length(side) / (0.5 * r); far = simd_length(p)        // through the middle of the mouth: first onto her axis, then along it
                let go = B.axis * (max(-a, 0) + 1.1 * r) * pace / (1 + off * off) - side * 0.035, near = 1 - simd_smoothstep(1.0 * r, 5 * r, far); want = simd_mix(want, go, SIMD3(repeating: free)); along = simd_mix(along, own(next), SIMD3(repeating: near * free))
                let into = simd_normalize(local(B, gaze)), to = simd_normalize(B.ball.xyz + B.axis * r * 0.8), turn = 1 - simd_smoothstep(0.2 * r, 1.8 * r, far); sight = simd_normalize(simd_mix(sight, simd_normalize(simd_mix(to, into, SIMD3(repeating: turn))), SIMD3(repeating: free))); scale = far + r
                if simd_length(B.ball.xyz) < 0.75 * r { room = next; next = Voyage.choose(c, room, look, ripe: ripe) } }
        }
        going += (want - going) * 0.08; with += (along - with) * 0.35
        // the gaze turns like a heavy thing: it is drawn, and it is held back
        let pull = sight - look * simd_dot(sight, look); turning = (turning + pull * 0.0034) * 0.90; look = simd_normalize(look + turning); up = simd_normalize(up - look * simd_dot(up, look))
        return -(going + with)
    }
}
