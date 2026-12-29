import Foundation
import Metal
import simd
typealias D3 = SIMD3<Double>

/// An apex: the head of an organ, itself a growing tip with a rim, organs, and a history of its own (`Law`).
struct Apex {
    var origin: D3, x: F3, y: F3, z: F3, unit: Double            // place; axes; size of the tip's own radius
    var time: Float, reach: Float, high: Float, well: Float      // own age in e-folds since its first organ; radius of the head in units
    var key: UInt64, fed: Float, burn: Float, cell: Float; var bend = SIMD8<Float>(repeating: 0)                                  // `fed`: how well the mother feeds it; `bend`: its outline is not round but follows the walls around it (harmonics 1...4)
}
/// What the shader needs of one patch; see Skin.metal.
struct Patch {
    var O = F4.zero, X = F4.zero, Y = F4.zero, Z = F4.zero, c = F4.zero, K = F4.zero, E = F4.zero, N = F4.zero, T = F4.zero, own = F4.zero, more = F4.zero, look = F4.zero, bendA = F4.zero, bendB = F4.zero, ownA = F4.zero, ownB = F4.zero
    var edge: UInt32 = 0, cols: UInt32 = 0, rows: UInt32 = 0, kind: UInt32 = 0, side: UInt32 = 0, shoulder: UInt32 = 0, cap: UInt32 = 0, vertex0: UInt32 = 0, tri0: UInt32 = 0, order: UInt32 = 0, fine: Float = 0, vigour: Float = 0, mother: UInt32 = .max, u0: UInt32 = 0, u1: UInt32 = 0, u2: UInt32 = 0
}
struct Edge { var a = F4.zero, b = F4.zero, c = F4.zero }        // one point on the border of a patch; see Skin.metal
struct View { var eye: D3, right: F3, up: F3, ahead: F3, focal: Float, aspect: Float, height: Float, lens: Float = 0, focus: Float = 1 }     // for how fine the skin must be

final class Body {
    static let margin: Float = 1.06, dome: Float = 1.15, high: Float = 0.30, well: Float = 0.52, cell: Float = 0.085             // the head reaches a little beyond its first organ
    static let pool = 256                                          // so many histories are computed; every tip lives one of them, with luck of its own
    private var known = [Law?](repeating: nil, count: Body.pool); private let lock = NSLock()
    func law(_ k: UInt64) -> Law { let i = Int(k % UInt64(Body.pool)); lock.lock(); if let l = known[i] { lock.unlock(); return l }; lock.unlock(); let l = Law(seed: UInt64(i + 1) &* 0x9E3779B97F4A7C15); _ = l.sap; lock.lock(); known[i] = known[i] ?? l; let r = known[i]!; lock.unlock(); return r }
    static func child(_ k: UInt64, _ i: Int) -> UInt64 { var h = k ^ (UInt64(i + 1) &* 0x9E3779B97F4A7C15); h ^= h >> 31; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 27; h = h &* 0x94D049BB133111EB; return (h ^ (h >> 31)) | 1 }

    static func lift(_ r: Float, _ a: Apex) -> Float { let u = min(r / a.reach, 1), w = min(1, 0.55 * a.reach), k = u * u; return a.reach * (a.high * (1 - k * (0.35 + 0.65 * k)) - a.well * (1 - k) * (1 - k)) + dome * w * exp(-(r * r) / (w * w)) }
    /// How much farther than the mean the outline reaches in direction `d`.
    static func outline(_ b: SIMD8<Float>, _ d: F2) -> Float { let c2 = d.x * d.x - d.y * d.y, s2 = 2 * d.x * d.y; return b[0] * d.x + b[1] * d.y + b[2] * c2 + b[3] * s2 + b[4] * (c2 * d.x - s2 * d.y) + b[5] * (s2 * d.x + c2 * d.y) + b[6] * (c2 * c2 - s2 * s2) + b[7] * 2 * c2 * s2 }
    static func on(_ a: Apex, _ q0: F2) -> D3 { let r = simd_length(q0), u = r / a.reach, q = r > 1e-6 ? q0 * (1 + outline(a.bend, q0 / r) * u * u * u) : q0; let v = a.x * q.x + a.y * q.y + a.z * lift(r, a); return a.origin + D3(v) * a.unit }

    /// An organ as it stands now: its patch on the mother's head, and its own head.
    struct Organ { var patch: Patch, head: Apex, size: Double, index: Int, age: Float }

