import Foundation
import Metal
import simd
import ImageIO
setbuf(stdout, nil)
Quiet.force = CommandLine.arguments.firstIndex(of: "-quiet").flatMap { Int(CommandLine.arguments[$0 + 1]) } ?? -1; Quiet.look()
let args = CommandLine.arguments, mode = args.count > 1 ? args[1] : "grow", base = GPU.folder.deletingLastPathComponent().path
func value(_ name: String, _ d: Float) -> Float { if let i = args.firstIndex(of: "-" + name), i + 1 < args.count { return Float(args[i + 1])! }; return d }
func word(_ name: String, _ d: String) -> String { if let i = args.firstIndex(of: "-" + name), i + 1 < args.count { return args[i + 1] }; return d }
func point(_ name: String, _ d: SIMD3<Float>) -> SIMD3<Float> { let p = word(name, "").split(separator: ",").compactMap { Float($0) }; return p.count == 3 ? SIMD3(p[0], p[1], p[2]) : d }
func file(_ name: String, _ d: String) -> String { let w = word(name, d); return w.hasPrefix("/") ? w : "\(base)/tries/\(w)" }

/// The grid that covers what this camera sees, with a little around it.
func grid(_ l: Light, step: Float, near: Float, far: Float, wide: Float = 1.15) -> Grid { var q = Grid(); q.eye = l.scene.eye; q.right = l.scene.right; q.up = l.scene.up; q.ahead = l.scene.ahead; q.step = step; q.near = near; q.margin = 4 * step; let a = Float(l.width) / Float(l.height); q.bricks = SIMD4(Int32(2 * wide * a / l.scene.focal / step / 8), Int32(2 * wide / l.scene.focal / step / 8), Int32(log(far / near) / step / 8), 0); return q }
func newBody(_ g: GPU) -> Body {
    let c = Chambers(); c.finest = value("finest", 0.05); c.wide = value("wide", c.wide); c.lip = value("lip", c.lip); c.stand = value("stand", c.stand); c.fill = value("fill", c.fill); c.all[0].ball = SIMD4(point("at0", SIMD3(0.12, 0.05, 0.62)), 1); c.old = c.all
    let b = Body(g, c, most: Int(value("most", 12)) * 1_000_000); b.life.kappa = value("kappa", 0.006); b.life.sigma = value("sigma", 0.022); b.life.cap = value("cap", 0.030); b.life.thin = value("thin", 0.11); b.life.swell = value("swell", 0.09); b.life.idle = value("idle", 0.004); b.life.steep = value("steep", 1.5); b.life.throb = value("throb", 0.3); b.life.tip = value("tip", 1); b.life.bud = value("bud", 1); b.life.slow = value("slowly", 1); b.life.settle = value("settle", 0.02); b.life.speed = value("speed", 3); b.life.small = value("small", 0); b.life.use = value("use", 0.012); b.eager = value("eager", 0.6); shape(b); return b
}
func shape(_ b: Body) { b.world.thick = value("thick", 0.018); b.world.fillet = value("fillet", 0.035); b.world.shell = b.chambers.shell; b.world.relief = value("envelope", 0.16); b.world.reach = value("reach", 4.0); b.world.lipped = value("lipped", 1.0); b.world.rind = value("rind", 1.5) }
/// Colours of the body. It has no lamp: all light is given off by its own tissue, where the blood brings it and growth burns it.
func dress(_ l: Light, _ f: Flesh) {
    let glow = value("glow", 6); f.look = [SIMD4(point("skin", SIMD3(0.88, 0.755, 0.58)), value("wander", 1.2)), SIMD4(point("red", SIMD3(0.75, 0.42, 0.23)), value("blood", 0.4)), SIMD4(point("dim", SIMD3(1, 0.42, 0.14)) * glow, 1), SIMD4(value("mist", 0.35), value("slim", 0.004), value("full", 0.03), value("tint", 0.9)), SIMD4(point("hot", SIMD3(1, 0.70, 0.42)) * glow, 0)]
    l.scene.film = value("film", 0); l.scene.wander = 64; l.scene.bounces = UInt32(value("bounces", 6)); l.scene.rough = 0.28; l.scene.skyLow = .zero; l.scene.skyHigh = .zero; l.print.exposure = value("ev", 1); l.print.contrast = value("contrast", 1.32); l.print.colour = value("colour", 1.15)
}
if mode == "grow" {
    let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g), c = b.chambers, n = Int(value("ticks", 1300)); if word("from", "") != "" { b.wake(file("from", "")) } else { b.seed() }; var t = Date(); let calmer = Int(value("calmer", 300)), k = b.life.kappa, dt = value("dt", 1 / 900)
    for i in 0..<n { let u = Float(i) / Float(n); b.life.kappa = word("from", "") != "" ? k : k * (1 + 3 * (1 - simd_smoothstep(0.2, 0.6, u))); b.turns = Int(value("turns", 24)); b.tick(i < n - calmer ? dt : dt * 0.35)
        if i % 50 == 49 { print(i + 1, "nodes", b.alive, "born", b.born, "died", b.died, "chambers", c.order.count, "of the first", c.kids[0].count, "why", b.causes, "net", b.netParts, "balance", b.balanced, "unfed", b.orphans, "s", Date().timeIntervalSince(t), b.ms.mapValues { $0.rounded() }); t = Date() } }
    b.keep(file("state", "body.bin"))
}
if mode == "look" {
    let l = try Light(width: Int(value("w", 1400)), height: Int(value("h", 788))), g = try GPU(l.device), flesh = Flesh(g), b = newBody(g); b.wake(file("state", "body.bin")); shape(b); dress(l, flesh)
    let c0 = b.chambers.all[0], eye = point("eye", .zero), at = point("at", c0.ball.xyz + c0.axis * c0.ball.w * 0.9); l.scene.look(from: eye, at: at); let px = word("px", "").split(separator: ",").compactMap { Float($0) }; if px.count == 2 { let s = l.scene, k = (px[0] - 700) / 394 / 1.3, j = (394 - px[1]) / 394 / 1.3; l.scene.look(from: eye, at: eye + s.focus * (s.ahead + s.right * k + s.up * j).xyz) }; l.scene.focal = value("focal", 1.3); if value("focus", 0) > 0 { l.scene.focus = value("focus", 0) }; l.scene.lens = value("lens", 0.004)
    let step = value("step", 0.0016), far = value("far", 3.2); var q = grid(l, step: step, near: value("near", 0.03), far: far); q.eps = value("quick", 0); b.world.grain = step * value("fine", 1.1); b.vesselField(q, far: far); let m = flesh.skin(q, b.form); print("net", b.netParts, "draw", b.ms["draw"]!, b.segments, b.entries, "mesh", m.corners, flesh.parts, flesh.share, flesh.ms)
    probe(l, b, m); l.place([.init(mesh: UInt32(l.add(m)))]); l.render(samples: Int(value("spp", 128)), calm: Int(value("calm", 0))); print("render", l.seconds); l.save(word("name", "").hasPrefix("/") ? word("name", "") : "\(base)/tries/\(word("name", "look")).jpg")
}

