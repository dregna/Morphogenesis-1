import Metal
import simd
import Foundation

struct Life { var look = SIMD4<Float>(0, 0, 1, 0); var count: Int32 = 0; var mask: UInt32 = 0, seed: UInt32 = 1, body: UInt32 = 0; var sigma: Float = 0.022, kappa: Float = 0.006, time: Float = 0, dt: Float = 0; var cap: Float = 0.030, thin: Float = 0.085, widen: Float = 0.25, wither: Float = 0.05; var speed: Float = 3, use: Float = 0.012, eager: Float = 1, give: Float = 0.3; var period: Float = 1, swell: Float = 0.09, back: Float = 2, inlet: Float = -0.955; var need: Float = 1e6, idle: Float = 0.004, throb: Float = 0.5, steep: Float = 6; var tempo: Float = 1.0 / 75, tip: Float = 1, bud: Float = 1, small: Float = 0; var widest: Float = 1, slow: Float = 1, settle: Float = 0.02, unused2: Float = 0 }
struct Room { var ball = SIMD4<Float>(), axis = SIMD4<Float>(), side = SIMD4<Float>(), life = SIMD4<Float>(); var parent: Int32 = -1, depth: Int32 = 0, unused0: Int32 = 0, unused1: Int32 = 0 }
struct Eye { var eye = SIMD4<Float>(), right = SIMD4<Float>(), up = SIMD4<Float>(), ahead = SIMD4<Float>(); var tx: Float = 0, ty: Float = 0, near: Float = 0, far: Float = 0; var count: Int32 = 0, all: Int32 = 0; var unused0: Float = 0, unused1: Float = 0 }

/// The whole living body: chambers, the walls between them, and the net of vessels in the walls. The eye is the origin; the body moves past it.
final class Body {
    static let K = 8, table = 1 << 22, roomTable = 1 << 22, segTable = 1 << 26
    let g: GPU, chambers: Chambers; var life = Life(), world = World(); let most: Int
    private(set) var count = 0, alive = 0, born = 0, died = 0, ms: [String: Double] = [:], body: Int32 = 0, segments = 0, netParts = (parts: 0, largest: 0, all: 0), reborn: Float = 0
    var place, moved, facing, state, blood, home, own, link, link2, rho, rho2, load, load2, p, q, up, r, d, sprout, root, mark, at, at2, way, way2: MTLBuffer, room, before: MTLBuffer
    private let part2, start, used, who, won, start2, who2, rstart, rused, stat, levels: MTLBuffer; private var rlist, vstart, vused, vlist, seg, segStart: MTLBuffer
    private(set) var orphans = 0, causes: [Int] = []; private(set) var balanced: Float = 1; var ticks = 0, turns = 24, sprouting = true, rounds = 2, budget: Int, eager: Float = 0.5
    init(_ g: GPU, _ c: Chambers, most n: Int) {
        self.g = g; chambers = c; most = n; budget = n * 19 / 20; let K = Body.K, F = Float.self, V = SIMD4<Float>.self, U = UInt32.self; life.mask = UInt32(Body.table - 1); world.mask = UInt32(Body.roomTable - 1); world.smask = UInt32(Body.segTable - 1); world.ring = c.ring; world.near = c.near; world.wide = c.wide; world.flux = c.flux; world.end = c.end
        place = g.make(V, n); moved = g.make(V, n); facing = g.make(V, n); state = g.make(V, n); blood = g.make(V, n); home = g.make(SIMD2<Int32>.self, n); own = g.make(F, n); link = g.make(U, n * K); link2 = g.make(U, n * K); rho = g.make(F, n * K); rho2 = g.make(F, n * K); load = g.make(F, n * K); load2 = g.make(F, n * K); p = g.make(F, n); q = g.make(F, n); up = g.make(U, n); r = g.make(F, n); d = g.make(F, n); sprout = g.make(V, n); at = g.make(U, n); at2 = g.make(U, n); way = g.make(V, n * 2); way2 = g.make(V, n * 2); root = g.make(U, n); mark = g.make(U, n); room = g.make(Room.self, c.most + 1); before = g.make(Room.self, c.most + 1)
        part2 = g.make(F, 8); start = g.make(U, Body.table + 1); used = g.make(U, Body.table + 1); who = g.make(U, n); won = g.make(U, n + 1); start2 = g.make(U, Body.table + 1); who2 = g.make(U, n); rstart = g.make(U, Body.roomTable + 1); rused = g.make(U, Body.roomTable + 1); stat = g.make(V, c.most + 1); levels = g.make(Int32.self, 2)
        rlist = g.make(U, 16); vstart = g.make(U, 16); vused = g.make(U, 16); vlist = g.make(U, 16); seg = g.make(U, 16); segStart = g.make(U, n + 1); memset(link.contents(), 255, link.length)
    }
    private lazy var last: MTLBuffer = { let b = g.make(Room.self, chambers.most + 1); memcpy(b.contents(), room.contents(), b.length); return b }()
    /// Remembers where every chamber stands in this picture, for the next one.
    func shown() { memcpy(last.contents(), room.contents(), chambers.all.count * MemoryLayout<Room>.stride) }
    var form: Form { Form(world: world, room: room, before: last, rstart: rstart, rlist: rlist, vstart: vstart, vlist: vlist, seg: seg) }
    static func beat(_ t: Float) -> Float { let x = t - floor(t), a = (x - 0.22) / 0.10, b = (x - 0.50) / 0.10; return 0.45 + 2.3 * exp(-a * a) + 0.75 * exp(-b * b) }

