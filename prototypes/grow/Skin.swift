import Metal
import simd
import Foundation

/// One closed sheet of living cells, see Skin.metal. The GPU moves the cells and carries the signals; the CPU re-links them when they divide.
struct Rules {
    var cells: UInt32 = 0, sides: UInt32 = 0, table: UInt32 = 1 << 12, step: UInt32 = 0
    var spring: Float = 0.16, bend: Float = 0.42, damp: Float = 0.9, push: Float = 0.35, reachR: Float = 1.75, top: Float = 0.2
    var liftRim: Float = 0.03, curveRim: Float = 1.2, curveFloor: Float = -0.05, curveOuter: Float = 0.0, press: Float = 0.0
    var starveAge: Float = 6000, hLoss: Float = 6, mSpread: Float = 0.8, mLoss: Float = 0.08
    var gApex: Float = 0.002, gFloor: Float = 0.0004, gRim: Float = 0.0012, gWall: Float = 0.006, gBase: Float = 0.00002
    var squeeze: Float = 0.82, slack: Float = 1.18
    var threshold: Float = 10, across: Float = 0.6
    var feed: Float = 0.1, spend: Float = 0.015, flow: Float = 0.6, starve: Float = 60, wither: Float = 4.6, heal: Float = 0.01
    var wide: Float = 200, fade: Float = 0.3
    var t0: Float = 0.01, t1: Float = 40, t2: Float = 0.9, t3: Float = 1.5, hold: Float = 0.01, crowd: Float = 1.6, lift0: Float = 2.6, calm: Float = 12
    static let names: [String: WritableKeyPath<Rules, Float>] = ["spring": \.spring, "bend": \.bend, "damp": \.damp, "push": \.push, "reachR": \.reachR, "top": \.top, "liftRim": \.liftRim, "curveRim": \.curveRim, "curveFloor": \.curveFloor, "curveOuter": \.curveOuter, "press": \.press, "windowAge": \.starveAge, "windowEdge": \.hLoss, "mSpread": \.mSpread, "mLoss": \.mLoss, "gApex": \.gApex, "gFloor": \.gFloor, "gRim": \.gRim, "gWall": \.gWall, "gBase": \.gBase, "squeeze": \.squeeze, "slack": \.slack, "windowGap": \.threshold, "across": \.across, "feed": \.feed, "spend": \.spend, "flow": \.flow, "starve": \.starve, "windowSize": \.wither, "heal": \.heal, "wide": \.wide, "fade": \.fade, "t0": \.t0, "t1": \.t1, "t2": \.t2, "t3": \.t3, "hold": \.hold, "crowd": \.crowd, "voice": \.lift0, "calm": \.calm]
}
struct Organ { var zone: Float = 0, rim: Float = 2, rimRate: Float = 0, vigour: Float = 1, gen: UInt32 = 0, parent: UInt32 = 0, links: UInt32 = 0, press: Float = 0, band: Float = 0, wall: Float = 0, grown: Float = 1, unused2: Float = 0 }
struct Birth { var organ: Int, parent: Int, step: Int, apex: Int, turn: Float }       // turn: angle from the sister born before, in degrees

final class Skin {
    static let rim: UInt32 = 1, outer: UInt32 = 2, apex: UInt32 = 4, none: UInt32 = 0xffffffff
    let device: MTLDevice, queue: MTLCommandQueue, room: Int
    var rules = Rules(), organs: [Organ] = [], births: [Birth] = [], zoneMin: Float = 7, zoneMax: Float = 18, zoneShare: Float = 0.55, budSize = [2, 2, 2, 2], deepest = 3, cup: [Float] = [0.8, 0.62], cupTo: [Float] = [20, 12], veil: [Float] = [1, 1.3], draw: [Float] = [0, 0], rimMost: Float = 0.01, pace: Float = 0.8, zoneStep: Float = 0.35, firstVoice: Float = 0, swell: Float = 2500, heartGrows = false, behind: Float = 9, keepAway: [Float] = [13, 11], fading: Float = 3, sizes: [Float] = [1e4, 60, 24, 10]
    private(set) var sisters: [Int: [[Int]]] = [:], windows: [Int: [UInt32]] = [:], children: [Int] = []
    var cells = 0, sides = 0, step = 0
    var x, xo, v, nrm, lap, sig, so, body: MTLBuffer, flag, organ, first, corner, twin, head, link, organBuffer, rimAt, lists, splits, flips, buds, thick, chem, chemo, way, wayo, vein: MTLBuffer
    let softenEdge, tightenEdge, clear, fill, bend, move, signal, carry, divide, flip, clothe, sew, cut: MTLComputePipelineState
    private(set) var gpu = 0.0, cpu = 0.0
    static let organRoom = 65536