if mode == "count" { let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g); b.wake(file("state", "body.bin")); let H = b.home.at(SIMD2<Int32>.self), P = b.place.at(SIMD4<Float>.self), c = b.chambers; var out = [Int: Int](), diaphragm = [Int: Int](), side = [Int: Int](), rooms = [Int: Int]()
    for k in c.all.indices where c.all[k].live { rooms[Int(c.all[k].depth), default: 0] += 1 }
    for i in 0..<b.count where P[i].w > 0 { let a = Int(H[i].x), q = Int(H[i].y), A = c.all[a]; if q < 0 { out[Int(A.depth), default: 0] += 1 } else if c.all[q].parent == Int32(a) || A.parent == Int32(q) { diaphragm[Int(max(A.depth, c.all[q].depth)), default: 0] += 1 } else { side[Int(max(A.depth, c.all[q].depth)), default: 0] += 1 } }
    print("rooms", rooms, "outer wall", out, "mouth walls", diaphragm, "side walls", side)
    for k in c.kids[0].prefix(40) { let q = c.all[Int(k)]; var o = 0, m = 0; for i in 0..<b.count where P[i].w > 0 { if H[i].x == k && H[i].y < 0 { o += 1 } else if (H[i].x == k && H[i].y == 0) || (H[i].x == 0 && H[i].y == k) { m += 1 } }; print(k, "theta", q.theta, "r", q.ball.w, "mouth", q.mouth, "health", q.health, "fed", q.fed, "outer", o, "mouth wall", m) }
}

