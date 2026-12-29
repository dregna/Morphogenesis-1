import Metal
/// Somebody may be watching a living organism on the same machine. Then every piece of work is kept below 50 ms, and followed by a pause as long as itself.
enum Quiet {
    static var on = false, force = -1, rate: [String: Double] = [:], longest = 0.0, worked = 0.0, rested = 0.0
    static var piece: Double { on ? 0.030 : 0.35 }
    static func look() { if force >= 0 { on = force == 1; return }; let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", "Grow"]; p.standardOutput = Pipe(); try? p.run(); p.waitUntilExit(); on = p.terminationStatus == 0 }
    static func rest(_ s: Double) { longest = max(longest, s); worked += s; if on { rested += s; usleep(UInt32(max(s, 0) * 1e6)) } }
    /// Cuts `n` things into pieces that each take about `piece` seconds, as fast as things went the last time. `f` does things from..<from+count and returns the seconds it took.
    static func pieces(_ name: String, _ n: Int, grain: Int, first: Int, _ f: (Int, Int) -> Double) { var at = 0; while at < n { let k = min(n - at, max(grain, Int(piece / (rate[name] ?? (piece / Double(first)))) / grain * grain)); let s = f(at, k), r = s / Double(k); rate[name] = max(r, (rate[name] ?? r) * 0.9 + r * 0.1); at += k } }
}
import Foundation
import simd

/// One device, one queue, all kernels. Buffers are shared with the CPU, which adds up the counts (prefix sums).
final class GPU {
    let device: MTLDevice, queue: MTLCommandQueue; private let library: MTLLibrary; private var kernels: [String: MTLComputePipelineState] = [:]
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    init(_ device: MTLDevice) throws {
        self.device = device; queue = device.makeCommandQueue()!
        let text = try ["Field.metal", "Vessels.metal", "Flesh.metal"].map { try String(contentsOf: GPU.folder.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
        let o = MTLCompileOptions(); o.languageVersion = .version3_2; library = try device.makeLibrary(source: text, options: o)
    }
    func kernel(_ n: String) -> MTLComputePipelineState { if let k = kernels[n] { return k }; guard let f = library.makeFunction(name: n) else { fatalError("no kernel \(n)") }; let k = try! device.makeComputePipelineState(function: f); kernels[n] = k; return k }
    func make<T>(_ t: T.Type, _ n: Int) -> MTLBuffer { device.makeBuffer(length: max(n, 1) * MemoryLayout<T>.stride, options: .storageModeShared)! }
    /// A batch of kernels, run in order.
    final class Batch {
        let g: GPU, c: MTLCommandBuffer, e: MTLComputeCommandEncoder
        init(_ g: GPU) { self.g = g; c = g.queue.makeCommandBuffer()!; e = c.makeComputeCommandEncoder()! }
        func run(_ name: String, _ n: Int, _ b: [MTLBuffer?], offsets: [Int]? = nil) { guard n > 0 else { return }; let k = g.kernel(name); e.setComputePipelineState(k); for (i, x) in b.enumerated() { e.setBuffer(x, offset: offsets?[i] ?? 0, index: i) }; e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(k.maxTotalThreadsPerThreadgroup, 64), height: 1, depth: 1)) }
        func go(_ name: String, _ n: Int, _ b: [(Int, MTLBuffer)]) { guard n > 0 else { return }; e.setComputePipelineState(g.kernel(name)); for (i, x) in b { e.setBuffer(x, offset: 0, index: i) }; e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)) }
        func constant<T>(_ v: T, _ index: Int) { var v = v; e.setBytes(&v, length: MemoryLayout<T>.stride, index: index) }
        @discardableResult func end() -> Double { e.endEncoding(); c.commit(); c.waitUntilCompleted(); if let x = c.error { fatalError("\(x)") }; Quiet.rest(c.gpuEndTime - c.gpuStartTime); return (c.gpuEndTime - c.gpuStartTime) * 1000 }
    }
    @discardableResult func batch(_ f: (Batch) -> Void) -> Double { let b = Batch(self); f(b); return b.end() }
}
/// Counts become starts; returns the total. Runs in parallel in two sweeps.
@discardableResult func addUp(_ b: MTLBuffer, _ n: Int) -> Int {
    let p = b.contents().bindMemory(to: UInt32.self, capacity: n), parts = 32, size = (n + parts - 1) / parts; var sums = [Int](repeating: 0, count: parts + 1)
    sums.withUnsafeMutableBufferPointer { s in let s = UncheckedSend(s); let p = UncheckedSend(p)
        DispatchQueue.concurrentPerform(iterations: parts) { k in var t = 0; for i in min(k * size, n)..<min((k + 1) * size, n) { t += Int(p.v[i]) }; s.v[k + 1] = t }
        for k in 0..<parts { s.v[k + 1] += s.v[k] }
        DispatchQueue.concurrentPerform(iterations: parts) { k in var t = UInt32(truncatingIfNeeded: s.v[k]); for i in min(k * size, n)..<min((k + 1) * size, n) { let c = p.v[i]; p.v[i] = t; t &+= c } } }
    return sums[parts]
}
struct UncheckedSend<T>: @unchecked Sendable { let v: T; init(_ v: T) { self.v = v } }
extension MTLBuffer { func at<T>(_ t: T.Type) -> UnsafeMutablePointer<T> { contents().bindMemory(to: t, capacity: length / MemoryLayout<T>.stride) } }
extension SIMD4 where Scalar == Float { var xyz: SIMD3<Float> { SIMD3(x, y, z) } }
struct Dice { var s: UInt64; init(_ s: Int) { self.s = UInt64(bitPattern: Int64(s)) &* 0x9E3779B97F4A7C15 | 1 }; mutating func next() -> Float { s ^= s >> 12; s ^= s << 25; s ^= s >> 27; return Float((s &* 2685821657736338717) >> 40) / Float(1 << 24) }; mutating func ball() -> SIMD3<Float> { let z = 1 - 2 * next(), r = (max(1 - z * z, 0)).squareRoot(), p = 2 * Float.pi * next(); return SIMD3(r * cos(p), r * sin(p), z) } }