    private var beats: [Int: Float] = [:]
    /// Puts the chambers where the field can read them. The beat, when it arrives, bellies them a little.
    func roomField(_ dt: Float) {
        swap(&room, &before); let c = chambers, n = c.all.count, R = room.at(Room.self), B = before.at(Room.self), Z = stat.at(SIMD4<Float>.self); var least: Float = 1e9, large: Float = 0
        for k in 0..<n { let q = c.all[k]; var x = Room(); let late = beats[k, default: Z[k].x > 0 ? Z[k].z / Z[k].x : 0]; if Z[k].x > 0 { beats[k] = late + (Z[k].z / Z[k].x - late) * 0.03 } else { beats[k] = nil }; let swell = 1 + 0.15 * life.swell * min(max(Body.beat(life.time / life.period - late) - 1, -1), 1.8)
            x.ball = q.ball; x.ball.w *= swell; x.axis = SIMD4(q.axis, q.mouth * swell); x.side = SIMD4(q.side, c.kids[k].isEmpty ? 0 : dt * c.rate(k) * q.push * q.push * min(q.fed, 1.2) * (q.fading ? 0.3 : 1)); let shown = q.live && x.ball.w > 2.5 * world.grain * simd_length(x.ball.xyz); x.life = SIMD4(q.health, q.burn, shown ? 1 : 0, 1); x.parent = q.parent; x.depth = q.depth; R[k] = x
            if shown { least = min(least, x.ball.w); large = max(large, x.ball.w); if B[k].life.z <= 0 { B[k] = x } } }
        world.rooms = Int32(n); world.lmin = Int32(floor(log2(least))); world.lmax = Int32(floor(log2(large))); let w = world
        g.batch { b in b.run("clear", Body.roomTable + 1, [rstart]); b.run("clear", Body.roomTable + 1, [rused]); b.constant(w, 0); b.go("roomCount", n, [(1, room), (2, rstart)]) }; let all = addUp(rstart, Body.roomTable + 1); if rlist.length < all * 8 { rlist = g.make(UInt64.self, all * 5 / 4) }
        g.batch { b in b.constant(w, 0); b.go("roomFill", n, [(1, room), (2, rstart), (3, rused), (4, rlist)]) }
    }
    /// The first cell, at the pole where the blood comes in.
    func seed() { let c = chambers.all[0], x = c.ball.xyz - c.axis * c.ball.w * (1 + world.shell); place.at(SIMD4<Float>.self)[0] = SIMD4(x, life.sigma * c.ball.w); facing.at(SIMD4<Float>.self)[0] = SIMD4(c.axis, c.ball.w); state.at(SIMD4<Float>.self)[0] = SIMD4(1, 1, 0, 1); blood.at(SIMD4<Float>.self)[0] = SIMD4(1, 0, 0, 1); home.at(SIMD2<Int32>.self)[0] = SIMD2(0, -1); count = 1; alive = 1; roomField(0) }
    private func set(_ b: GPU.Batch, _ name: String, _ n: Int, wall: Bool, _ list: [MTLBuffer]) { var i = 0; if wall { b.constant(world, 0); for x in [room, rstart, rlist] { i += 1; b.e.setBuffer(x, offset: 0, index: i) }; i = 4 }; b.constant(life, i); b.go(name, n, list.enumerated().map { (i + 1 + $0.offset, $0.element) }) }
    private func hash(_ x: MTLBuffer, _ start: MTLBuffer, _ who: MTLBuffer) { g.batch { b in b.run("clear", Body.table + 1, [start]); b.run("clear", Body.table + 1, [used]); set(b, "cellCount", count, wall: false, [x, start]) }; addUp(start, Body.table + 1); g.batch { set($0, "cellFill", count, wall: false, [x, start, used, who]) } }
    private func lap(_ k: String, _ t: inout Date) { let n = Date(); ms[k] = n.timeIntervalSince(t) * 1000; t = n }

