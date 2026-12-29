import Metal
import simd
import Foundation

struct World { var grain: Float = 0.0014, thick: Float = 0.018, fillet: Float = 0.03, shell: Float = 0.28; var rooms: Int32 = 0; var mask: UInt32 = 0; var lmin: Int32 = 0, lmax: Int32 = 0; var smask: UInt32 = 0; var smin: Int32 = 0, smax: Int32 = 0; var ring: Float = 0, near: Float = 0, wide: Float = 0, flux: Float = 0, end: Float = 0, reach: Float = 2.0, relief: Float = 0.16; var lipped: Float = 1.0, rind: Float = 1.5, beats: Float = 1, unused2: Float = 0 }
struct Grid { var eye = SIMD4<Float>(), right = SIMD4<Float>(1, 0, 0, 0), up = SIMD4<Float>(0, 1, 0, 0), ahead = SIMD4<Float>(0, 0, 1, 0); var bricks = SIMD4<Int32>(); var step: Float = 0.002, near: Float = 0.02, margin: Float = 0, eps: Float = 0 }
/// Everything the field reads.
struct Form { var world: World, room, before, rstart, rlist, vstart, vlist, seg: MTLBuffer }

/// Draws the skin of the body as triangles, as fine as the eye can see.
final class Flesh {
    let g: GPU; var look: [SIMD4<Float>] = [SIMD4(0.94, 0.89, 0.81, 2), SIMD4(0.88, 0.47, 0.30, 0.4), SIMD4(1, 0.5, 0.17, 1), SIMD4(0.3, 0.01, 0.06, 0.6), SIMD4(1, 0.78, 0.46, 0)]      // tissue, blood (rgb, how far light wanders) | glow when weak | share of the glow in tissue, vessel sizes from thin to full, tint of thin vessels | glow when strong
    private(set) var parts = 0, share = 0.0, hollows = 0, loose = 0, looseVolume = 0.0, bodyVolume = 0.0, shown: [Int] = [], ms: [String: Double] = [:]; private var store: [String: MTLBuffer] = [:]
    init(_ g: GPU) { self.g = g }
    private func room<T>(_ name: String, _ t: T.Type, _ n: Int) -> MTLBuffer { let need = max(n, 1) * MemoryLayout<T>.stride; if let b = store[name], b.length >= need { return b }; store[name] = nil; let b = g.device.makeBuffer(length: need + need / 6, options: .storageModeShared)!; store[name] = b; return b }
    /// Triangles for this grid. `whole`: throw away every part that does not hang on the largest, or on the edge of the picture.
    func skin(_ grid: Grid, _ f: Form, whole: Bool = true) -> Light.Body {
        let w = f.world; let n = Int(grid.bricks.x) * Int(grid.bricks.y) * Int(grid.bricks.z), field: [MTLBuffer?] = [nil, nil, f.room, f.rstart, f.rlist, f.vstart, f.vlist, f.seg]
        func lap(_ k: String, _ t: Date) { ms[k] = Date().timeIntervalSince(t) * 1000 }; var t = Date()
        let flag = room("flag", UInt32.self, n), start = room("start", UInt32.self, n), slot = room("slot", UInt32.self, n)
        g.batch { b in run(b, "bricks", n, grid, w, field + [flag]) }
        let fp = UncheckedSend(flag.at(UInt32.self)), sp = UncheckedSend(start.at(UInt32.self)); DispatchQueue.concurrentPerform(iterations: 32) { k in for i in n * k / 32..<n * (k + 1) / 32 { sp.v[i] = fp.v[i] == 1 ? 1 : 0 } }
        let m = addUp(start, n), brick = room("brick", UInt32.self, m), value = room("value", Float16.self, m * 512); g.batch { $0.run("gather", n, [flag, start, brick, slot]) }; lap("bricks", t); t = Date()
        let near = room("near", UInt8.self, m * 8); Quiet.pieces("sift", m * 8, grain: 1 << 12, first: 1 << 18) { at, k in g.batch { b in run(b, "sift", k, grid, w, field + [brick, near], from: at) } / 1000 }; Quiet.pieces("measure", m * 512, grain: 1 << 15, first: 1 << 20) { at, k in g.batch { b in run(b, "measure", k, grid, w, field + [brick, value, near], from: at) } / 1000 }; lap("measure", t); t = Date()
        let corner = room("corner", UInt32.self, m * 512 + 1), face = room("face", UInt32.self, m * 512 + 1)
        g.batch { b in run2(b, "countCorners", m * 512, grid, [brick, slot, value, corner]) }; corner.at(UInt32.self)[m * 512] = 0; let places = addUp(corner, m * 512 + 1)
        g.batch { b in run2(b, "countFaces", m * 512, grid, [brick, slot, value, corner, face]) }; face.at(UInt32.self)[m * 512] = 0; let quads = addUp(face, m * 512 + 1)
        let place = room("place", MTLPackedFloat3.self, places), normal = room("normal", MTLPackedFloat3.self, places), was = room("was", MTLPackedFloat3.self, grid.eps > 0 ? places : 1), flesh = room("flesh", SIMD4<Float>.self, places), glow = room("glow", SIMD4<Float>.self, places), tri = room("tri", MTLPackedFloat3.self, quads * 2); lap("count", t); t = Date()
        Quiet.pieces("make", m * 512, grain: 1 << 15, first: 1 << 20) { at, k in g.batch { b in b.e.setBytes(look, length: 16 * look.count, index: 16); b.e.setBuffer(f.before, offset: 0, index: 17); b.e.setBuffer(was, offset: 0, index: 18); run(b, "makeCorners", k, grid, w, field + [brick, slot, value, corner, place, normal, flesh, glow], from: at) } / 1000 }
        g.batch { b in run2(b, "makeFaces", m * 512, grid, [brick, slot, value, corner, face, tri]) }; lap("make", t); t = Date()
        if whole { join(tri, quads * 2, place, places, grid) }; lap("join", t)
        return Light.Body(place: place, normal: normal, flesh: flesh, glow: glow, corner: tri, corners: quads * 2, places: places, was: grid.eps > 0 ? was : nil)
    }
    private func run(_ b: GPU.Batch, _ name: String, _ n: Int, _ grid: Grid, _ w: World, _ list: [MTLBuffer?], from: Int = 0) { let k = g.kernel(name); b.e.setComputePipelineState(k); b.constant(grid, 0); b.constant(w, 1); b.constant(UInt32(from), 20); for (i, x) in list.enumerated() where i > 1 { b.e.setBuffer(x, offset: 0, index: i) }; b.e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)) }
    private func run2(_ b: GPU.Batch, _ name: String, _ n: Int, _ grid: Grid, _ list: [MTLBuffer?]) { b.e.setComputePipelineState(g.kernel(name)); b.constant(grid, 0); for (i, x) in list.enumerated() { b.e.setBuffer(x, offset: 0, index: i + 1) }; b.e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)) }
    private func join(_ tri: MTLBuffer, _ faces: Int, _ place: MTLBuffer, _ places: Int, _ grid: Grid) {
        guard faces > 0 else { return }; let root = room("root", UInt32.self, places), size = room("size", UInt32.self, places), keep = room("keep", UInt32.self, places), changed = room("changed", UInt32.self, 1); g.batch { $0.run("joinStart", places, [root]) }; var rounds = 0
        repeat { changed.at(UInt32.self)[0] = 0; g.batch { b in for _ in 0..<3 { b.run("joinHook", faces, [root, tri, changed]); b.run("joinJump", places, [root]) } }; rounds += 1 } while changed.at(UInt32.self)[0] != 0 && rounds < 60
        memset(size.contents(), 0, places * 4); g.batch { $0.run("joinCount", places, [root, size]) }; let s = size.at(UInt32.self), k = keep.at(UInt32.self); var best = 0, all = 0; parts = 0; shown = []; for i in 0..<places where s[i] > 0 { parts += 1; all += Int(s[i]); if s[i] > s[best] { best = i } }
        // A skin that closes round nothing but air is the inside of a chamber that has no mouth yet: its volume counts negative. One that closes round flesh, and is not the body, would be a loose piece: it is not drawn. What the edge of the picture cuts is kept.
        let P = UncheckedSend(place.at(MTLPackedFloat3.self)), F = UncheckedSend(UnsafeRawPointer(tri.contents()).assumingMemoryBound(to: UInt32.self)), R = UncheckedSend(root.at(UInt32.self)), S = UncheckedSend(s), lanes = 32, top = best; var volume = [[Int: Double]](repeating: [:], count: lanes), cut = [Set<Int>](repeating: [], count: lanes), whole = [Double](repeating: 0, count: lanes); let lo = grid, box = grid.eye.w > 0.5
        volume.withUnsafeMutableBufferPointer { V in cut.withUnsafeMutableBufferPointer { C in whole.withUnsafeMutableBufferPointer { W in let V = UncheckedSend(V), C = UncheckedSend(C), W = UncheckedSend(W); DispatchQueue.concurrentPerform(iterations: lanes) { k in var v: [Int: Double] = [:], c = Set<Int>(), w = 0.0
            func p(_ i: UInt32) -> SIMD3<Float> { let q = P.v[Int(i)]; return SIMD3(q.x, q.y, q.z) }
            for t in faces * k / lanes..<faces * (k + 1) / lanes { let i = F.v[t * 3], r = Int(R.v[Int(i)]); let small = r != top; if !small && !box { continue }; let a = p(i), b = p(F.v[t * 3 + 1]), d = p(F.v[t * 3 + 2]), o = small ? p(UInt32(r)) : SIMD3<Float>.zero, z = Double(simd_dot(a - o, simd_cross(b - o, d - o))) / 6; if small { v[r, default: 0] += z; if !box { let y = a - lo.eye.xyz, h = simd_dot(y, lo.ahead.xyz), tx = abs(simd_dot(y, lo.right.xyz) / h), ty = abs(simd_dot(y, lo.up.xyz) / h), e = 3 * lo.step; if tx > Float(lo.bricks.x) * 4 * lo.step - e || ty > Float(lo.bricks.y) * 4 * lo.step - e || h < lo.near * (1 + e) || h > lo.near * exp((Float(lo.bricks.z) * 8 - 3) * lo.step) { c.insert(r) } } } else { w += z } }
            V.v[k] = v; C.v[k] = c; W.v[k] = w; _ = S } } } }
        var sums: [Int: Double] = [:]; for v in volume { for (r, z) in v { sums[r, default: 0] += z } }; let edge = cut.reduce(into: Set<Int>()) { $0.formUnion($1) }; hollows = 0; loose = 0; looseVolume = 0; bodyVolume = whole.reduce(0, +); 
        memset(keep.contents(), 0, places * 4); for (r, z) in sums { if edge.contains(r) { k[r] = 1 } else if z < 0 { hollows += 1; k[r] = 1 } else { loose += 1; looseVolume += z; shown.append(Int(s[r])) } }
        k[best] = 1; share = Double(s[best]) / Double(max(all, 1)); ms["rounds"] = Double(rounds)
        g.batch { $0.run("joinKeep", faces, [root, keep, tri]) }
    }
}
