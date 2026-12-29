import Foundation
import simd
import Metal
import ImageIO

/// The film, picture by picture. Every picture is one tick of the body's life, and is written to disk at once; every `keep` pictures the whole living body is kept too, so whatever stops the program, no more than those few are lost and done again.
struct Diary { var frame = 0, room = 0, next = -1, going = SIMD3<Float>.zero, with = SIMD3<Float>.zero, look = SIMD3<Float>.zero, up = SIMD3<Float>.zero, turning = SIMD3<Float>.zero, scale: Float = 1, ev: Float = 0, around = SIMD3<Float>.zero, made = 0, dead = 0, came = -1 }

func makeFilm() throws {
    let W = Int(value("w", 1920)), H = Int(value("h", 1080)), l = try Light(width: W, height: H), g = try GPU(l.device), flesh = Flesh(g), b = newBody(g), c = b.chambers, dir = file("dir", "frames"), jpg = value("jpg", 0) > 0
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let frames = Int(value("frames", 960)), every = max(Int(value("every", 1)), 1), from = Int(value("first", 0)), step = value("step", 0.0022), far = value("far", 3.2), dt = value("dt", 1 / 1100), spp = Int(value("spp", 48)), keep = Int(value("keep", 40)), hold = value("hold", 420), slow = value("slow", 0.0004), pace = value("pace", 0.0095), bright = value("bright", 1.2), lit = value("around", 0.8)
    // go on where the last run stopped
    var d = Diary(); func mark(_ k: Int) -> String { "\(dir)/keep-\(k)" }; func read(_ k: Int) -> Diary? { guard let x = try? Data(contentsOf: URL(fileURLWithPath: mark(k) + ".diary")), x.count == MemoryLayout<Diary>.size else { return nil }; return x.withUnsafeBytes { $0.loadUnaligned(as: Diary.self) } }
    let kept = (0...1).compactMap { k in read(k).map { (k, $0) } }.max { $0.1.frame < $1.1.frame }; var turn = 0, again = false; if let kept { d = kept.1; b.wake(mark(kept.0) + ".bin"); turn = 1 - kept.0; again = true; print("goes on after picture", d.frame - 1) } else { b.wake(file("state", "body.bin")) }
    shape(b); dress(l, flesh); b.turns = Int(value("turns", 48)); l.scene.focal = value("focal", 1.3); l.scene.lens = 0; let clear: Light.Remember? = value("clear", 1) > 0 ? Light.Remember(l) : nil; clear?.most = value("most", 8); clear?.rounds = Int(value("soft", 4)); clear?.light = value("soften", 1.6)
    var way = Voyage(c, pace: slow); way.seat = point("seat", SIMD3(0, 0, -0.55)); way.gaze = point("gaze", SIMD3(0, 0, 0.95)); let beats = Int(value("beats", 3)), tempo = value("tempo", 70); b.life.tempo = 1 / tempo / Float(max(beats, 1)); b.world.beats = Float(beats)
    if again { way.room = d.room; way.next = d.next; way.going = d.going; way.with = d.with; way.look = d.look; way.up = d.up; way.turning = d.turning; way.scale = d.scale } else { d.ev = value("ev", 0.18)
        let pre = Int(value("pre", 60)); for k in 0..<pre { let to = way.sit(c); b.tick(dt / Float(beats), move: to * min(1, 0.08 + Float(k) / Float(pre)), look: way.look) }; _ = way.sit(c); if word("sat", "") != "" { b.keep(file("sat", "")) } }
    var said = Date(), red = 0.0
    for i in d.frame..<frames {
        if i % 3 == 0 { Quiet.look() }; let go = simd_smoothstep(hold, hold + value("ease", 120), Float(i)); way.pace = slow * pow(pace / slow, go); way.free = d.came < 0 ? go : 0; way.drift = value("drift", 0.00006) * Float(i)
        for _ in 0..<beats { b.tick(dt / Float(beats), move: -(way.going + way.with) / Float(beats), look: way.look); d.dead += c.gone; d.made += c.born }; let was = way.room; _ = way.step(c, ripe: value("ripe", 0.85), beats: Float(beats)); if way.room != was { if d.came < 0 { d.came = i }; print("picture", i, "enters", way.room, "generation", c.all[way.room].depth) }
        c.base += (Float(c.all[way.room].depth) - c.base) * 0.012
        if i >= from && i % every == 0 {
            l.scene.eye = .zero; l.scene.ahead = SIMD4(way.look, 0); l.scene.up = SIMD4(way.up, 0); l.scene.right = SIMD4(simd_cross(way.look, way.up), 0); l.scene.focus = way.scale
            let near = exp((log(value("near", 0.05) * way.scale) / step).rounded() * step); var q = grid(l, step: step, near: near, far: min(far, way.scale * 60), wide: 1.12); q.eps = 1; b.world.grain = step * value("fine", 1.6); b.vesselField(q, far: far); let m = flesh.skin(q, b.form); b.shown(); if l.has { l.add(m, as: 0) } else { l.add(m) }; l.place([.init(mesh: 0)])
            probe(l, b, m); do { let q = m.flesh.at(SIMD4<Float>.self); var a = 0.0, n = 0.0; for k in stride(from: 0, to: m.places, by: 97) { a += Double(q[k].y); n += 1 }; red = a / n; if value("tell", 0) > 0 { let p = m.place.at(MTLPackedFloat3.self); var t = 0.0, k = 0.0; for i in stride(from: 0, to: m.places, by: 97) where p[i].x * p[i].x + p[i].y * p[i].y + p[i].z * p[i].z < 0.5 { t += Double(q[i].w); k += 1 }; do { let P = b.place.at(SIMD4<Float>.self), R = b.rho.at(Float.self), Z = b.state.at(SIMD4<Float>.self), F = b.facing.at(SIMD4<Float>.self), M = b.mark.at(UInt32.self), Q = b.q.at(Float.self); var n = 0.0, w = 0.0, x = 0.0, f = 0.0, sp = 0.0, off = 0.0, th = 0.0; for i in 0..<b.count where P[i].w > 0 && simd_length(P[i].xyz) < 0.6 { n += 1; var m: Float = 0; for k in 0..<8 { m = max(m, R[i * 8 + k]) }; w += Double(m / P[i].w); x += Double(Z[i].x); f += Double(F[i].w); sp += Double(P[i].w); if M[i] != UInt32(b.body) { off += 1 }; if m > 0.5 * P[i].w { th += 1 } }; print(i, "NODES", Int(n), "w", w / n, "health", x / n, "f", f / n, "space", sp / n, "off", off, "thick", th); _ = Q }
            print(i, "free path near", t / max(k, 1), "root ball", b.room.at(Room.self)[0].ball.w.bitPattern, b.room.at(Room.self)[0].ball.w, "beat", b.life.time) } }; if value("tell", 0) > 0 { print(i, "pale", red, "segments", b.segments, b.entries, "smin", b.world.smin, b.world.smax, b.world.lmin, b.world.lmax) }; let first = d.around == .zero || every > 1; if first { for _ in 0..<2 { l.scene.skyLow = SIMD4(d.around * lit, 0); l.scene.skyHigh = l.scene.skyLow; l.render(samples: 2, seed: 9999); d.around = l.mean() }; clear?.fresh = true }
            l.scene.skyLow = SIMD4(d.around * lit, 0); l.scene.skyHigh = l.scene.skyLow            // what lies outside the picture is not drawn; it is taken to be as bright as what lies inside, on the mean
            if first { d.ev = bright * 0.1 / max(l.brightness(), 1e-5) }; l.print.exposure = d.ev; l.render(samples: again || first ? spp * (every > 1 ? 1 : 3) : spp, calm: 0, seed: i, clear: clear); again = false
            let now = l.brightness(); d.around += (l.mean() - d.around) * 0.2; d.ev *= pow(min(max(bright * 0.1 / max(now * d.ev, 1e-6), 0.5), 2), 0.03); l.save(String(format: "%@/%05d.%@", dir, i, jpg ? "jpg" : "png"))
            if i % 20 == 0 || every > 1 || value("tell", 0) > 0 { print(i, "room", way.room, "next", way.next, "ev", d.ev, "light", now, "nodes", b.alive, "chambers", c.order.count, "born", d.made, "gone", d.dead, "corners", m.places, "s", Date().timeIntervalSince(said), "pale", red, "quiet", Quiet.on, "gpu", Quiet.worked, "rest", Quiet.rested, "longest", Quiet.longest, "render", l.seconds, flesh.ms.mapValues { $0.rounded() }, b.ms.mapValues { $0.rounded() }); said = Date(); Quiet.worked = 0; Quiet.rested = 0; Quiet.longest = 0 }
        }
        if keep > 0 && i % keep == keep - 1 { d.frame = i + 1; d.room = way.room; d.next = way.next; d.going = way.going; d.with = way.with; d.look = way.look; d.up = way.up; d.turning = way.turning; d.scale = way.scale; try? FileManager.default.removeItem(atPath: mark(turn) + ".diary"); b.keep(mark(turn) + ".bin"); try withUnsafeBytes(of: d) { try Data($0).write(to: URL(fileURLWithPath: mark(turn) + ".diary")) }; turn = 1 - turn }
    }
    if value("end", 0) > 0 { b.keep(file("last", "end.bin")) }
}
/// Pictures to film.
func bind() throws {
    let dir = file("dir", "frames"), out = word("out", "") , a = Int(value("first", 0)), n = Int(value("frames", 960)); var film: Light.Film?
    for i in a..<n { let p = String(format: "%@/%05d.png", dir, i); guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil), let x = CGImageSourceCreateImageAtIndex(s, 0, nil) else { print("no picture", p); break }; if film == nil { film = try Light.Film(out, width: x.width, height: x.height, megabits: Double(value("mbit", 16))) }; autoreleasepool { film!.add(x) } }
    film?.end(); print("pictures", film?.frames ?? 0)
}
/// Lives on without pictures, and looks for sudden changes of the net from one tick to the next.
func watch() throws {
    let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g), c = b.chambers; b.wake(file("state", "body.bin")); shape(b); b.world.grain = 0.006; b.turns = Int(value("turns", 48)); var way = Voyage(c, pace: 0.001); way.seat = point("seat", SIMD3(0.5, 0.2, 0.2)); way.gaze = point("gaze", SIMD3(0, 0, 0.95)); let n = Int(value("ticks", 200)), dt = value("dt", 1 / 1100) / 3
    for k in 0..<n { let to = way.sit(c); b.tick(dt, move: to * min(1, 0.08 + Float(k) / 60), look: way.look); let P = b.place.at(SIMD4<Float>.self), R = b.rho.at(Float.self), L = b.link.at(UInt32.self), Z = b.state.at(SIMD4<Float>.self), F = b.facing.at(SIMD4<Float>.self); var fat = 0, all = 0, sum = 0.0, light = 0.0, m = 0.0, old = 0
        for i in 0..<b.count where P[i].w > 0 { m += 1; light += Double(Z[i].y); if Z[i].z > 0.1 { old += 1 }; for q in i * 8..<i * 8 + 8 where L[q] != UInt32.max { all += 1; sum += Double(R[q] / P[i].w); if R[q] > 0.6 * P[i].w && R[q] > 0.02 * F[i].w { fat += 1 } } }
        if k % 10 == 0 || Double(fat) > 0.002 * Double(all) { print(k, "nodes", Int(m), "links", all, "fat", fat, "mean width", sum / Double(all), "light", light / m, "balance", b.balance(), "unfed", b.orphans, "net", b.netParts, "born", b.born, "died", b.died) } }
}
/// The angle from each new chamber to the next, on one mother, from her first bud on. Chambers only, no vessels: runs on the processor alone. Nothing in the law names the golden angle.
func angles() {
    func one(_ change: (Chambers) -> Void, seed: Int, _ say: Bool) -> (Float, Float, Float, Float) {
        let c = Chambers(); c.finest = 0.5; c.dice = Dice(seed); change(c); c.all[0].ball = SIMD4(0, 0, 0, 1); var phi: [Float] = [], was = 0, lap = 0; while phi.count < 400 && lap < 60000 { lap += 1; c.step(1 / 2000, eye: .zero); if Int(c.all[0].buds) > was { was = Int(c.all[0].buds); phi.append(c.all[Int(c.kids[0].last!)].phi) } }
        var d: [Float] = []; for i in 1..<phi.count { var a = (phi[i] - phi[i - 1]) * 180 / Float.pi; a -= 360 * floor(a / 360); d.append(a) }; let hand: Float = d.suffix(200).reduce(0, +) / 200 > 180 ? -1 : 1; d = d.map { hand < 0 ? 360 - $0 : $0 }; let late = d.suffix(300), mean = late.reduce(0, +) / Float(late.count), dev = (late.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(late.count)).squareRoot(); if say { print("first 24 angles", d.prefix(24).map { ($0 * 10).rounded() / 10 }) }; let close = Float(late.filter { abs($0 - 137.508) < 4 }.count) / Float(late.count), swaps = Float(late.filter { a in (2...5).contains { k in var g = (137.508 * Float(k)).truncatingRemainder(dividingBy: 360); if k < 0 { g += 360 }; return min(abs(a - g), abs(360 - a - g)) < 4 } || abs(360 - a - 137.508) < 4 }.count) / Float(late.count); print("   middle", late.sorted()[late.count / 2], "within 4 degrees of the golden angle", close, "a multiple of it (two births changed places)", swaps); return (mean, dev, hand, close)
    }
    for s in [5, 11, 23, 47, 95, 7, 13, 101] { let r = one({ _ in }, seed: s, s == 5); print("dice", s, "mean angle of births 100-400:", r.0, "+-", r.1, "turning", r.2 > 0 ? "left" : "right", "golden angle 137.508") }
    for n in [0.08, 0.09, 0.105, 0.12, 0.14, 0.17, 0.20] as [Float] { let r = one({ $0.near = n }, seed: 5, false); print("distance between buds", n, "ring", 0.24, "-> angle", r.0, "+-", r.1) }
}