    init(device: MTLDevice, queue: MTLCommandQueue, room: Int) throws {
        self.device = device; self.queue = queue; self.room = room
        let o = MTLCompileOptions(); o.languageVersion = .version3_2; let l = try device.makeLibrary(source: String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Skin.metal"), encoding: .utf8), options: o)
        func k(_ n: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: l.makeFunction(name: n)!) }
        softenEdge = try k("soften"); tightenEdge = try k("tighten"); cut = try k("refine"); carry = try k("carryPass"); (clear, fill, bend, move, signal) = (try k("clearTable"), try k("fillTable"), try k("bendPass"), try k("movePass"), try k("signalPass")); (divide, flip, clothe, sew) = (try k("divideMarks"), try k("flipMarks"), try k("clothe"), try k("sew"))
        func b(_ n: Int) -> MTLBuffer { device.makeBuffer(length: max(n, 16), options: .storageModeShared)! }
        x = b(room * 16); xo = b(room * 16); v = b(room * 16); nrm = b(room * 16); lap = b(room * 16); sig = b(room * 16); so = b(room * 16); body = b(room * 16); flag = b(room * 4); organ = b(room * 4); first = b(room * 4); corner = b(room * 24); twin = b(room * 24); link = b(room * 4); head = b(4 << 23)
        organBuffer = b(Skin.organRoom * 48); rimAt = b(Skin.organRoom * 8); lists = b(16); splits = b(4 << 20); flips = b(4 << 22); buds = b(8 << 18); thick = b(4 << 18); chem = b(room * 16); chemo = b(room * 16); way = b(room * 4); wayo = b(room * 4); vein = b(room * 8)
        seed()
    }
    // --- the links
    @inline(__always) private func nxt(_ h: Int) -> Int { h % 3 == 2 ? h - 2 : h + 1 }
    @inline(__always) private func prv(_ h: Int) -> Int { h % 3 == 0 ? h + 2 : h - 1 }
    var X: UnsafeMutablePointer<SIMD4<Float>> { x.contents().assumingMemoryBound(to: SIMD4<Float>.self) }
    var V: UnsafeMutablePointer<SIMD4<Float>> { v.contents().assumingMemoryBound(to: SIMD4<Float>.self) }
    var S: UnsafeMutablePointer<SIMD4<Float>> { sig.contents().assumingMemoryBound(to: SIMD4<Float>.self) }
    var B: UnsafeMutablePointer<SIMD4<Float>> { body.contents().assumingMemoryBound(to: SIMD4<Float>.self) }
    var Ch: UnsafeMutablePointer<SIMD4<Float>> { chem.contents().assumingMemoryBound(to: SIMD4<Float>.self) }
    var Ve: UnsafeMutablePointer<SIMD2<Float>> { vein.contents().assumingMemoryBound(to: SIMD2<Float>.self) }
    var Wa: UnsafeMutablePointer<UInt32> { wayo.contents().assumingMemoryBound(to: UInt32.self) }
    var Nm: UnsafeMutablePointer<SIMD4<Float>> { nrm.contents().assumingMemoryBound(to: SIMD4<Float>.self) }
    var flags: UnsafeMutablePointer<UInt32> { flag.contents().assumingMemoryBound(to: UInt32.self) }
    var org: UnsafeMutablePointer<UInt32> { organ.contents().assumingMemoryBound(to: UInt32.self) }
    var he: UnsafeMutablePointer<UInt32> { first.contents().assumingMemoryBound(to: UInt32.self) }
    var co: UnsafeMutablePointer<UInt32> { corner.contents().assumingMemoryBound(to: UInt32.self) }
    var tw: UnsafeMutablePointer<UInt32> { twin.contents().assumingMemoryBound(to: UInt32.self) }

    func ring(_ i: Int) -> [Int] { var r: [Int] = []; let tw = tw, co = co, h0 = Int(he[i]); var h = h0; repeat { r.append(Int(co[nxt(h)])); h = Int(tw[prv(h)]) } while h != h0 && r.count < 64; return r }