    /// The outline of a cell with its corners rounded, seen from `m`: mean radius, and harmonics of how it departs from that (measured from direction `er`).
    static func around(_ c: Cell, _ m: F2, _ er: F2, _ room: Float) -> (Float, SIMD8<Float>) {
        var side: [(F2, Float)] = []; let n = c.points.count; for j in 0..<n { let p = c.points[j] - m, u = c.points[(j + 1) % n] - m - p, k = simd_length(u); if k > 1e-7 { let e = F2(u.y, -u.x) / k; side.append((e, max(simd_dot(e, p), room * 0.2 + 1e-7))) } }
        let steps = 40; var r = [Float](repeating: 0, count: steps), mean: Float = 0; for i in 0..<steps { let t = 2 * Float.pi * Float(i) / Float(steps), d = er * cos(t) + F2(-er.y, er.x) * sin(t); var s: Float = 0; for e in side { let q = max(simd_dot(d, e.0), 0) / e.1, q2 = q * q, q4 = q2 * q2; s += q4 * q4 }; r[i] = min(pow(max(s, 1e-20), -1 / 8), room * 3); mean += r[i] / Float(steps) }
        var b = SIMD8<Float>(repeating: 0); for i in 0..<steps { let t = 2 * Float.pi * Float(i) / Float(steps), v = (r[i] / max(mean, 1e-7) - 1) * 2 / Float(steps); for h in 1...4 { b[h * 2 - 2] += v * cos(Float(h) * t); b[h * 2 - 1] += v * sin(Float(h) * t) } }; return (max(mean, room * 0.5), b)
    }
    static func shape(_ a: Apex, _ born: Born, rank: Int, centre c: F2, room: Float, cell: Cell, key: UInt64, burn: Float, wealth: Float, from eye: D3) -> Organ {
        let r = simd_length(c), er = r > 1e-6 ? c / r : F2(1, 0); var s = key; func chance() -> Float { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Float(s >> 40) / Float(1 << 24) - 0.5 }; _ = chance(); let luck = chance(), luck2 = chance(), pace = 1 + 0.10 * chance(), x = (a.time - born.time) * pace       // no two live at quite the same pace
        let h = r * 0.01 + 1e-4, slope = (lift(min(r + h, a.reach), a) - lift(max(r - h, 0), a)) / (min(r + h, a.reach) - max(r - h, 0)), radial = a.x * er.x + a.y * er.y, side = a.y * er.x - a.x * er.y, n = simd_normalize(a.z - radial * slope), out = simd_normalize(radial + a.z * slope)
        let up = grow(0, 0.6, x), stout = mix(0.35 + 0.65 * min(wealth, 1.2), 1, grow(1.8, 2.8, x)), R = Float(Double(room) * a.unit), lean = 0.10 * luck, dir = simd_normalize(n + out * lean), outward = simd_normalize(simd_cross(side, dir))
        let tall = room * stout * mix(0.36, 0.30, grow(0.6, 2.6, x)) * max(up, 1e-3), (mean, bend) = around(cell, c, er, room), headOwn = min(mean, room * 2.2) * mix(0.80, 0.90, grow(0.6, 2.4, x)), head = Float(Double(headOwn) * a.unit), foot = on(a, c) + D3(dir) * (Double(tall) * a.unit)
        // her own head: how far it reaches, measured by her own tip, and so how old she is
        let unitOwn = Double(born.room) * exp(0.9) * 0.62 * exp(-Double(0.5 * (x - 0.9))) * Double(1 + 0.3 * luck2), reach = Float(Double(headOwn) / unitOwn), time = log(max(reach, 1e-6) / margin)
        let kid = Apex(origin: foot, x: outward, y: side, z: dir, unit: unitOwn * a.unit, time: time, reach: reach, high: mix(0.55, Body.high, grow(0.6, 2.8, x)) * up * stout, well: Body.well * grow(0.8, 2.8, x), key: key, fed: a.fed * (0.55 + 0.45 * min(burn, 1.2)), burn: burn * a.fed, cell: mix(a.cell * 0.8 * Float(1 / unitOwn), Body.cell, grow(0.2, 3.0, x)), bend: bend)
        var p = Patch(); p.O = F4(F3(a.origin - eye), Float(a.unit)); p.X = F4(a.x, a.reach); p.Y = F4(a.y, a.high); p.Z = F4(a.z, a.time); p.c = F4(c.x, c.y, er.x, er.y); p.K = F4(F3(foot - eye), head); p.E = F4(dir, grow(0, 0.22, x)); p.N = F4(outward, R); p.T = F4(side, x)
        p.own = F4(reach, kid.high, kid.well, time); p.more = F4(a.well, burn * a.fed, a.cell, a.fed); p.look.y = kid.cell; (p.bendA, p.bendB, p.ownA, p.ownB) = (a.bend.lowHalf, a.bend.highHalf, bend.lowHalf, bend.highHalf); p.order = UInt32(rank); p.vigour = luck + 0.5
        return Organ(patch: p, head: kid, size: Double(R) * 1.5, index: rank, age: x)
    }