if mode == "flow" { let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g); b.wake(file("state", "body.bin")); b.tick(1e-9); print("one tick", b.balance()); for i in 0..<8 { let t = Date(); b.flow(24); print(i, b.balance(), Date().timeIntervalSince(t)) } }

if mode == "glow" { let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g); b.wake(file("state", "body.bin")); let H = b.home.at(SIMD2<Int32>.self), P = b.place.at(SIMD4<Float>.self), Z = b.state.at(SIMD4<Float>.self), B = b.blood.at(SIMD4<Float>.self), c = b.chambers; var h = [Double](repeating: 0, count: 12), a = h, cs: [Float] = [], ts: [Float] = []; for i in 0..<b.count where P[i].w > 0 { let k = min(11, Int(Z[i].y * 10)), s = Double(P[i].w * P[i].w); h[k] += s * Double(Z[i].y); a[k] += s; if i % 101 == 0 { cs.append(B[i].x); ts.append(B[i].z) } }; cs.sort(); ts.sort(); print("light given off, by its strength", h.map { ($0 * 1000).rounded() }, "area", a.map { ($0 * 100).rounded() / 100 }, "blood", (0...10).map { cs[$0 * (cs.count - 1) / 10] }, "late", (0...10).map { ts[$0 * (ts.count - 1) / 10] }); _ = H; _ = c }

if mode == "patch" { let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g); b.wake(file("state", "body.bin")); let H = b.home.at(SIMD2<Int32>.self), P = b.place.at(SIMD4<Float>.self), Z = b.state.at(SIMD4<Float>.self), B = b.blood.at(SIMD4<Float>.self), c = b.chambers, A = c.all[0]; var n = 0; for i in 0..<b.count where P[i].w > 0 && H[i].y < 0 && Z[i].y > 0.5 { let q = c.all[Int(H[i].x)], t = acos(simd_dot(simd_normalize(P[i].xyz - q.ball.xyz), q.axis)), t0 = acos(simd_dot(simd_normalize(P[i].xyz - A.ball.xyz), A.axis)); if t > 0.5 && t0 > 0.6 && q.depth <= 1 { n += 1; if n % 500 == 0 { print("room", H[i].x, "depth", q.depth, "theta in it", t, "in A", t0, "state", Z[i], "blood", B[i], "burn", q.burn, "kids", c.kids[Int(H[i].x)].count, "birth", q.birth, "theta", q.theta, "health", q.health) } } }; print(n) }

/// What does the eye meet through one point of the picture? For finding faults.
func probe(_ l: Light, _ b: Body, _ m: Light.Body) {
    for pair in word("probe", "").split(separator: ";") { let px = pair.split(separator: ",").compactMap { Float($0) }, s = l.scene, k = (px[0] - 700) / 394, j = (394 - px[1]) / 394, d = simd_normalize((s.ahead * s.focal + s.right * k + s.up * j).xyz), P = m.place.at(MTLPackedFloat3.self), F = m.corner.at(MTLPackedFloat3.self), G = m.glow.at(SIMD4<Float>.self); var hits: [(Float, Int)] = []; let f = UnsafeRawPointer(F).assumingMemoryBound(to: UInt32.self); func p(_ i: UInt32) -> SIMD3<Float> { let q = P[Int(i)]; return SIMD3(q.x, q.y, q.z) }
        for t in 0..<m.corners { let a = p(f[t * 3]); if simd_length(simd_cross(a, d)) > 0.02 * simd_length(a) { continue }; let e = p(f[t * 3 + 1]) - a, g = p(f[t * 3 + 2]) - a, h = simd_cross(d, g), det = simd_dot(e, h); if abs(det) < 1e-20 { continue }; let u = -simd_dot(a, h) / det, q = simd_cross(-a, e), v = simd_dot(d, q) / det; if u < 0 || v < 0 || u + v > 1 { continue }; hits.append((simd_dot(g, q) / det, t)) }
        for (t, i) in hits.sorted(by: { $0.0 < $1.0 }).prefix(6) { let x = d * t; let near = b.chambers.all.indices.filter { b.chambers.all[$0].live }.map { ($0, simd_length(x - b.chambers.all[$0].ball.xyz) - b.chambers.all[$0].ball.w) }.sorted { $0.1 < $1.1 }.prefix(4); print(pair, "at", t, "glow", G[Int(f[i * 3])], "flesh", m.flesh.at(SIMD4<Float>.self)[Int(f[i * 3])], near.map { ($0.0, b.chambers.all[$0.0].depth, b.chambers.all[$0.0].ball.w, $0.1, b.chambers.all[$0.0].health) }) } }
}