    /// One tick of life. `move`: how the body shifts past the eye.
    func tick(_ dt: Float, move: SIMD3<Float> = .zero, look: SIMD3<Float> = SIMD3(0, 0, 1)) {
        var t = Date(); ticks += 1; life.dt = 0.02; life.time += life.tempo; life.look = SIMD4(look, 0); life.seed = UInt32(truncatingIfNeeded: ticks &* 2654435761); life.count = Int32(count); feel(); chambers.step(dt, eye: .zero, move: move); roomField(dt); lap("chambers", &t)
        g.batch { b in set(b, "moveNodes", count, wall: true, [before, place, moved, facing, link, rho, state, home, own]) }; swap(&place, &moved); hash(place, start, who); lap("move", &t)
        g.batch { b in set(b, "relink", count, wall: true, [place, start, who, link, rho, load, link2, rho2, load2]); b.run("mutual", count, [link2, link]) }; swap(&rho, &rho2); swap(&load, &load2); lap("link", &t)
        g.batch { b in set(b, "roots", count, wall: true, [place, home, root]) }; netParts = whole(); lap("whole", &t); flow(turns); flow(turns); if ticks % 50 == 0 { balanced = balance() }; lap("flow", &t)
        memset(stat.contents(), 0, chambers.all.count * 16); g.batch { b in set(b, "adapt", count, wall: false, [place, link, up, q, rho, load]);  set(b, "live", count, wall: true, [place, state, blood, home, facing, mark, stat, p, root]) }; lap("live", &t)
        if sprouting { sprouts(); for _ in 1..<rounds { life.count = Int32(count); life.seed &+= 77777; hash(place, start, who); sprouts(more: true) } }; if ticks % 40 == 0 { tidy() }; lap("sprout", &t)
    }
    /// What each chamber gets from the blood decides how fast it grows: pressure lost on the way there, against others of its kind.
    private func feel() { let Z = stat.at(SIMD4<Float>.self), c = chambers; var by: [Int32: [Float]] = [:]; for k in c.all.indices where c.all[k].live && Z[k].x > 8 { by[c.all[k].depth, default: []].append(Z[k].y / Z[k].x) }; let mid = by.mapValues { v -> Float in let s = v.sorted(); return s[s.count / 2] }
        for k in c.all.indices where c.all[k].live && Z[k].x > 8 { let m = max(mid[c.all[k].depth]!, 1e-9), want = min(max(1.5 - 0.5 * Z[k].y / Z[k].x / m, 0.35), 1.25); c.all[k].fed += (want - c.all[k].fed) * 0.05 } }
    /// Orders the nodes by where they are, and closes the gaps the dead left.
    func tidy() {
        life.count = Int32(count); hash(place, start, who); let n = Int(start.at(UInt32.self)[Body.table]), a4 = r, a16 = moved, now = d
        g.batch { b in b.run("inverse", n, [who, now]); b.run("shiftLinks", n, [who, now, place, link, link2, rho, rho2, load, load2]) }; swap(&link, &link2); swap(&rho, &rho2); swap(&load, &load2)
        for x in [facing, state, blood, place] { g.batch { $0.run("shift16", n, [who, x, a16]) }; memcpy(x.contents(), a16.contents(), n * 16) }; g.batch { $0.run("shift8", n, [who, home, a16]) }; memcpy(home.contents(), a16.contents(), n * 8)
        for x in [p, q, own] { g.batch { $0.run("shift4", n, [who, x, a4]) }; memcpy(x.contents(), a4.contents(), n * 4) }; g.batch { $0.run("shiftUp", n, [who, now, up, a4]) }; memcpy(up.contents(), a4.contents(), n * 4); count = n; alive = n; life.count = Int32(n); hash(place, start, who); whole()        // the labels went with the old order
    }
    private func sprouts(more: Bool = false) {
        // A closed house: there are `budget` cells in all. Those not in the body wait in a pool, new sprouts take from it, the dead go back to it.
        life.eager = eager * min(1, Float(max(budget - alive, 0)) / Float(budget) * 12)
        let n = count; g.batch { b in set(b, "propose", n, wall: true, [place, facing, state, start, who, sprout]) }; hash(sprout, start2, who2); g.batch { b in b.e.setBuffer(won, offset: 0, index: 0); b.constant(life, 4); b.go("elect", n, [(0, won), (1, sprout), (2, start2), (3, who2)]) }
        let P = place.at(SIMD4<Float>.self), S = sprout.at(SIMD4<Float>.self), N = facing.at(SIMD4<Float>.self), Z = state.at(SIMD4<Float>.self), w = won.at(UInt32.self), pp = p.at(Float.self), qq = q.at(Float.self), Uu = up.at(UInt32.self), bl = blood.at(SIMD4<Float>.self), L = link.at(UInt32.self), H = home.at(SIMD2<Int32>.self), O = own.at(Float.self); let lanes = 32; var dead = [[Int32]](repeating: [], count: lanes), sons = [[Int32]](repeating: [], count: lanes), thirst = [Double](repeating: 0, count: lanes)
        dead.withUnsafeMutableBufferPointer { D in sons.withUnsafeMutableBufferPointer { B in thirst.withUnsafeMutableBufferPointer { T in let D = UncheckedSend(D), B = UncheckedSend(B), P = UncheckedSend(P), w = UncheckedSend(w), Z = UncheckedSend(Z), T = UncheckedSend(T); DispatchQueue.concurrentPerform(iterations: lanes) { k in var x: [Int32] = [], y: [Int32] = [], z = 0.0; for i in n * k / lanes..<n * (k + 1) / lanes { if P.v[i].w <= 0 { x.append(Int32(i)) } else { z += Double(Z.v[i].w); if w.v[i] == 1 { y.append(Int32(i)) } } }; D.v[k] = x; B.v[k] = y; T.v[k] = z } } } }; life.need = Float(max(thirst.reduce(0, +), 1))
        var spot = Array(dead.joined()); if !more && ticks % 50 == 0 { causes = [0, 0, 0, 0, 0, 0]; for i in spot { causes[min(max(Int(Z[Int(i)].w), 0), 5)] += 1 } }; let now = n - spot.count; died = more ? died : max(alive - now, 0); if !more { born = 0 }
        for i in sons.joined() { let i = Int(i); var to = count; if let q = spot.popLast() { to = Int(q) } else if count < most { count += 1 } else { break }; P[to] = S[i]; N[to] = N[i]; Z[to] = SIMD4(max(Z[i].x * 0.6, 0.36), Z[i].y, 0, S[i].w * S[i].w * N[i].w * 1e9); pp[to] = pp[i]; Uu[to] = UInt32(i); qq[to] = 0; bl[to] = bl[i]; H[to] = H[i]; O[to] = 0; for k in 0..<Body.K { L[to * Body.K + k] = UInt32.max }; born += 1 }
        alive = now + born
    }
    /// The blood finds its ways: what every cell gets, what passes it, when the beat arrives.
    func flow(_ turns: Int) {
        g.batch { b in for _ in 0..<turns { set(b, "press", count, wall: false, [place, link, rho, root, p, mark, state]) }; set(b, "feed", count, wall: false, [place, link, rho, root, p, up, state, facing, blood, q, at, way]); b.run("clear", count, [d])
            for _ in 0..<12 { b.run("gatherFlow", count, [at, way, d]); b.run("doubleWay", count, [at, way, d, at2, way2]); swap(&at, &at2); swap(&way, &way2) }; set(b, "arrive", count, wall: false, [place, root, at, way, p, q, blood]) }
    }
    /// Does the blood that comes in at the roots equal what the tissue drinks? 1 = exactly.
    func balance() -> Float { let R = root.at(UInt32.self), Q = q.at(Float.self), Z = state.at(SIMD4<Float>.self), P = place.at(SIMD4<Float>.self), M = mark.at(UInt32.self); var into = 0.0, need = 0.0; for i in 0..<count where P[i].w > 0 && M[i] == UInt32(body) { if R[i] == 1 { into += Double(Q[i]) }; need += Double(Z[i].w) }; var lone = 0; let U = up.at(UInt32.self); for i in 0..<count where P[i].w > 0 && M[i] == UInt32(body) && R[i] == 0 && U[i] == UInt32.max { lone += 1 }; orphans = lone; return Float(into / need) }
    /// Labels the connected parts of the net. Returns how many there are, how large the largest is, and marks it as the body.
    @discardableResult func whole() -> (parts: Int, largest: Int, all: Int) {
        let n = count, changed = part2; g.batch { $0.run("netStart", n, [place, mark]) }; var rounds = 0
        repeat { changed.at(UInt32.self)[0] = 0; g.batch { b in for _ in 0..<4 { b.run("netHook", n, [link, mark, changed]); b.run("netJump", n, [mark]) } }; rounds += 1 } while changed.at(UInt32.self)[0] != 0 && rounds < 50
        memset(d.contents(), 0, n * 4); g.batch { $0.run("netSize", n, [mark, d]) }; let s = d.at(UInt32.self); var all = 0, parts = 0, best = 0; for i in 0..<n where s[i] > 0 { parts += 1; all += Int(s[i]); if s[i] > s[best] { best = i } }
        body = Int32(best); life.body = UInt32(best); return (parts, Int(s[best]), all)
    }
    /// Puts the vessels this grid can see where the field can read them.
    func vesselField(_ q: Grid, far: Float, all: Bool = false) {
        var t = Date(); var e = Eye(); e.eye = q.eye; e.right = q.right; e.up = q.up; e.ahead = q.ahead; e.tx = Float(q.bricks.x) * 4 * q.step; e.ty = Float(q.bricks.y) * 4 * q.step; e.near = q.near; e.far = far; e.count = body; e.all = all ? 1 : 0; let n = Body.segTable
        g.batch { b in b.constant(e, 0); b.go("drawCount", count, [(1, place), (2, link), (3, rho), (4, segStart), (5, mark)]) }; segStart.at(UInt32.self)[count] = 0; segments = addUp(segStart, count + 1); if seg.length < segments * 48 { seg = g.make(UInt8.self, segments * 60) }
        g.batch { b in b.constant(e, 0); b.constant(life, 1); b.go("drawFill", count, [(2, place), (3, link), (4, rho), (5, segStart), (6, state), (7, blood), (8, seg)]) }
        if vstart.length < (n + 1) * 4 { vstart = g.make(UInt32.self, n + 1); vused = g.make(UInt32.self, n + 1) }; let w = world; levels.at(Int32.self)[0] = 99; levels.at(Int32.self)[1] = -99
        g.batch { b in b.run("clear", n + 1, [vstart]); b.run("clear", n + 1, [vused]); b.constant(w, 0); b.go("binCount", segments, [(1, seg), (2, vstart), (3, levels)]) }; world.smin = levels.at(Int32.self)[0]; world.smax = levels.at(Int32.self)[1]
        let sum = addUp(vstart, n + 1); if vlist.length < sum * 8 { vlist = g.make(UInt64.self, sum * 5 / 4) }; entries = sum
        g.batch { b in b.constant(w, 0); b.go("binFill", segments, [(1, seg), (2, vstart), (3, vused), (4, vlist)]) }; lap("draw", &t)
    }
    private(set) var entries = 0