    private func seed() {
        let g: Float = (1 + 5.0.squareRoot().f) / 2; var p: [SIMD3<Float>] = [[-1, g, 0], [1, g, 0], [-1, -g, 0], [1, -g, 0], [0, -1, g], [0, 1, g], [0, -1, -g], [0, 1, -g], [g, 0, -1], [g, 0, 1], [-g, 0, -1], [-g, 0, 1]].map { SIMD3($0[0], $0[1], $0[2]) }
        var t: [[Int]] = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
        for _ in 0..<1 { var mid: [Int: Int] = [:], n: [[Int]] = []; func m(_ a: Int, _ b: Int) -> Int { let k = min(a, b) * 100000 + max(a, b); if let q = mid[k] { return q }; p.append((p[a] + p[b]) / 2); mid[k] = p.count - 1; return p.count - 1 }; for q in t { let a = m(q[0], q[1]), b = m(q[1], q[2]), c = m(q[2], q[0]); n += [[q[0], a, c], [q[1], b, a], [q[2], c, b], [a, b, c]] }; t = n }
        p = p.map { simd_normalize($0) * 1.9 }; cells = p.count; sides = t.count * 3; var at: [Int: Int] = [:]
        for (i, q) in t.enumerated() { for k in 0..<3 { co[3 * i + k] = UInt32(q[k]); at[q[k] * 100000 + q[(k + 1) % 3]] = 3 * i + k; he[q[k]] = UInt32(3 * i + k) } }
        for (i, q) in t.enumerated() { for k in 0..<3 { tw[3 * i + k] = UInt32(at[q[(k + 1) % 3] * 100000 + q[k]]!) } }
        var s: UInt64 = 7; func r() -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(s >> 40) / Float(1 << 24) }
        for i in 0..<cells { X[i] = SIMD4(p[i] + SIMD3(r(), r(), r()) * 0.05, 0); V[i] = .zero; S[i] = SIMD4(0, 0, 50, 1); B[i] = SIMD4(r(), 0, 1, 0); flags[i] = Skin.outer; org[i] = 0; Ch[i] = SIMD4(1000, 0, 1000, 1); Ve[i] = SIMD2(1, 1); Wa[i] = Skin.none }
        let top = (0..<cells).max { X[$0].y < X[$1].y }!; organs = [Organ()]; children = [0]
        mark(top, organ: 0, rings: 3)
    }
    /// Lays out an organ around one cell: its floor, its rim, and the first ring of its outer side.
    private func mark(_ a: Int, organ o: Int, rings: Int) {
        var depth = [a: 0], wave = [a]; for d in 1...(rings + 1) { var n: [Int] = []; for i in wave { for j in ring(i) where depth[j] == nil { depth[j] = d; n.append(j) } }; wave = n }
        for (i, d) in depth { org[i] = UInt32(o); flags[i] = (d < rings ? 0 : d == rings ? Skin.rim : Skin.outer) | (d == 0 ? Skin.apex : 0); S[i].z = Float(d); S[i].y = d == rings ? 1 : 0 }
    }
    private func split(_ h0: Int) {
        guard cells < room, sides + 6 <= room * 6 else { return }; let co = co, tw = tw, he = he
        let h1 = nxt(h0), h2 = prv(h0), t0 = Int(tw[h0]), t1 = nxt(t0), t2 = prv(t0), a = Int(co[h0]), b = Int(co[h1]), c = Int(co[h2]), d = Int(co[t2]), m = cells; cells += 1; let n0 = sides, n1 = n0 + 1, n2 = n0 + 2, k0 = n0 + 3, k1 = n0 + 4, k2 = n0 + 5; sides += 6
        co[n0] = UInt32(m); co[n1] = UInt32(b); co[n2] = UInt32(c); co[k0] = UInt32(b); co[k1] = UInt32(m); co[k2] = UInt32(d)
        let A = tw[h1], D = tw[t2]; tw[n1] = A; tw[Int(A)] = UInt32(n1); tw[k2] = D; tw[Int(D)] = UInt32(k2); tw[n2] = UInt32(h1); tw[h1] = UInt32(n2); tw[k1] = UInt32(t2); tw[t2] = UInt32(k1); tw[n0] = UInt32(k0); tw[k0] = UInt32(n0); co[h1] = UInt32(m); co[t0] = UInt32(m); he[m] = UInt32(n0); he[b] = UInt32(n1); _ = h2; _ = t1
        X[m] = (X[a] + X[b]) / 2; V[m] = (V[a] + V[b]) / 2; S[m] = (S[a] + S[b]) / 2; B[m] = SIMD4(0, 0, B[a].z, B[a].w); B[a].y *= 0.5; Ch[m] = (Ch[a] + Ch[b]) / 2; Ve[m] = (Ve[a] + Ve[b]) / 2; if Wa[a] == UInt32(b) { Wa[a] = UInt32(m); Wa[m] = UInt32(b); Ve[m].x = max(Ve[a].x, 1); Ch[m].w = Ch[a].w } else if Wa[b] == UInt32(a) { Wa[b] = UInt32(m); Wa[m] = UInt32(a); Ve[m].x = max(Ve[b].x, 1); Ch[m].w = Ch[b].w } else { Wa[m] = UInt32(a); Ve[m].x = 1; Ch[m].w = 1 }
        let fa = flags[a] & 3, fb = flags[b] & 3, oa = org[a], ob = org[b]; let from: Int
        if fa == Skin.rim && fb == Skin.rim && oa == ob { from = a } else if fa == Skin.rim { from = b } else if fb == Skin.rim { from = a } else { from = a }
        flags[m] = (flags[from] & ~(Skin.apex | 8)); org[m] = org[from]
        if fa == Skin.rim && fb == Skin.rim && oa != ob { flags[m] = Skin.outer; org[m] = oa }
    }
    @discardableResult private func turnLink(_ h0: Int) -> Bool {
        let co = co, tw = tw, he = he; let h1 = nxt(h0), h2 = prv(h0), t0 = Int(tw[h0]), t1 = nxt(t0), t2 = prv(t0), a = Int(co[h0]), b = Int(co[h1]), c = Int(co[h2]), d = Int(co[t2]); if c == d { return false }
        var n = 0, s = Int(he[a]), h = s; repeat { n += 1; h = Int(tw[prv(h)]) } while h != s; if n < 5 { return false }; n = 0; s = Int(he[b]); h = s; repeat { n += 1; h = Int(tw[prv(h)]) } while h != s; if n < 5 { return false }
        n = 0; s = Int(he[c]); h = s; repeat { if Int(co[nxt(h)]) == d { return false }; n += 1; h = Int(tw[prv(h)]) } while h != s; if n > 9 { return false }; n = 0; s = Int(he[d]); h = s; repeat { n += 1; h = Int(tw[prv(h)]) } while h != s; if n > 9 { return false }
        let A = tw[h1], C = tw[t1]; co[h1] = UInt32(d); co[t1] = UInt32(c)
        tw[h0] = C; tw[Int(C)] = UInt32(h0); tw[t0] = A; tw[Int(A)] = UInt32(t0); tw[h1] = UInt32(t1); tw[t1] = UInt32(h1)
        he[a] = UInt32(h0); he[b] = UInt32(t0); he[c] = UInt32(h2); he[d] = UInt32(t2); return true
    }
    /// The rim is a line one cell wide: a rim cell that does not part inside from outside goes over to the side it lies on.
    private func thin(_ i: Int) {
        guard flags[i] & 3 == Skin.rim else { return }; let r = ring(i); var runs = 0, side = Skin.none, to = 0; for k in 0..<r.count { let a = flags[r[k]] & 3 == Skin.rim, b = flags[r[(k + 1) % r.count]] & 3 == Skin.rim; if a && !b { runs += 1 }; if !a { side = flags[r[k]] & 3; to = r[k] } }
        if runs == 1 && side != Skin.none { flags[i] = side; org[i] = org[to] }
    }
    /// Every link must have its other side, and every cell a ring that closes. Returns the number of faults, and cells - links + triangles (2 for one closed ball).
    func check() -> (faults: Int, euler: Int) { var bad = 0; for h in 0..<sides { let t = Int(tw[h]); if Int(tw[t]) != h || co[t] != co[nxt(h)] || co[nxt(t)] != co[h] { bad += 1 } }; for i in 0..<cells { if Int(co[Int(he[i])]) != i { bad += 1 }; if ring(i).count >= 64 { bad += 1 } }; return (bad, cells - sides / 2 + sides / 3) }

    // --- time
    private func run(_ body: (MTLComputeCommandEncoder) -> Void) { let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; body(e); e.endEncoding(); c.commit(); c.waitUntilCompleted(); if let q = c.error { fatalError("\(q)") }; gpu += c.gpuEndTime - c.gpuStartTime }
    private func go(_ e: MTLComputeCommandEncoder, _ p: MTLComputePipelineState, _ b: [MTLBuffer], _ n: Int, from: Int = 1) { e.setComputePipelineState(p); for (i, q) in b.enumerated() { e.setBuffer(q, offset: 0, index: i + from) }; e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(256, p.maxTotalThreadsPerThreadgroup), height: 1, depth: 1)) }
    func advance(_ steps: Int) {
        var left = steps
        while left > 0 { let n = min(left, 4); left -= n; tick(n); if cells > settled * 5 / 4 + 2000 { settle() } }
    }
    /// Milliseconds each pass takes, one by one.
    func profile() { organs.withUnsafeBytes { organBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }; var t = 1 << 12; while t < cells * 2 && t < 1 << 23 { t <<= 1 }; rules.table = UInt32(t)
        func one(_ name: String, _ p: MTLComputePipelineState, _ b: [MTLBuffer], _ n: Int, from: Int = 1) { let g = gpu; for _ in 0..<5 { run { e in e.setBytes(&rules, length: MemoryLayout<Rules>.stride, index: 0); go(e, p, b, n, from: from) } }; print("   ", name, String(format: "%.3f", (gpu - g) / 5 * 1000)) }
        run { e in go(e, clear, [head], t, from: 0); e.setBytes(&rules, length: MemoryLayout<Rules>.stride, index: 0); go(e, fill, [x, head, link, first], cells) }
        one("move", move, [x, corner, twin, first, nrm, lap, v, xo, head, link, sig, flag, body, organ, organBuffer], cells); one("bend", bend, [x, corner, twin, first, nrm, lap, sig, flag, organ, organBuffer], cells); one("signal", signal, [x, corner, twin, first, sig, so, flag, organ, body, lap, organBuffer], cells); one("carry", carry, [x, corner, twin, first, chem, chemo, way, wayo, vein, sig, body, flag, v], cells); one("clear", clear, [head], t, from: 0); one("fill", fill, [x, head, link, first], cells); one("flip", flip, [x, corner, twin, flag, lists, flips], sides) }
    private func tick(_ n: Int) {
        if organs.count < Skin.organRoom { organs.withUnsafeBytes { organBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        memset(rimAt.contents(), 0, organs.count * 8); memset(lists.contents(), 0, 16)
        rules.cells = UInt32(cells); rules.sides = UInt32(sides); var t = 1 << 12; while t < cells * 2 && t < 1 << 23 { t <<= 1 }; rules.table = UInt32(t)
        run { e in
            for k in 0..<n { rules.step = UInt32(step + k); e.setBytes(&rules, length: MemoryLayout<Rules>.stride, index: 0); go(e, clear, [head], t, from: 0); e.setBytes(&rules, length: MemoryLayout<Rules>.stride, index: 0)
                go(e, fill, [x, head, link, first], cells); go(e, bend, [x, corner, twin, first, nrm, lap, sig, flag, organ, organBuffer], cells); go(e, move, [x, corner, twin, first, nrm, lap, v, xo, head, link, sig, flag, body, organ, organBuffer], cells); swap(&x, &xo)
                go(e, signal, [x, corner, twin, first, sig, so, flag, organ, body, lap, organBuffer, vein], cells); swap(&sig, &so)
                go(e, carry, [x, corner, twin, first, chem, chemo, way, wayo, vein, sig, body, flag, v], cells); swap(&chem, &chemo); swap(&way, &wayo) }
            go(e, divide, [x, corner, twin, first, sig, flag, organ, body, organBuffer, lists, splits, buds, rimAt, thick, chem], cells); go(e, flip, [x, corner, twin, flag, lists, flips], sides) }
        step += n; let began = Date(), l = lists.contents().assumingMemoryBound(to: UInt32.self), sp = splits.contents().assumingMemoryBound(to: UInt32.self), fp = flips.contents().assumingMemoryBound(to: UInt32.self), bp = buds.contents().assumingMemoryBound(to: SIMD2<UInt32>.self), ra = rimAt.contents().assumingMemoryBound(to: UInt32.self)
        for i in 0..<min(Int(l[1]), 1 << 22) { turnLink(Int(fp[i])) }
        for i in 0..<min(Int(l[0]), 1 << 20) { split(Int(sp[i])) }
        let th = thick.contents().assumingMemoryBound(to: UInt32.self); for i in 0..<min(Int(l[3]), 1 << 18) { thin(Int(th[i])) }
        for o in 0..<organs.count where ra[2 * o + 1] > 0 {
            let links = Float(ra[2 * o + 1]), s = Float(ra[2 * o]) / 10 / links; organs[o].rim += (s - organs[o].rim) * 0.1; organs[o].links = UInt32(links); organs[o].vigour = powf(pace, Float(organs[o].gen)) * max(0, 1 - powf(organs[o].rim / sizes[min(3, Int(organs[o].gen))], 2))
            // The first organ bears its young around its apex; the others just inside their advancing rim, leaving them behind on the lining.
            if o == 0 && heartGrows { let z = organs[o].rim * zoneShare; organs[o].zone = z < zoneMin ? 0 : min(zoneMax, z, zoneMin + zoneStep * Float(children[o])); organs[o].band = organs[o].zone } else if Int(organs[o].gen) < deepest { organs[o].band = organs[o].rim > behind + 6 ? -behind : 0 }
            // The law of the rim: its length is a power of its distance from the heart. Below 1 the skin closes into a cup, at 1 it is a plane, above 1 it must ruffle.
            organs[o].grown = min(1, organs[o].grown + Float(n) / swell); let g = min(1, Int(organs[o].gen)), far = max(organs[o].rim, 2), wish = 12.6 * powf(min(far, cupTo[g]) / 2, cup[g]) * powf(max(far, cupTo[g]) / cupTo[g], veil[g]); organs[o].press = draw[g]; organs[o].rimRate = min(max(log(wish / links) * 0.02, 0), rimMost)
        }
        choose(bp, min(Int(l[2]), 262144))
        cpu += Date().timeIntervalSince(began)
    }
    /// Every organ gives off a signal that says: not here. It fades with a power of the distance. Around each apex, where the sum of all sisters' signals first sinks below 1, the next is born.
    func girth(_ s: Float) -> Float { s < 14 ? 2 * powf(max(s, 0.5) * 0.5, 0.618) : 6.65 * powf(s / 14, 1.236) }
    private func choose(_ ring: UnsafeMutablePointer<SIMD2<UInt32>>, _ n: Int) {
        var best: [Int: (Int, Float)] = [:], places: [Int: [SIMD3<Float>]] = [:]; let X = X, a = fading
        // windows: the same law, on every lining, with the window hearts as sisters
        var open: [Int: (Int, Float)] = [:]; for i in 0..<(step % 32 == 0 ? n : 0) where ring[i].y >= 0x80000000 { let c = Int(ring[i].x), o = Int(ring[i].y & 0x7fffffff), p = SIMD3(X[c].x, X[c].y, X[c].z); let S = sig.contents().assumingMemoryBound(to: SIMD4<Float>.self); var e: Float = 0; if let w = windows[o] { for (k, q) in w.enumerated() { let i = Int(q), far = rules.threshold * (1 + rules.lift0 * exp(-Float(k) / rules.calm)) * girth(S[i].z), d = simd_distance_squared(p, SIMD3(X[i].x, X[i].y, X[i].z)), t = far * far / max(d, 1); e += t * t.squareRoot() } }; if e < rules.crowd && S[c].z < open[o]?.1 ?? 1e9 { open[o] = (c, S[c].z) } }
        for (o, b) in open { flags[b.0] |= 8; Ch[b.0].x = 0; Ch[b.0].y = 0; windows[o, default: []].append(UInt32(b.0)) }
        for i in 0..<n where ring[i].y < 0x80000000 { let c = Int(ring[i].x), o = Int(ring[i].y); if places[o] == nil { places[o] = (sisters[o] ?? []).suffix(30).map { f in var m = SIMD3<Float>.zero; for i in f { m += SIMD3(X[i].x, X[i].y, X[i].z) }; return m / Float(f.count) } }
            let p = SIMD3(X[c].x, X[c].y, X[c].z); var e: Float = 0; let far = keepAway[min(keepAway.count - 1, Int(organs[o].gen))]; let past = max(0, (sisters[o]?.count ?? 0) - 30); for (k, q) in places[o]!.enumerated() { let far = far * (1 + firstVoice * exp(-Float(k + past) / 8)); e += powf(far * far / max(simd_distance_squared(p, q), 1), a / 2) }; if e < 1 && e < best[o]?.1 ?? 9 { best[o] = (c, e) } }
        for (o, b) in best where organs.count < Skin.organRoom - 1 { bud(b.0, on: o) }
    }
    private func bud(_ c: Int, on o: Int) { let bud = budSize[min(3, Int(organs[o].gen) + 1)]
        
        var near = Set([c]), wave = [c]; for _ in 0...(bud + 1) { var n: [Int] = []; for i in wave { for j in ring(i) where !near.contains(j) { near.insert(j); n.append(j) } }; wave = n }; for i in near where flags[i] & 15 != 0 || Int(org[i]) != o { return }
        let k = organs.count; organs.append(Organ(vigour: organs[o].vigour * pace, gen: organs[o].gen + 1, parent: UInt32(o), grown: 0)); children.append(0); children[o] += 1; mark(c, organ: k, rings: bud)
        // where it stands around the mother's apex, seen along the mother's axis: the angle from the foot of the sister born before
        let a = apexOf[o]; var axis = SIMD3<Float>.zero, hood = Set([a]), edge = [a]; for _ in 0..<4 { var n: [Int] = []; for i in edge { for j in ring(i) where !hood.contains(j) { hood.insert(j); n.append(j) } }; edge = n }; for i in hood { axis += SIMD3(Nm[i].x, Nm[i].y, Nm[i].z) }; axis = simd_normalize(axis)
        func way(_ foot: [Int]) -> SIMD3<Float> { var m = SIMD3<Float>.zero; for i in foot { m += SIMD3(X[i].x, X[i].y, X[i].z) }; m = m / Float(foot.count) - SIMD3(X[a].x, X[a].y, X[a].z); return simd_normalize(m - axis * simd_dot(m, axis)) }
        let foot = Array(near.filter { flags[$0] & 3 == Skin.outer && Int(org[$0]) == k }), f = way(foot); var turn: Float = -1; if let q = sisters[o]?.last { let p = way(q); turn = atan2(simd_dot(simd_cross(p, f), axis), simd_dot(p, f)) * 180 / .pi; if turn < 0 { turn += 360 } }; sisters[o, default: []].append(foot); apexOf.append(c)
        births.append(Birth(organ: k, parent: o, step: step, apex: c, turn: turn))
    }
    lazy var apexOf: [Int] = [(0..<cells).first { flags[$0] & Skin.apex != 0 }!]
    func turns(of o: Int) -> [Float] { births.filter { $0.parent == o && $0.turn >= 0 }.map { $0.turn } }

    /// Numbers the cells anew so that neighbours in space are neighbours in memory. Nothing else changes; the GPU runs several times faster.
    func settle() {
        let n = cells, m = sides / 3, X = X; func spread(_ v: UInt64) -> UInt64 { var x = v & 0x3ff; x = (x | x << 16) & 0x30000ff; x = (x | x << 8) & 0x300f00f; x = (x | x << 4) & 0x30c30c3; x = (x | x << 2) & 0x9249249; return x }
        var keys = [UInt64](repeating: 0, count: n); let parts = 32; keys.withUnsafeMutableBufferPointer { k in let k = k; DispatchQueue.concurrentPerform(iterations: parts) { t in for i in (n * t / parts)..<(n * (t + 1) / parts) { let q = (SIMD3(X[i].x, X[i].y, X[i].z) / 3.5 + 512).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1023)); k[i] = (spread(UInt64(q.x)) | spread(UInt64(q.y)) << 1 | spread(UInt64(q.z)) << 2) << 32 | UInt64(i) }
            k[(n * t / parts)..<(n * (t + 1) / parts)].sort() } }
        var width = 1; while width < parts { let w = width; var next = [UInt64](repeating: 0, count: n); next.withUnsafeMutableBufferPointer { o in let o = o; keys.withUnsafeBufferPointer { k in DispatchQueue.concurrentPerform(iterations: parts / (2 * w)) { g in var a = n * (2 * g * w) / parts, b = n * (2 * g * w + w) / parts, c = a; let ae = b, be = n * (2 * g * w + 2 * w) / parts; while a < ae && b < be { if k[a] <= k[b] { o[c] = k[a]; a += 1 } else { o[c] = k[b]; b += 1 }; c += 1 }; while a < ae { o[c] = k[a]; a += 1; c += 1 }; while b < be { o[c] = k[b]; b += 1; c += 1 } } } }; keys = next; width *= 2 }
        var to = [UInt32](repeating: 0, count: n); for i in 0..<n { to[Int(keys[i] & 0xffffffff)] = UInt32(i) }
        func move<T>(_ b: MTLBuffer, _: T.Type) { let p = b.contents().assumingMemoryBound(to: T.self), old = UnsafeMutablePointer<T>.allocate(capacity: n); old.update(from: p, count: n); keys.withUnsafeBufferPointer { k in DispatchQueue.concurrentPerform(iterations: parts) { t in for i in (n * t / parts)..<(n * (t + 1) / parts) { p[i] = old[Int(k[i] & 0xffffffff)] } } }; old.deallocate() }
        for b in [x, v, sig, body, chem] { move(b, SIMD4<Float>.self) }; move(vein, SIMD2<Float>.self); for b in [flag, organ, wayo] { move(b, UInt32.self) }; let W = Wa; for i in 0..<n where W[i] != Skin.none { W[i] = to[Int(W[i])] }
        var start = [Int32](repeating: 0, count: n + 1), place = [UInt32](repeating: 0, count: m); let co = co, tw = tw, he = he; func low(_ t: Int) -> Int { Int(min(to[Int(co[3 * t])], to[Int(co[3 * t + 1])], to[Int(co[3 * t + 2])])) }
        for t in 0..<m { start[low(t) + 1] += 1 }; for i in 0..<n { start[i + 1] += start[i] }; for t in 0..<m { let k = low(t); place[t] = UInt32(start[k]); start[k] += 1 }
        let oc = UnsafeMutablePointer<UInt32>.allocate(capacity: sides), ot = UnsafeMutablePointer<UInt32>.allocate(capacity: sides); oc.update(from: co, count: sides); ot.update(from: tw, count: sides)
        DispatchQueue.concurrentPerform(iterations: parts) { q in for t in (m * q / parts)..<(m * (q + 1) / parts) { let d = Int(place[t]) * 3; for k in 0..<3 { co[d + k] = to[Int(oc[3 * t + k])]; let w = Int(ot[3 * t + k]); tw[d + k] = place[w / 3] * 3 + UInt32(w % 3) } } }
        oc.deallocate(); ot.deallocate(); for h in 0..<sides { he[Int(co[h])] = UInt32(h) }
        apexOf = apexOf.map { Int(to[$0]) }; for o in sisters.keys { sisters[o] = sisters[o]!.map { $0.map { Int(to[$0]) } } }; for o in windows.keys { windows[o] = windows[o]!.map { to[Int($0)] } }; for i in births.indices { births[i].apex = Int(to[births[i].apex]) }; settled = n
    }
    private var settled = 0

    // --- keeping a body
    private var kept: [(MTLBuffer, Int, Bool)] { [(x, 16, false), (v, 16, false), (sig, 16, false), (body, 16, false), (flag, 4, false), (organ, 4, false), (first, 4, false), (corner, 4, true), (twin, 4, true), (chem, 16, false), (vein, 8, false), (wayo, 4, false)] }
    func save(_ path: String) throws {
        FileManager.default.createFile(atPath: path, contents: nil); let f = FileHandle(forWritingAtPath: path)!; func put<T>(_ a: [T]) { a.withUnsafeBytes { f.write(Data($0)) } }
        put([cells, sides, step, organs.count]); put(organs); put(apexOf); put(children); put(organs.indices.map { sisters[$0]?.count ?? 0 }); let all = organs.indices.flatMap { sisters[$0] ?? [] }; put(all.map { $0.count }); put(all.flatMap { $0 }); f.write(Data()); put([births.count]); put(births); put(organs.indices.map { windows[$0]?.count ?? 0 }); put(organs.indices.flatMap { windows[$0] ?? [] })
        for (b, s, h) in kept { f.write(Data(bytesNoCopy: b.contents(), count: (h ? sides : cells) * s, deallocator: .none)) }; try f.close()
    }
    func load(_ path: String) throws {
        let f = FileHandle(forReadingAtPath: path)!; func get<T>(_ n: Int, _: T.Type) -> [T] { let d = f.readData(ofLength: n * MemoryLayout<T>.stride); return d.withUnsafeBytes { Array($0.bindMemory(to: T.self)) } }
        let h = get(4, Int.self); (cells, sides, step) = (h[0], h[1], h[2]); organs = get(h[3], Organ.self); apexOf = get(h[3], Int.self); children = get(h[3], Int.self); let per = get(h[3], Int.self), lens = get(per.reduce(0, +), Int.self); let flat = get(lens.reduce(0, +), Int.self); var a = 0, k = 0; sisters = [:]
        for o in 0..<h[3] { for _ in 0..<per[o] { sisters[o, default: []].append(Array(flat[a..<(a + lens[k])])); a += lens[k]; k += 1 } }; births = get(get(1, Int.self)[0], Birth.self); let nw = get(h[3], Int.self), aw = get(nw.reduce(0, +), UInt32.self); var g = 0; windows = [:]; for o in 0..<h[3] { windows[o] = Array(aw[g..<(g + nw[o])]); g += nw[o] }
        for (b, s, h) in kept { let n = (h ? sides : cells) * s, d = f.readData(ofLength: n); d.withUnsafeBytes { b.contents().copyMemory(from: $0.baseAddress!, byteCount: n) } }; try f.close()
        run { e in e.setBytes(&rules, length: MemoryLayout<Rules>.stride, index: 0); go(e, bend, [x, corner, twin, first, nrm, lap, sig, flag, organ, organBuffer], cells) }
    }

    // --- the skin as light sees it
    private var dress: [MTLBuffer] = [], finer: [MTLBuffer] = []
    struct Look { var thick: Float = 0.3, show: Float = 0, veinThick: Float = 0.08, veinRoot: Float = 0.35, glow: Float = 1, wander: Float = 0.4, wall: Float = 0, unused1: Float = 0 }
    /// Three sets of buffers, so that one can be looked at while the next is woven.
    private var sets: [([MTLBuffer], [MTLBuffer])] = [([], []), ([], []), ([], [])]
    func mesh(_ look: Look, fine: Int = 0, slot: Int) -> Light.Body { (dress, finer) = sets[slot]; defer { sets[slot] = (dress, finer) }; return mesh(look, fine: fine) }
    func mesh(_ look: Look, fine: Int = 0) -> Light.Body {
        let n = cells, t = sides / 3; func b(_ k: Int, _ s: Int) { if dress.count <= k { dress.append(device.makeBuffer(length: s * 5 / 4 + 64, options: .storageModePrivate)!) } else if dress[k].length < s { dress[k] = device.makeBuffer(length: s * 5 / 4 + 64, options: .storageModePrivate)! } }
        b(0, n * 24); b(1, n * 24); b(2, n * 32); b(3, n * 32); b(4, t * 24); b(5, n * 16); b(6, n * 16); b(7, n * 24); var l = look
        run { e in e.setBytes(&rules, length: MemoryLayout<Rules>.stride, index: 0); e.setBytes(&l, length: 32, index: 13); e.setBuffer(vein, offset: 0, index: 14); go(e, bend, [x, corner, twin, first, nrm, lap, sig, flag, organ, organBuffer], n); go(e, softenEdge, [body, dress[5], corner, twin, first], n); for k in 0..<2 { go(e, softenEdge, [dress[5 + k % 2], dress[6 - k % 2], corner, twin, first], n) }; go(e, clothe, [x, corner, twin, first, nrm, sig, dress[5], flag, dress[0], dress[1], dress[2], dress[3]], n); for k in 0..<2 { go(e, tightenEdge, [dress[k % 2 == 0 ? 0 : 7], dress[k % 2 == 0 ? 7 : 0], dress[5], corner, twin, first], n) }; go(e, sew, [corner, dress[4], dress[5]], t, from: 0) }
        var q = Array(dress[0...4]), corners = t * 2, places = n * 2
        for k in 0..<fine { var at = 5 * k; func b(_ s: Int) -> MTLBuffer { while finer.count <= at { finer.append(device.makeBuffer(length: 64, options: .storageModePrivate)!) }; if finer[at].length < s { finer[at] = device.makeBuffer(length: s * 5 / 4, options: .storageModePrivate)! }; at += 1; return finer[at - 1] }; let m = corners * 6, w = [b(m * 12), b(m * 12), b(m * 16), b(m * 16), b(corners * 48)]; var wall = SIMD2<Float>(look.wall, Float(k)); run { e in e.setBytes(&wall, length: 8, index: 10); go(e, cut, q + w, corners, from: 0) }; q = w; places = m; corners *= 4 }
        return .init(place: q[0], normal: q[1], flesh: q[2], glow: q[3], corner: q[4], corners: corners, places: places, kind: 0)
    }
}
extension Double { var f: Float { Float(self) } }