if mode == "make" { try makeFilm() }
if mode == "watch" { try watch() }
if mode == "angles" { angles() }
if mode == "bind" { try bind() }
/// Films the descent. Every picture is one tick of the body's life.
if mode == "film" {
    let W = Int(value("w", 1920)), H = Int(value("h", 1080)), l = try Light(width: W, height: H), g = try GPU(l.device), flesh = Flesh(g), b = newBody(g), c = b.chambers; b.wake(file("state", "body.bin")); shape(b); dress(l, flesh); b.turns = Int(value("turns", 48)); l.scene.focal = value("focal", 1.3); l.scene.lens = 0
    let frames = Int(value("frames", 720)), step = value("step", 0.0016), far = value("far", 3.2), dt = value("dt", 1 / 1100), spp = Int(value("spp", 16)), every = Int(value("every", 0)), first = Int(value("first", 0)), clear = value("clear", 1) > 0 ? Light.Remember(l) : nil; var way = Voyage(c, pace: value("pace", 0.0095)), ev = value("ev", 0.3), move = SIMD3<Float>.zero; let bright = value("bright", 1.2)
    let film = every == 0 ? try Light.Film("\(base)/tries/\(word("name", "film")).mp4", width: W, height: H, megabits: 40) : nil; var said = Date(), dead = 0, made = 0
    for i in 0..<frames {
        b.tick(dt, move: move, look: way.look); dead += c.gone; made += c.born; let was = way.room; move = way.step(c, ripe: value("ripe", 0.85), beats: 1); if way.room != was { print("frame", i, "enters", way.room, "generation", c.all[way.room].depth, "radius", c.all[way.room].ball.w, "daughters", c.kids[way.room].count) }; let deep = Float(c.all[way.room].depth); c.base += (deep - c.base) * 0.012
        if i < first || (every > 0 && i % every != 0) { continue }
        l.scene.eye = .zero; l.scene.ahead = SIMD4(way.look, 0); l.scene.up = SIMD4(way.up, 0); l.scene.right = SIMD4(simd_cross(way.look, way.up), 0); l.scene.focus = way.scale
        let near = exp((log(value("near", 0.05) * way.scale) / step).rounded() * step); var q = grid(l, step: step, near: near, far: min(far, way.scale * 60), wide: 1.12); q.eps = 1; b.world.grain = step * value("fine", 1.6); b.vesselField(q, far: far); let m = flesh.skin(q, b.form); if l.has { l.add(m, as: 0) } else { l.add(m) }; l.place([.init(mesh: 0)])
        l.print.exposure = ev; l.render(samples: spp, calm: 0, seed: i, clear: clear); let now = l.brightness(); if every > 0 { clear?.fresh = true; ev = bright / max(now, 1e-5) * 0.1; l.save("\(base)/tries/\(word("name", "film"))-\(i).jpg") } else { ev *= pow(min(max(bright * 0.1 / max(now * ev, 1e-6), 0.5), 2), 0.03); film!.add(l.image()); if i % 40 == 0 { l.save("\(base)/tries/\(word("name", "film"))-\(i).jpg") } }
        if i % 20 == 0 || every > 0 { print(i, "room", way.room, "next", way.next, "scale", way.scale, "ev", ev, "bright", now, "nodes", b.alive, "chambers", c.order.count, "born", made, "gone", dead, "corners", m.places, "parts", flesh.parts, "s", Date().timeIntervalSince(said), "render", l.seconds, "traced", l.traced, flesh.ms.mapValues { $0.rounded() }, b.ms.mapValues { $0.rounded() }); said = Date() }
    }
    film?.end(); b.keep("\(base)/tries/end.bin")
}