    /// Keeps the whole body on disk, or wakes it again.
    private var parts: [(MTLBuffer, Int)] { let K = Body.K * 4; return [(place, 16), (facing, 16), (state, 16), (blood, 16), (home, 8), (own, 4), (link, K), (rho, K), (load, K), (p, 4), (q, 4), (up, 4)] }
    func keep(_ path: String) { FileManager.default.createFile(atPath: path, contents: nil); let f = FileHandle(forWritingAtPath: path)!, c = chambers; var h = [Int64(count), Int64(c.all.count), Int64(ticks), Int64(alive), Int64(bitPattern: c.dice.s)], z = [life.time, c.base]; f.write(Data(bytes: &h, count: 40)); f.write(Data(bytes: &z, count: 8)); c.all.withUnsafeBytes { f.write(Data($0)) }
        f.write(Data(bytesNoCopy: room.contents(), count: c.all.count * MemoryLayout<Room>.stride, deallocator: .none)); f.write(Data(bytesNoCopy: stat.contents(), count: c.all.count * 16, deallocator: .none)); for (b, s) in parts { f.write(Data(bytesNoCopy: b.contents(), count: count * s, deallocator: .none)) }; try? f.close() }
    func wake(_ path: String) { guard let f = FileHandle(forReadingAtPath: path) else { fatalError("no body at \(path)") }; func get(_ n: Int, _ to: UnsafeMutableRawPointer) { let x = try! f.read(upToCount: n)!; x.withUnsafeBytes { memcpy(to, $0.baseAddress!, n) } }; var h = [Int64](repeating: 0, count: 5), z = [Float](repeating: 0, count: 2); get(40, &h); get(8, &z); let c = chambers, m = Int(h[1]); count = Int(h[0]); ticks = Int(h[2]); alive = Int(h[3]); c.dice.s = UInt64(bitPattern: h[4]); life.time = z[0]; c.base = z[1]; life.count = Int32(count)
        c.all = Array(repeating: Chamber(), count: m); c.all.withUnsafeMutableBytes { get(m * MemoryLayout<Chamber>.stride, $0.baseAddress!) }; get(m * MemoryLayout<Room>.stride, room.contents()); get(m * 16, stat.contents()); for (b, s) in parts { get(count * s, b.contents()) }; c.rouse(); roomField(0); whole(); try? f.close() }
}