    /// A ripe head on its own, with its living tip at the origin: the state every organ comes to, and so the start of every dive.
    static func root(_ key: UInt64, time t: Float) -> Apex { let r = margin * exp(t), high = Body.high, well = Body.well; return Apex(origin: D3(0, 0, -Double(r * (high - well))), x: F3(1, 0, 0), y: F3(0, 1, 0), z: F3(0, 0, 1), unit: 1, time: t, reach: r, high: high, well: well, key: key, fed: 1, burn: 1, cell: Body.cell) }
    static func tip(_ a: Apex) -> D3 { on(a, .zero) }
    func burn(_ l: Law, _ i: Int, _ t: Float) -> Float { mix(min(l.sap.at(l.sap.tip, 1, 0, t) / 3.6, 1.5), l.sap.at(l.sap.burn, l.sap.cells, i, t) / 0.95, grow(0.1, 0.8, t - l.organs[i].time)) }       // the newborn is still the tip's own flesh
    /// A young head has no dead of its own yet: it lives on what its mother burns there.
    static func lent(_ a: Apex, _ own: Float) -> Float { mix(max(own, a.burn / max(a.fed, 0.1) * 0.8), own, grow(0.6, 2.8, a.time)) }
    /// How well an organ has been able to build: the mean height of its walls, for their age (`Sap.stand`).
    static func wealth(_ l: Law, _ i: Int, _ t: Float) -> Float { let m = l.sap.around[i]; if m.isEmpty { return 0.7 }; var s: Float = 0; for w in m { s += l.sap.at(l.sap.tall, l.sap.walls, w, t) }; return s / Float(m.count) }
    /// Organ `i` of a head as it stands now, without building the skin.
    func organ(_ a: Apex, _ i: Int) -> Organ? { let l = law(a.key), cells = partition(l.organs, time: a.time, reach: a.reach, only: i); guard let c = cells.first else { return nil }; let (m, room) = Body.middle(c, l.organs[i], a.time, rank: i); return Body.shape(a, l.organs[i], rank: i, centre: m, room: room, cell: c, key: Body.child(a.key, i), burn: Body.lent(a, burn(l, i, a.time)), wealth: Body.wealth(l, i, a.time), from: .zero) }
    static func middle(_ c: Cell, _ b: Born, _ time: Float, rank: Int) -> (F2, Float) {
        var area: Float = 0, m = F2.zero; let n = c.points.count, o = c.points[0]; for j in 1..<(n - 1) { let u = c.points[j] - o, v = c.points[j + 1] - o, k = (u.x * v.y - u.y * v.x) / 2; area += k; m += (u + v) * (k / 3) }; m = area > 1e-12 ? o + m / area : o
        var room = Float.infinity; for j in 0..<n { let p = c.points[j], u = c.points[(j + 1) % n] - p, k = simd_length(u); if k > 1e-7 { room = min(room, abs(u.x * (m.y - p.y) - u.y * (m.x - p.x)) / k) } }; return (m, max(min(room, b.room * exp(time - b.time) * 1.15), 1e-5)) }