/// Reads the numbers of form and flow off the living body.
if mode == "measure" {
    let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g), c = b.chambers; b.wake(file("state", "body.bin")); b.turns = 48; for _ in 0..<3 { b.tick(1e-6) }; for _ in 0..<12 { b.flow(48) }
    func mid(_ a: [Float]) -> (Float, Float, Float) { let s = a.sorted(); return s.isEmpty ? (0, 0, 0) : (s[s.count / 4], s[s.count / 2], s[s.count * 3 / 4]) }
    var turn: [Float] = [], near = [Int: Int](), ratio = [Int32: [Float]](), rooms = [Int32: Int](); for k in c.all.indices where c.all[k].live { let d = c.all[k].depth; rooms[d, default: 0] += 1; if c.all[k].parent >= 0 && c.all[k].theta > 0.8 && !c.all[k].fading { ratio[d, default: []].append(c.all[k].size) }
        let q = c.kids[k].map { c.all[Int($0)] }; if q.count > 30 { for i in 1..<q.count where q[i].number == q[i - 1].number + 1 && q[i].number > 25 { var a = (q[i].phi - q[i - 1].phi) * 180 / Float.pi; a -= 360 * floor(a / 360); turn.append(min(a, 360 - a)) }
            for x in q where x.number > 25 && x.theta < 0.9 { let n = q.filter { $0.number != x.number }.map { (simd_length($0.axis - x.axis), abs(Int($0.number - x.number))) }.sorted { $0.0 < $1.0 }.prefix(6); for y in n { near[y.1, default: 0] += 1 } } } }
    print("chambers by generation", rooms.sorted { $0.key < $1.key }.map { $0.value }, "all", c.order.count); let t = mid(turn); print("turn from bud to bud: quartiles and middle", t, "of", turn.count, "golden angle 137.508"); let sum = near.values.reduce(0, +); print("numbers by which neighbours differ (share)", near.sorted { $0.value > $1.value }.prefix(10).map { ($0.key, Float($0.value) / Float(sum)) })
    print("daughter's radius over mother's, by generation", ratio.sorted { $0.key < $1.key }.map { ($0.key, mid($0.value)) })
    let P = b.place.at(SIMD4<Float>.self), U = b.up.at(UInt32.self), L = b.link.at(UInt32.self), R = b.rho.at(Float.self), Q = b.q.at(Float.self), Z = b.state.at(SIMD4<Float>.self), B = b.blood.at(SIMD4<Float>.self), F = b.facing.at(SIMD4<Float>.self), M = b.mark.at(UInt32.self), p = b.p.at(Float.self), n = b.count, me = UInt32(b.body)
    var list = (0..<n).filter { P[$0].w > 0 && M[$0] == me && p[$0] < 1e11 }; list.sort { p[$0] > p[$1] }; var order = [UInt8](repeating: 0, count: n), top = order, twice = order, kids = [Float](repeating: 0, count: n), arms = [Int](repeating: 0, count: 9), murray: [Float] = [], x: [Float] = [], y: [Float] = []
    var count = [Int](repeating: 0, count: 16), width = [Double](repeating: 0, count: 16), long = width, flowed = width, light = 0.0, back = 0.0, drinks = 0.0, joints = 0, three = 0
    for i in list { let o = max(1, twice[i] > 1 ? top[i] + 1 : top[i]); order[i] = o; let u = U[i]; light += Double(B[i].x * Z[i].w); back += Double(B[i].y * Z[i].w); drinks += Double(Z[i].w); var a = 0, r: Float = 0; for k in 0..<Body.K where L[i * Body.K + k] != UInt32.max { a += 1; if L[i * Body.K + k] == u { r = R[i * Body.K + k] } }; arms[a] += 1; if a > 2 { joints += 1; if a == 3 { three += 1 } }
        if u == UInt32.max || r <= 0 { continue }; let j = Int(u); if o > top[j] { top[j] = o; twice[j] = 1 } else if o == top[j] { twice[j] = min(twice[j] + 1, 3) }; kids[j] += r * r * r; width[Int(o)] += Double(r); long[Int(o)] += 1; flowed[Int(o)] += Double(Q[i]); if kids[i] > 0 && o > 2 { murray.append(kids[i] / (r * r * r)) }; if i % 7 == 0 && Q[i] > 0 && order[i] > 2 { x.append(log(Q[i])); y.append(log(r)) } }
    for i in list { let u = U[i]; if u == UInt32.max || order[Int(u)] != order[i] { count[Int(order[i])] += 1 } }
    print("net", b.netParts, "in = needed", b.balance(), "joints", joints, "with three arms", Float(three) / Float(max(joints, 1)), "arms", arms); let top_ = count.lastIndex { $0 > 0 } ?? 1; print("vessels by order (Strahler)", count[1...top_], "ratio", (2...max(top_, 2)).map { Float(count[$0 - 1]) / Float(max(count[$0], 1)) }); let w = (1...top_).map { width[$0] / max(long[$0], 1) }; print("mean width by order", w, "ratio", (1..<w.count).map { Float(w[$0] / w[$0 - 1]) })
    let mx = x.reduce(0, +) / Float(max(x.count, 1)), my = y.reduce(0, +) / Float(max(y.count, 1)); var sxy: Float = 0, sxx: Float = 0; for i in x.indices { sxy += (x[i] - mx) * (y[i] - my); sxx += (x[i] - mx) * (x[i] - mx) }; print("Murray: cubes of the branches over cube of the stem", mid(murray), "width ~ flow^", sxy / max(sxx, 1e-9), "(1/3 by the law)"); print("light in the blood", light / drinks, "of it from the dead", back / light, "latest beat", b.blood.at(SIMD4<Float>.self)[0].z); _ = F; _ = width
}
/// Is it one body? Labels the net, and then the flesh itself, on an even grid over the whole organism.
if mode == "proof" {
    let g = try GPU(MTLCreateSystemDefaultDevice()!), b = newBody(g), flesh = Flesh(g); b.wake(file("state", "body.bin")); let net = b.whole(); print("net: parts", net.parts, "largest", net.largest, "of", net.all, "share", Float(net.largest) / Float(net.all), "- only the largest is ever drawn")
    let c0 = b.chambers.all[0].ball, step = value("step", 0.0036), size = value("size", 1.55); b.world.grain = 2.2 * step; b.roomField(0); var q = Grid(); q.eye = SIMD4(c0.xyz - size, 1); q.step = step; q.bricks = SIMD4(repeating: Int32(2 * size / step / 8) + 1); q.bricks.w = 0; q.margin = 0; b.vesselField(q, far: 100, all: true); let m = flesh.skin(q, b.form); print("flesh: corners", m.places, "skins", flesh.parts, "| hollows (chambers without a mouth yet)", flesh.hollows, "| loose pieces, never drawn", flesh.loose, "their volume over the body's", flesh.looseVolume / flesh.bodyVolume, "largest", flesh.shown.sorted(by: >).prefix(5), "body volume", flesh.bodyVolume)
}
/// How fast is it? Times every step at 1920 x 1080, best and middle of many.
if mode == "pace" {
    let W = Int(value("w", 1920)), H = Int(value("h", 1080)), l = try Light(width: W, height: H), g = try GPU(l.device), flesh = Flesh(g), b = newBody(g); b.wake(file("state", "body.bin")); shape(b); dress(l, flesh); b.turns = Int(value("turns", 24)); l.scene.lens = 0; let c0 = b.chambers.all[0]; l.scene.look(from: .zero, at: c0.ball.xyz + c0.axis * c0.ball.w * 0.9); l.scene.focal = 1.3; let step = value("step", 0.0024), clear = Light.Remember(l); var all: [String: [Double]] = [:]; func time(_ n: String, _ f: () -> Void) { let t = Date(); f(); all[n, default: []].append(Date().timeIntervalSince(t) * 1000) }; var corners = 0
    for i in 0..<Int(value("rounds_", 15)) { time("tick") { b.tick(1 / 1100, look: l.scene.ahead.xyz) }; var q = grid(l, step: step, near: 0.05, far: 3.2, wide: 1.12); q.eps = 1; b.world.grain = step * 1.1; var m: Light.Body?; time("vessels to field") { b.vesselField(q, far: 3.2) }; time("mesh") { m = flesh.skin(q, b.form) }; corners = m!.places; time("ray structure") { if l.has { l.add(m!, as: 0) } else { l.add(m!) }; l.place([.init(mesh: 0)]) }
        time("whole picture, 1 path, denoised") { l.render(samples: 1, seed: i, clear: clear) }; all["trace 1 path", default: []].append(l.traced * 1000); time("whole picture, 4 paths, denoised") { l.render(samples: 4, seed: i, clear: clear) }; all["trace 4 paths", default: []].append(l.traced * 1000); time("no denoiser, 1 path") { l.render(samples: 1, seed: i) } }
    print("nodes", b.alive, "chambers", b.chambers.order.count, "corners", corners, W, H); for (k, v) in all.sorted(by: { $0.key < $1.key }) { let s = v.dropFirst().sorted(); print(k, "best", s[0], "middle", s[s.count / 2]) }
}