    struct Zip { var patch: Int, cell: Int, col: Int; var angle: Float }         // a point of a daughter's edge that lies on the crest
    struct Skin { var place, normal, flesh, glow, was, corner: MTLBuffer; var parts: [Range<Int>]; var vertices: Int, triangles: Int, patches: Int }
    let device: MTLDevice, queue: MTLCommandQueue; private let swell, face, pucker, knit: MTLComputePipelineState, moved, tissue: MTLTexture
    init(_ d: MTLDevice, shader: String, folds f: Folds) throws {
        device = d; queue = d.makeCommandQueue()!; let o = MTLCompileOptions(); o.languageVersion = .version3_2; let l = try d.makeLibrary(source: String(contentsOfFile: shader, encoding: .utf8), options: o); func k(_ n: String) throws -> MTLComputePipelineState { try d.makeComputePipelineState(function: l.makeFunction(name: n)!) }; (swell, pucker, face, knit) = (try k("swell"), try k("pucker"), try k("face"), try k("knit"))
        func texture<T>(_ w: Int, _ h: Int, _ n: Int, _ f: MTLPixelFormat, _ data: [T]) -> MTLTexture { let q = MTLTextureDescriptor(); q.textureType = .type2DArray; q.pixelFormat = f; q.width = w; q.height = h; q.arrayLength = n; q.usage = .shaderRead; q.storageMode = .shared; let t = d.makeTexture(descriptor: q)!; let s = MemoryLayout<T>.stride; data.withUnsafeBytes { p in for i in 0..<n { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: i, withBytes: p.baseAddress! + i * w * h * s, bytesPerRow: w * s, bytesPerImage: 0) } }; return t }
        moved = texture(Folds.nu, Folds.nv, Folds.kinds * Folds.stages, .rgba32Float, f.moved); tissue = texture(Folds.fu, Folds.fv, Folds.kinds, .rg32Float, f.tissue)
    }

    private struct Work { var apex: Apex; var mother: Int; var level: Int }                       // `mother`: number of the patch whose head this is, -1 for the root
    private struct Piece { var patches: [Patch] = [], keys: [UInt64] = [], edges: [Edge] = [], kids: [(Int, Apex, Double)] = [], crest: [(patch: Int, col: Int, angle: Float)] = [] }
    var now: [Patch] { old }; private var old: [Patch] = [], oldKeys: [UInt64: UInt32] = [:]          // the picture before: where each point of the skin was
    var tell = false, detail: Float = 1
    func forget() { old = []; oldKeys = [:] }
    private(set) var spent = (tree: 0.0, gpu: 0.0)

    /// Nothing may come loose. On each dying wall `held` spreads from the foot through all the flesh that is left; what it does not reach is absorbed. (The time of death is made so that nothing is left over; this catches what falls between the points of a coarse net.)
    private func hold(_ patches: [Patch], _ bump: UnsafeMutablePointer<Float>) {
        let dry = patches.indices.filter { patches[$0].kind != 1 && patches[$0].look.x > 0 }; nonisolated(unsafe) let bump = bump
        DispatchQueue.concurrentPerform(iterations: dry.count) { d in
            let p = patches[dry[d]], cols = Int(p.cols), rows = Int(p.side) + 1, n = cols * rows, b = bump + Int(p.vertex0); var open = false; for i in 0..<n where b[i] < -1e8 { open = true; break }; if !open { return }
            var held = [Bool](repeating: false, count: n), todo: [Int32] = []; todo.reserveCapacity(n); for i in (n - cols)..<n { if b[i] < -1e8 { b[i] = 0 }; held[i] = true; todo.append(Int32(i)) }
            func reach(_ r: Int, _ c: Int) { if r < 0 || r >= rows { return }; let i = r * cols + (c + cols) % cols; if !held[i] && b[i] > -1e8 { held[i] = true; todo.append(Int32(i)) } }
            while let i = todo.popLast() { let r = Int(i) / cols, c = Int(i) % cols; reach(r, c - 1); reach(r, c + 1); reach(r - 1, c); reach(r + 1, c); reach(r - 1, c - 1); reach(r + 1, c + 1) }        // along the edges of the net
            for i in 0..<n where !held[i] { b[i] = -1e9 }
        }
    }

    /// Makes the whole skin seen from `view`, about `step` pixels from point to point. All places are relative to the eye.
    func skin(root: Apex, view: View, step: Float, deepest: Int = 6, far: Float = 0.05) -> Skin {
        let t0 = Date()
        func pixels(_ p: D3, _ size: Double, ring: Double = 0) -> Float {                    // pixels per unit length there; less where the camera does not look. `ring`: it is not a body but a ring of this radius
            let v = F3(p - view.eye), d = max(simd_length(v), Float(size) * 0.5 + 1e-9), z = simd_dot(v, view.ahead), s = Float(size) * 1.5; let inside = z > -s && abs(simd_dot(v, view.right)) < max(z, 0) / view.focal * view.aspect + s && abs(simd_dot(v, view.up)) < max(z, 0) / view.focal + s
            let near = ring > 0 ? max(abs(d - Float(ring)) * 0.9, max(d, Float(ring)) * 0.2) : max(d - Float(size) * 0.6, d * 0.45), px = view.height * 0.5 * view.focal, blur = max(0, abs(d - view.focus) - Float(size)) * view.lens / (near * view.focus) * px       // what lies out of focus needs no finer net than its blur
            return px / near * (inside ? min(1, 1 / max(blur * 0.22, 1e-3)) : far) }
        func seen(_ p: D3, _ size: Double) -> Bool { let v = F3(p - view.eye), z = simd_dot(v, view.ahead), s = Float(size) * 1.5; return z > -s && abs(simd_dot(v, view.right)) < max(z, 0) / view.focal * view.aspect + s && abs(simd_dot(v, view.up)) < max(z, 0) / view.focal + s }
        var patches: [Patch] = [], keys: [UInt64] = [], edges: [Edge] = [], zips: [(ring: Int, points: [(patch: Int, col: Int, angle: Float)])] = [], layer = [Work(apex: root, mother: -1, level: 0)]
        while !layer.isEmpty {
            var pieces = [Piece](repeating: Piece(), count: layer.count); let work = layer
            pieces.withUnsafeMutableBufferPointer { out in nonisolated(unsafe) let out = out; DispatchQueue.concurrentPerform(iterations: work.count) { w in
                let a = work[w].apex, l = law(a.key), sap = l.sap, cells = partition(l.organs, time: a.time, reach: a.reach); var q = Piece(); q.patches.reserveCapacity(cells.count)
                // Size on screen of every cell first, so that both sides of an edge can be divided alike.
                var fine = [Int: Float](); var organs: [Int: Organ] = [:]; let ripe = grow(0, 1.2, a.time)
                for c in cells { if c.organ < 0 { var m = F2.zero; for p in c.points { m += p }; fine[-1] = pixels(Body.on(a, m / Float(c.points.count)), a.unit); continue }
                    let b = l.organs[c.organ], (m, room) = Body.middle(c, b, a.time, rank: c.organ); let o2 = Body.shape(a, b, rank: c.organ, centre: m, room: room, cell: c, key: Body.child(a.key, c.organ), burn: Body.lent(a, burn(l, c.organ, a.time)), wealth: Body.wealth(l, c.organ, a.time), from: view.eye); organs[c.organ] = o2; fine[c.organ] = pixels(Body.on(a, m), o2.size, ring: Double(o2.patch.N.w)) }; var wallFine: [Sap.Two: Float] = [:]        // so many points a wall needs; both sides must agree
                fine[-2] = pixels(a.origin, a.unit * Double(a.reach)) * 0.5
                // What the organs around a post, or on both sides of a wall, have in common: their size and what they have grown on.
                func size(_ i: Int) -> Float { let b = l.organs[i]; return b.room * exp(a.time - b.time) }; func risen(_ i: Int, _ j: Int) -> Float { if i < 0 || j < 0 { return 0.55 }; if let k = sap.wall[Sap.Two(i, j)] { return mix(0.55, sap.at(sap.tall, sap.walls, k, a.time), young([i, j])) }; return 0.55 }
                func mean(_ who: [Int], _ f: (Int) -> Float) -> Float { var s: Float = 0, n: Float = 0; for i in who where i >= 0 { s += f(i); n += 1 }; return n > 0 ? s / n : 0 }
                func young(_ who: [Int]) -> Float { var x = Float(9); for i in who { x = min(x, i >= 0 ? a.time - l.organs[i].time : 0) }; return grow(0.1, 0.5, x) }       // while organs still jostle for room the net is not yet settled
                for c in cells {
                    let px = fine[c.organ]!, n = c.points.count, first = q.edges.count; var crest: [(Int, Float)] = []; var gone: Float = 0, high: Float = 0
                    // the values at the posts of this cell
                    let posts: [(sap: Float, size: Float, grown: Float)] = (0..<n).map { j in let three = [c.organ, c.who[(j + n - 1) % n], c.who[j]]; var s: Float = 0; if three.min()! >= 0, let k = sap.knot[Sap.Three(three[0], three[1], three[2])] { s = 3.2 * sap.at(sap.post, sap.posts, k, a.time) * young(three) }; return (s, mean(three, size), three.contains(-1) ? 0 : (risen(three[0], three[1]) + risen(three[1], three[2]) + risen(three[0], three[2])) / 3) }        // at the tip there are no walls yet
                    for j in 0..<n { let p = c.points[j], r = c.points[(j + 1) % n], who = c.who[j], length = simd_length(r - p), len = length * Float(a.unit); let old = who >= 0 && c.organ >= 0 ? log(max(simd_length(p + r) / 2, 1e-3)) : 0; var f = max(px, who == -2 ? fine[-2]! : fine[who] ?? px); if c.organ >= 0 && who >= 0 { let k = Sap.Two(c.organ, who); if let v = wallFine[k] { f = v } else { let H = (size(c.organ) + size(who)) * 0.5 * 1.3 * grow(0.2, 2.2, old), mid = Body.on(a, (p + r) / 2) + D3(a.z) * (Double(H) * 0.5 * a.unit); f = pixels(mid, Double(max(length, H)) * 0.7 * a.unit); wallFine[k] = f }; high = max(high, f) }; let wave = 1 + 1.3 * grow(0.8, 3.2, old); let want = len * f / step * wave, m = want.isFinite ? max(1, Int(min(420, want).rounded(.up))) : 1
                        let mine = c.organ < who || who < 0, A = mine ? p : r, B = mine ? r : p, way = (B - A) / max(length, 1e-9); var luck: Float = 0, kind = 1, flow: Float = 0
                        if c.organ >= 0 && who >= 0 { luck = Sap.chance(min(c.organ, who), max(c.organ, who)); kind = 1 + Int((Sap.chance(max(c.organ, who) + 991, min(c.organ, who) + Int(a.key % 4096)) + 0.5) * Float(Folds.kinds)) % Folds.kinds; if let k = sap.wall[Sap.Two(c.organ, who)] { luck = sap.luck[k]; flow = min(sap.at(sap.stream, sap.walls, k, a.time) / 3.2, 3) * young([c.organ, who]) }; gone = max(gone, Sap.dead(old + 0.12, luck)) }
                        let here = posts[j], there = posts[(j + 1) % n], P = mine ? here : there, Q = mine ? there : here, own = (size: mean([c.organ, who], size), grown: min(c.organ, who) == -1 ? 0 : risen(c.organ, who))
                        // the same points from both sides: always measured from the same end
                        for k in 0..<m { let u = Float(mine ? k : m - k) / Float(m), hump = 4 * u * (1 - u); var v = A + (B - A) * u; if u == 1 { v = B }; if who == -2 { v = v / simd_length(v) * a.reach }; if who == -2 || c.who[(j + n - 1) % n] == -2 && k == 0 { crest.append((q.edges.count - first, atan2(v.y, v.x))); if k == 0 { v = v / simd_length(v) * a.reach } }
                            let size = mix(mix(P.size, Q.size, u), own.size, hump * 0.5), g = mix(mix(P.grown, Q.grown, u), own.grown, hump * 0.7), s = mix(mix(P.sap, Q.sap, u), flow, hump) * a.fed * ripe
                            q.edges.append(Edge(a: F4(v.x, v.y, 0, u), b: F4(way.x, way.y, length, max(size, 1e-6)), c: F4(s, g, luck, Float(kind) * (mine ? 1 : -1)))) } }
                    let cols = q.edges.count - first; var p: Patch, spare: Float = 1
                    if c.organ < 0 { p = Patch(); p.O = F4(F3(a.origin - view.eye), Float(a.unit)); p.X = F4(a.x, a.reach); p.Y = F4(a.y, a.high); p.Z = F4(a.z, a.time); (p.bendA, p.bendB) = (a.bend.lowHalf, a.bend.highHalf); p.E.w = 1; p.kind = 1; p.more = F4(a.well, mix(a.burn, min(sap.at(sap.tip, 1, 0, a.time) / 3.6, 1.5) * a.fed, grow(0.3, 3, a.time)), a.cell, a.fed); p.rows = UInt32(max(3, min(300, Int(Float(a.unit) * px / step * 1.1)))) + 1 }
                    else { let o = organs[c.organ]!; p = o.patch; let R = p.N.w, scale = px / step, age = log(max(simd_length(F2(p.c.x, p.c.y)), 1e-3)), size = l.organs[c.organ].room * exp(a.time - l.organs[c.organ].time) * Float(a.unit); let tall = size * (0.04 + 1.6 * grow(0.2, 2.2, age)); p.side = UInt32(max(1, min(420, Int(tall * (high > 0 ? high : px) / step * 1.25)))); p.shoulder = UInt32(max(2, min(300, Int(R * 0.8 * scale)))); p.look.x = gone
                        let wide = Float(o.head.unit) * o.head.reach, whole = pixels(o.head.origin, Double(wide)); let divided = o.head.time > 0 && work[w].level < deepest && wide * whole > (seen(o.head.origin, Double(wide)) ? 7 : 25 * far * 20)
                        p.cap = divided ? 0 : UInt32(max(1, min(300, Int(p.K.w * scale * 1.1)))); let most: Float = 500_000 * detail, all = Float(cols) * Float(p.side + p.shoulder + p.cap); if all > most { let k = most / all; spare = k; p.side = max(1, UInt32(Float(p.side) * k)); p.shoulder = max(2, UInt32(Float(p.shoulder) * k)); if !divided { p.cap = max(1, UInt32(Float(p.cap) * k)) } }        // no organ needs more points than the picture has room for
                        p.rows = p.side + p.shoulder + p.cap + 1; if divided { q.kids.append((q.patches.count, o.head, 0)) } }
                    p.mother = oldKeys[a.key] ?? .max; p.fine = px / step * spare; p.edge = UInt32(first); p.cols = UInt32(cols); for z in crest { q.crest.append((q.patches.count, z.0, z.1)) }; q.patches.append(p); q.keys.append(c.organ < 0 ? a.key ^ 0xA5A5A5A5 : Body.child(a.key, c.organ))
                }
                out[w] = q } }
            var next: [Work] = []
            for (w, q) in pieces.enumerated() { let p0 = patches.count, e0 = UInt32(edges.count); for var p in q.patches { p.edge += e0; patches.append(p) }; edges += q.edges; keys += q.keys; for k in q.kids { next.append(Work(apex: k.1, mother: p0 + k.0, level: work[w].level + 1)) }
                if work[w].mother >= 0 { zips.append((work[w].mother, q.crest.map { (patch: $0.patch + p0, col: $0.col, angle: $0.angle) })) } }
            if tell { let t = pieces.reduce(0) { $0 + $1.patches.reduce(0) { $0 + Int($1.cols * ($1.rows - 1)) * 2 } }, n = pieces.reduce(0) { $0 + $1.patches.count }; let small = pieces.reduce(0) { $0 + $1.patches.reduce(0) { $0 + ($1.rows <= 9 ? Int($1.cols * ($1.rows - 1)) * 2 : 0) } }; print("level", layer[0].level, "heads", layer.count, "patches", n, "triangles", t, "of least patches", small) }
            layer = next
        }
        // The skin spans a million scales; the ray tracer finds its way faster if it is sorted into shells around the point looked at. It stays one net: all share the same points.
        func shell(_ p: Patch) -> Int { let v = F3(p.kind == 1 ? p.O.x : p.K.x, p.kind == 1 ? p.O.y : p.K.y, p.kind == 1 ? p.O.z : p.K.z) - view.ahead * view.focus, d = simd_length(v) / view.focus, k = min(max(Int((log2(d) + 3).rounded(.up)), 0), 11); return k * 8 + (v.x > 0 ? 1 : 0) + (v.y > 0 ? 2 : 0) + (v.z > 0 ? 4 : 0) }
        let shells = patches.map(shell); var order = [UInt32](repeating: 0, count: 97); for s in shells { order[s + 1] += 1 }; for i in 1..<97 { order[i] += order[i - 1] }
        var moved = [Int](repeating: 0, count: patches.count), sorted = patches; for i in patches.indices { moved[i] = Int(order[shells[i]]); order[shells[i]] += 1; sorted[moved[i]] = patches[i] }; patches = sorted; var k2 = keys; for i in keys.indices { k2[moved[i]] = keys[i] }; keys = k2; for i in patches.indices { patches[i].order = oldKeys[keys[i]] ?? .max }; let shellOf = shells.enumerated().reduce(into: [Int](repeating: 0, count: shells.count)) { $0[moved[$1.offset]] = $1.element }
        zips = zips.map { z in (moved[z.ring], z.points.map { (moved[$0.patch], $0.col, $0.angle) }) }; zips.sort { shellOf[$0.ring] < shellOf[$1.ring] }
        // Numbers for every point and triangle; then the seams between a flank and the daughters on its crest.
        var v0 = 0, t = 0; for i in patches.indices { patches[i].vertex0 = UInt32(v0); patches[i].tri0 = UInt32(t); v0 += Int(patches[i].cols * patches[i].rows); t += Int(patches[i].cols * (patches[i].rows - 1)) * 2 }
        var seam: [UInt32] = [], parts: [Range<Int>] = []; do { var a = 0; for i in patches.indices where i > 0 && shellOf[i] != shellOf[i - 1] { parts.append(a..<Int(patches[i].tri0)); a = Int(patches[i].tri0) }; parts.append(a..<t) }; var last = -1, from = 0
        for z in zips { if shellOf[z.ring] != last { let now = seam.count / 3; if now > from { parts.append(t + from..<t + now) }; from = now; last = shellOf[z.ring] }; let m = patches[z.ring], base = m.vertex0 + (m.rows - 1) * m.cols, er = F2(m.c.z, m.c.w); var A: [(Float, UInt32)] = []; for c in 0..<m.cols { let e4 = edges[Int(m.edge + c)].a, d = F2(e4.x, e4.y) - F2(m.c.x, m.c.y); A.append((atan2(d.y * er.x - d.x * er.y, d.x * er.x + d.y * er.y), base + c)) }; A.sort { $0.0 < $1.0 }
            var B = z.points.map { ($0.angle, patches[$0.patch].vertex0 + UInt32($0.col)) }; B.sort { $0.0 < $1.0 }; if A.count < 2 || B.count < 2 { continue }
            var i = 0, j = 0; while i < A.count || j < B.count { let ax = A[(i + 1) % A.count].0 + (i + 1 >= A.count ? 2 * .pi : 0), bx = B[(j + 1) % B.count].0 + (j + 1 >= B.count ? 2 * .pi : 0); let a = A[i % A.count].1, b = B[j % B.count].1
                if j >= B.count || (i < A.count && ax <= bx) { seam += [a, A[(i + 1) % A.count].1, b]; i += 1 } else { seam += [a, B[(j + 1) % B.count].1, b]; j += 1 } } }
        if seam.count / 3 > from { parts.append(t + from..<t + seam.count / 3) }; parts = parts.flatMap { q in stride(from: q.lowerBound, to: q.upperBound, by: 3_000_000).map { $0..<min($0 + 3_000_000, q.upperBound) } }; let tris = t + seam.count / 3; spent.tree = Date().timeIntervalSince(t0); let t1 = Date()
        func make(_ n: Int) -> MTLBuffer { device.makeBuffer(length: max(n, 16), options: .storageModePrivate)! }
        let s = Skin(place: make(v0 * 12), normal: make(v0 * 12), flesh: make(v0 * 16), glow: make(v0 * 16), was: make(v0 * 16), corner: device.makeBuffer(length: tris * 12, options: .storageModeShared)!, parts: parts, vertices: v0, triangles: tris, patches: patches.count)
        seam.withUnsafeBytes { if $0.count > 0 { (s.corner.contents() + t * 12).copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        let ob = device.buffer(old.isEmpty ? [Patch()] : old), pb = device.buffer(patches), eb = device.buffer(edges); struct Job { var patches: UInt32, vertices: UInt32, triangles: UInt32, zips: UInt32, time: Float = 0, detail: Float = 0, u1: Float = 0, u2: Float = 0 }; var job = Job(patches: UInt32(patches.count), vertices: UInt32(v0), triangles: UInt32(t), zips: 0, time: root.time.truncatingRemainder(dividingBy: 0.6931472 * 4))
        var c = queue.makeCommandBuffer()!; func done() { Light.wait(c) }; func pass(_ k: MTLComputePipelineState, _ b: [Int: MTLBuffer], _ n: Int) { var from = 0; while from < n { let m = min(n - from, 4_000_000); job.zips = UInt32(from); let e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(k); e.setTexture(self.moved, index: 0); e.setTexture(self.tissue, index: 1); e.setBuffer(pb, offset: 0, index: 0); e.setBuffer(eb, offset: 0, index: 1); e.setBytes(&job, length: MemoryLayout<Job>.stride, index: 2); for (i, x) in b { e.setBuffer(x, offset: 0, index: i) }; e.dispatchThreads(MTLSize(width: m, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)); e.endEncoding(); from += m; Light.wait(c); c = queue.makeCommandBuffer()! } }
        let bump = device.makeBuffer(length: max(v0 * 4, 16), options: .storageModeShared)!; pass(swell, [3: s.place, 4: s.flesh, 5: s.glow, 6: bump, 7: ob, 8: s.was, 9: s.normal], v0); done(); hold(patches, bump.contents().bindMemory(to: Float.self, capacity: v0)); c = queue.makeCommandBuffer()!; pass(face, [3: s.place, 4: s.normal], v0); pass(pucker, [3: s.place, 4: s.normal, 6: bump, 8: s.was], v0); pass(face, [3: s.place, 4: s.normal], v0); pass(knit, [3: s.corner, 6: bump], t); done(); spent.gpu = Date().timeIntervalSince(t1); old = patches; oldKeys = Dictionary(minimumCapacity: keys.count); for (i, k) in keys.enumerated() { oldKeys[k] = UInt32(i) }; return s
    }
}
