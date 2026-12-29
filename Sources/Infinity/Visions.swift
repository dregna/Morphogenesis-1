import Foundation
import Metal
import MetalPerformanceShaders
import simd

/// Worlds that are walked with rays, each with an eye of its own. See Worlds.metal.
final class Visions {
    enum Kind: String, CaseIterable { case flower, cathedral, threshold, birth, journey }
    private struct Look { var reach: Float, haze: Float, near: Float; var air: SIMD3<Float>; var glow: Float, key: Float }
    private struct Soup { var time: Float = 0, step: Float = 1; var side: UInt32, seeds: UInt32 = 34; var gate = SIMD4<Float>(), kin = SIMD4<Float>(); var born: UInt32 = 0, unused: UInt32 = 0 }

    let device: MTLDevice, queue: MTLCommandQueue, kind: Kind
    private let view: MTLComputePipelineState, bright, develop: MTLComputePipelineState, sow, react: MTLComputePipelineState, conceive, quickenState, census, columns, rows, whole_, tradeState, bear, weigh: MTLComputePipelineState
    private var targets: [String: MTLTexture] = [:], soup: [MTLTexture] = [], steps = 0
    private var place = SIMD3<Double>(), heading = SIMD3<Double>(0, 0, 1), over = SIMD3<Double>(0, 1, 0), walked = 0.0
    /// What draws the eye, and how the wall pushes: both change slowly, so that it never starts.
    private var interest: SIMD3<Double>?, push = SIMD3<Double>()
    var supersampling = 2.0, side = 512, stepsPerSecond = 420.0

    // ---- The journey. A level takes `span` seconds, and leads 29 times deeper.
    private struct Passage { var foldOut, foldIn, clearOut, clearIn, haze, small, hueOut, hueIn: Float; var seedOut: Float = 0, seedIn: Float = 0, order: Float = 0, near: Float = 0; var axisOut = SIMD4<Float>(), axisIn = SIMD4<Float>(), past = SIMD4<Float>() }
    private static let finer = pow((1 + 5.0.squareRoot()) / 2, 7)
    /// No two levels take the same time.
    private static func span(_ k: Int) -> Double { 40 + 20 * (Double(k + 5) * 0.6180339887).truncatingRemainder(dividingBy: 1) }
    private var known = (level: 0, begins: 0.0)
    private func whole(_ time: Double) -> Double {
        let t = time + 5; if t < known.begins { known = (0, 0) }
        while t >= known.begins + Self.span(known.level) { known = (known.level + 1, known.begins + Self.span(known.level)) }
        return Double(known.level) + (t - known.begins) / Self.span(known.level)
    }

    /// The field of life of one body, see `quicken`. Its matter is counted at every step. Its circulation is built by what lives and broken where much dies at once: when it
    /// is strong the parts fall into step, many die together, it weakens, and they go apart again. No clock sets that, but a new body begins without any circulation.
    private final class Spirit {
        let side: Int, seed: Float; var now: MTLTexture, next: MTLTexture; let counted: MTLBuffer, sums: MTLBuffer
        var middle: SIMD3<Float>?, pulse = 0.0, concord = 0.0, order = 0.0, vessels = 0.0, past = SIMD2<Float>(0.2, 0.05), isCounted = false
        var matter: SIMD3<Double> { let s = sums.contents().load(as: SIMD4<Float>.self); return SIMD3(Double(s.x), Double(s.y), Double(s.z)) / Double(max(s.w, 1)) }
        init(device: MTLDevice, side: Int, seed: Float) {
            let d = MTLTextureDescriptor(); d.textureType = .type3D; d.pixelFormat = .rgba32Float; (d.width, d.height, d.depth) = (side, side, side); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
            (now, next) = (device.makeTexture(descriptor: d)!, device.makeTexture(descriptor: d)!); counted = device.makeBuffer(length: 4096 * 16, options: .storageModeShared)!; sums = device.makeBuffer(length: 64, options: .storageModeShared)!
            (self.side, self.seed) = (side, seed)
        }
        func feel(_ dt: Double) {
            guard isCounted else { return }
            let all = UnsafeBufferPointer(start: counted.contents().bindMemory(to: SIMD4<Float>.self, capacity: 4096), count: 4096); var sum = SIMD2<Float>(), whole: Float = 0, w = SIMD2<Float>(); let m = matter, now = SIMD3<Float>(m)
            // Where each place stands on its round about the middle of all rounds, and it counts by how much it does. What is still is not in step.
            middle = (middle ?? now) + (now - (middle ?? now)) * Float(min(dt / 14, 1)); let c = middle!
            for v in all {
                let does = v.x * v.y * (1 + 4 * v.y) + v.y * v.z * (1 + 4 * v.z) + v.z * v.x * (1 + 4 * v.x), p = SIMD3(v.x, v.y, v.z) - c, a = SIMD2(p.x - (p.y + p.z) / 2, 0.8660254 * (p.y - p.z))
                sum += does * a / max(simd_length(a), 0.02); whole += does; w += SIMD2(v.w, v.w * v.w)
            }
            w /= 4096; past = SIMD2(w.x, max(max(w.y - w.x * w.x, 0).squareRoot(), 0.02))
            pulse = Double(whole / 4096); concord = Double(simd_length(sum) / max(whole, 1e-6)) * min(pulse / 0.12, 1)
            vessels = min(max(vessels + dt * (0.08 * m.y * (1 - vessels) - 1.5 * vessels * max(0, m.z - 0.5)), 0), 1)
            let wanted = min(max((concord - 0.45) / 0.35, 0), 1); order += (wanted * wanted * (3 - 2 * wanted) - order) * (1 - exp(-dt / 0.9))
        }
    }
    private struct Vital { var step: Float, spread: Float, uneven: Float = 0.25, circulation: Float = 0, seed: Float, trade: Float = 0, share: Float = 1; var side: UInt32; var past: Float = 0.2 }
    private struct Count { var side: UInt32, which: UInt32, reach: Float = 1, slot: UInt32 = 0 }
    private var outer: Spirit?, inner: Spirit?, own: Spirit?, between: [Int: (MTLBuffer, MTLBuffer)] = [:]
    private func threads(_ n: Int, _ m: Int = 1, _ k: Int = 1) -> MTLSize { MTLSize(width: n, height: m, depth: k) }
    /// Counts what is in a field, or in a part of it, into `slot` of `into`. See `columns`.
    private func count(_ t: MTLTexture, by first: MTLComputePipelineState, which: UInt32 = 0, reach: Double = 1, into: MTLBuffer, slot: Int = 0, _ encoder: MTLComputeCommandEncoder) {
        let n = t.width; if between[n] == nil { between[n] = (device.makeBuffer(length: n * n * 16, options: .storageModePrivate)!, device.makeBuffer(length: n * 16, options: .storageModePrivate)!) }
        let (a, b) = between[n]!; var c = Count(side: UInt32(n), which: which, reach: Float(reach), slot: UInt32(slot)); encoder.setBytes(&c, length: MemoryLayout<Count>.stride, index: 0)
        encoder.setComputePipelineState(first); encoder.setTexture(t, index: 0); encoder.setBuffer(a, offset: 0, index: 1); encoder.dispatchThreads(threads(n, n), threadsPerThreadgroup: threads(8, 8))
        encoder.setComputePipelineState(rows); encoder.setBuffer(b, offset: 0, index: 2); encoder.dispatchThreads(threads(n), threadsPerThreadgroup: threads(32))
        encoder.setComputePipelineState(whole_); encoder.setBuffer(b, offset: 0, index: 1); encoder.setBuffer(into, offset: 0, index: 2); encoder.dispatchThreads(threads(1), threadsPerThreadgroup: threads(1))
    }
    /// `parent`: the body in which it lies, whose matter there it takes after.
    private func spirit(_ seed: Float, _ encoder: MTLComputeCommandEncoder, side: Int, spread: Float, parent: Spirit? = nil, reach: Double = 1) -> Spirit {
        if let parent { count(parent.now, by: columns, which: 2, reach: reach, into: parent.sums, slot: 1, encoder) }
        let s = Spirit(device: device, side: side, seed: seed); var v = Vital(step: 1 / 60, spread: spread, seed: seed, side: UInt32(side))
        encoder.setComputePipelineState(conceive); encoder.setBytes(&v, length: MemoryLayout<Vital>.stride, index: 0); encoder.setBuffer(parent?.sums ?? even, offset: parent == nil ? 0 : 16, index: 1); encoder.setTexture(s.now, index: 0); encoder.dispatchThreads(threads(side, side, side), threadsPerThreadgroup: threads(8, 8, 8))
        count(s.now, by: columns, into: s.sums, encoder); for _ in 0..<900 { quicken(s, &v, encoder) }
        return s
    }
    private func quicken(_ s: Spirit, _ v: inout Vital, _ encoder: MTLComputeCommandEncoder) {
        encoder.setComputePipelineState(quickenState); encoder.setBytes(&v, length: MemoryLayout<Vital>.stride, index: 0); encoder.setBuffer(s.sums, offset: 0, index: 1); encoder.setTexture(s.now, index: 0); encoder.setTexture(s.next, index: 1)
        encoder.dispatchThreads(threads(s.side, s.side, s.side), threadsPerThreadgroup: threads(8, 8, 8)); swap(&s.now, &s.next)
    }
    private func live(_ s: Spirit, by dt: Double, spread: Float, _ encoder: MTLComputeCommandEncoder) {
        s.feel(dt); var v = Vital(step: Float(dt / 2), spread: spread, circulation: Float(1.5 * s.vessels * s.vessels), seed: s.seed, side: UInt32(s.side), past: s.past.x)
        for _ in 0..<2 { count(s.now, by: columns, into: s.sums, encoder); quicken(s, &v, encoder) }
        encoder.setComputePipelineState(census); encoder.setTexture(s.now, index: 0); encoder.setBuffer(s.counted, offset: 0, index: 0); encoder.dispatchThreads(threads(4096), threadsPerThreadgroup: threads(64)); s.isCounted = true
    }
    /// A body and the one in which it lies give and take. `reach`: how much of its parent it fills. Counted in the parent's cells, what one loses is what the other gains.
    private func trade(_ parent: Spirit, _ child: Spirit, reach: Double, by dt: Double, _ encoder: MTLComputeCommandEncoder) {
        count(parent.now, by: columns, which: 2, reach: reach, into: parent.sums, slot: 1, encoder); count(child.now, by: columns, which: 1, into: child.sums, slot: 2, encoder)
        for (s, other, slot, which, share) in [(child, parent, 1, UInt32(1), Float(1)), (parent, child, 2, UInt32(2), rimShare(child.side))] {
            var v = Vital(step: 0, spread: 0, seed: 0, trade: Float(1 - exp(-0.12 * dt)), share: share, side: UInt32(s.side)), c = Count(side: UInt32(s.side), which: which, reach: Float(reach))
            encoder.setComputePipelineState(tradeState); encoder.setBytes(&v, length: MemoryLayout<Vital>.stride, index: 0); encoder.setBytes(&c, length: MemoryLayout<Count>.stride, index: 1); encoder.setBuffer(other.sums, offset: 16 * slot, index: 2)
            encoder.setTexture(s.now, index: 0); encoder.setTexture(s.next, index: 1); encoder.dispatchThreads(threads(s.side, s.side, s.side), threadsPerThreadgroup: threads(8, 8, 8)); swap(&s.now, &s.next)
        }
    }
    private lazy var even: MTLBuffer = { var v = SIMD4<Float>(1, 1, 1, 3); return device.makeBuffer(bytes: &v, length: 16, options: .storageModeShared)! }()
    private var shares: [Int: Float] = [:]
    /// What part of a body its rim is, by the same rule as `part` in Worlds.metal.
    private func rimShare(_ n: Int) -> Float {
        if let s = shares[n] { return s }
        var sum = 0.0
        for i in 0..<n / 2 {
            let r: Double = (Double(n / 2 + i) + 0.5) / Double(n) * 2 - 1, t: Double = min(max((r - 0.62) / 0.38, 0), 1), shell = 8 * ((i + 1) * (i + 1) * (i + 1) - i * i * i)
            sum += t * t * (3 - 2 * t) * Double(shell)
        }
        shares[n] = Float(sum / Double(n * n * n)); return shares[n]!
    }
    /// How matter stands: in each body food, life and death, and all of it together, counted in cells of the outermost.
    var ledger: String {
        guard let outer, let own, let inner else { return "" }
        func say(_ s: Spirit) -> String { let m = s.matter; return String(format: "%.3f %.3f %.3f = %.6f, in step %.2f", m.x, m.y, m.z, m.x + m.y + m.z, s.concord) }
        func filled(_ s: Spirit, _ reach: Double) -> Double { let n = (0..<s.side).filter { abs((Double($0) + 0.5) / Double(s.side) * 2 - 1) <= reach }.count; return pow(Double(n) / Double(s.side), 3) }
        func sum(_ s: Spirit) -> Double { let m = s.matter; return m.x + m.y + m.z }
        let a = filled(outer, Self.ownReach), b = a * filled(own, Self.innerReach)
        return "outer \(say(outer)) | birth \(say(own)) | inner \(say(inner)) | " + String(format: "all %.7f, vessels %.2f %.2f %.2f pulse %.2f, memory %.2f+-%.3f %.2f+-%.3f | tissue %.5f buds %d", sum(outer) + a * sum(own) + b * sum(inner), outer.vessels, own.vessels, inner.vessels, own.pulse, outer.past.x, outer.past.y, inner.past.x, inner.past.y, mass, buds)
    }
    /// What each level has from the one before it: its architecture goes by it too.
    private var heirs: [Int: SIMD4<Float>] = [:]
    private static let ownReach = 16 / finer / 5.8, innerReach = 5.8 / 16
    /// The birth bears by the old law: when it has grown to `unit` times a Fibonacci number, there are as many buds as that number.
    private let weight: MTLBuffer; private var mass = 0.0, buds = 0, kin = SIMD4<Float>(0.618034, 0.754878, 0.569840, 0.819173); private static let unit = 0.000095
    private var level = -1, fresh = false
    /// Comes in by the corridors of the architecture, which run along x and z, and turns by a quarter about each birth.
    private static func entry(_ level: Int) -> SIMD3<Double> { let a = Double.pi / 2 * Double((level % 4 + 4) % 4); return SIMD3(sin(a).rounded(), 0, cos(a).rounded()) }
    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * t * (t * (6 * t - 15) + 10) }
    /// The logarithm of how far from the heart one is, for the share `x` of a level: comes near, lingers while the birth grows, and goes in.
    private static func depth(_ x: Double) -> Double {
        // Speed by parts, as smooth as its joints: the whole is one level.
        func speed(_ x: Double) -> Double { 1.0 - 0.83 * smooth(0.12, 0.34, x) * (1 - smooth(0.60, 0.82, x)) }
        var part = 0.0, all = 0.0; let n = 400
        for i in 0..<n { let u = (Double(i) + 0.5) / Double(n), v = speed(u) / Double(n); all += v; part += v * min(max(x * Double(n) - Double(i), 0), 1) }
        return log(0.3 * Self.finer) - log(Self.finer) * part / all
    }
    private func passage(at time: Double) -> (Passage, SIMD3<Double>, SIMD3<Double>) {
        let whole = self.whole(time), k = Int(whole), x = whole - Double(k), far = exp(Self.depth(x))
        let from = Self.entry(k - 1), to = Self.entry(k), turn = Double.pi / 2 * Self.smooth(0.16, 0.74, x), rise = 0.42 * sin(Double.pi * Self.smooth(0.16, 0.74, x))
        let way = simd_normalize(from * cos(turn) + to * sin(turn) + SIMD3(0, rise, 0))
        // Drifts a little off the middle of the corridor, as far as there is room at this size.
        let side = simd_normalize(simd_cross(SIMD3(0, 1, 0), way)), loose = 0.07 * (1 - Self.smooth(0.7, 0.8, x) * (1 - Self.smooth(0.9, 0.98, x)) * 0.6)
        let eye = far * simd_normalize(way + loose * (side * sin(0.23 * time) + SIMD3(0, cos(0.19 * time), 0)))
        // Looks to the heart, but not only.
        let look = simd_normalize(-eye / far + 0.13 * (side * sin(0.147 * time + 1) + SIMD3(0, 0.8 * sin(0.113 * time), 0)))
        func fold(_ k: Int) -> Float { Float(1.19 + 0.09 * sin(0.105 * time + 6.283 * Double(heirs[k]?.y ?? 0.3))) }
        func clear(_ k: Int) -> Float { let g = Self.smooth(Double(k) + 0.45, Double(k) + 1.30, whole); return Float(5.6 * pow(1.22 / 5.6, g)) }
        func hue(_ k: Int) -> Float { Float((0.78 + 0.381966 * Double(k)).truncatingRemainder(dividingBy: 1)) }
        let near = Self.smooth(log(1.25), log(0.32), log(far)), haze = 0.42 * pow(Self.finer, near)
        func seed(_ k: Int) -> Float { 6.283 * (heirs[k]?.x ?? 0.264) }
        var g = Passage(foldOut: fold(k - 1), foldIn: fold(k), clearOut: clear(k - 1), clearIn: clear(k), haze: Float(haze), small: Float(pow(Self.finer, -near)), hueOut: hue(k - 1), hueIn: hue(k))
        (g.seedOut, g.seedIn, g.order) = (seed(k - 1), seed(k), Float(outer?.order ?? 0)); g.near = Float(near)
        let pastOut = outer?.past ?? SIMD2(0.2, 0.05), pastIn = inner?.past ?? SIMD2(0.2, 0.05); g.past = SIMD4(pastOut.x, pastOut.y, pastIn.x, pastIn.y)
        (g.axisOut, g.axisIn) = (SIMD4(SIMD3<Float>(from), Float(1 - 0.25 * (outer?.order ?? 0))), SIMD4(SIMD3<Float>(to), Float(1 - 0.25 * (inner?.order ?? 0))))
        return (g, eye, look)
    }

    init(device: MTLDevice, shaders: URL, kind: Kind) throws {
        self.device = device; self.kind = kind; queue = device.makeCommandQueue()!
        let worlds = shaders.deletingLastPathComponent().appendingPathComponent("Worlds.metal")
        let library = try device.makeLibrary(source: String(contentsOf: shaders, encoding: .utf8) + "\n" + String(contentsOf: worlds, encoding: .utf8), options: nil)
        func kernel(_ name: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: library.makeFunction(name: name)!) }
        (conceive, quickenState, census) = (try kernel("conceive"), try kernel("quicken"), try kernel("census"))
        (columns, rows, whole_, tradeState, bear, weigh) = (try kernel("columns"), try kernel("rows"), try kernel("whole"), try kernel("trade"), try kernel("bear"), try kernel("weigh")); weight = device.makeBuffer(length: 16, options: .storageModeShared)!
        (view, bright, develop, sow, react) = (try kernel(kind.rawValue), try kernel("bright"), try kernel("develop"), try kernel("sow"), try kernel("react"))
        if kind == .cathedral { place = SIMD3(1.2, 0.4, 0.8) }
        if kind == .threshold { place = SIMD3(0.45, 0.52, 0); heading = simd_normalize(SIMD3(0.15, 0.05, 1)) }
    }

    /// How far the wall is, as the eye feels it. The same laws as in Worlds.metal, without what is fine.
    private func clearance(_ p: SIMD3<Double>, _ t: Double) -> Double {
        func gyroid(_ p: SIMD3<Double>) -> Double { sin(p.x) * cos(p.y) + sin(p.y) * cos(p.z) + sin(p.z) * cos(p.x) }
        if kind == .cathedral {
            let q = p + 0.35 * SIMD3(sin(0.41 * p.y), sin(0.41 * p.z + 1), sin(0.41 * p.x + 2)), way = 0.5 + 0.5 * sin(0.11 * p.z + 0.07 * p.x)
            let m = gyroid(q) * (1 - 0.45 * way) + 0.9 * (cos(q.x) + cos(q.y) + cos(q.z)) * 0.45 * way
            return (abs(m) - 0.3) / 1.75
        }
        var q = p, scale = 1.0; let s = fold(t)
        for _ in 0..<7 {
            q = SIMD3(-1, -1, -1) + 2 * simd_fract(0.5 * q + 0.5); let k = s / max(simd_dot(q, q), 0.02); q *= k; scale *= k
        }
        return 0.25 * abs(q.y) / scale
    }
    /// The size of the spheres that turn space inside out. As it changes so does all of that world.
    private func fold(_ t: Double) -> Double { 1.13 + 0.13 * sin(0.105 * t - 0.6) }

    /// Looks about, prefers what is open and what lies ahead, and turns there without haste.
    private func walk(by dt: Double, time: Double) {
        let far = kind == .cathedral ? 7.0 : 1.4, least = kind == .cathedral ? 0.05 : 0.004
        var best = heading, most = -1e9
        for i in 0..<40 {
            let c = 1 - 0.9 * (Double(i) + 0.5) / 40, a = Double(i) * 2.399963, r = (1 - c * c).squareRoot(), side = simd_normalize(simd_cross(heading, over)), up = simd_cross(side, heading)
            let way = heading * c + side * r * cos(a) + up * r * sin(a); var s = least * 2, narrow = far
            while s < far { let d = clearance(place + way * s, time); if d < least { break }; narrow = min(narrow, d); s += max(d * 0.8, least) }
            let worth = min(s, far) / far * (0.35 + 0.65 * c) + narrow / far * 1.5
            if worth > most { most = worth; best = way }
        }
        let drawn = interest ?? heading; interest = simd_normalize(drawn + (best - drawn) * (1 - exp(-dt * 0.5)))
        heading = simd_normalize(heading + (interest! - heading) * (1 - exp(-dt * 0.6)))
        let side = simd_normalize(simd_cross(heading, over)); over = simd_normalize(simd_cross(side, heading))
        let room = clearance(place, time), e = least
        let away = SIMD3(clearance(place + SIMD3(e, 0, 0), time) - room, clearance(place + SIMD3(0, e, 0), time) - room, clearance(place + SIMD3(0, 0, e), time) - room) / e
        let pace = kind == .cathedral ? 0.42 : min(max(room * 2.2, 0.03), 0.13)
        let wanted = kind == .cathedral ? 0.42 : 0.05
        push += (away * max(0, wanted - room) * pace * 2.2 / wanted - push) * (1 - exp(-dt * 3))
        place += (heading * pace + push) * dt; walked += pace * dt
    }

    private func texture(_ name: String, _ w: Int, _ h: Int) -> MTLTexture {
        if let old = targets[name], old.width == w, old.height == h { return old }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private; let made = device.makeTexture(descriptor: d)!; targets[name] = made; return made
    }

    /// Lets the world live for `dt` seconds. Draws nothing.
    func live(from time: Double, by dt: Double, commands: MTLCommandBuffer) {
        if kind == .cathedral || kind == .threshold { walk(by: dt, time: time) }
        guard kind == .birth || kind == .journey else { return }
        let encoder = commands.makeComputeCommandEncoder()!, all = MTLSize(width: side, height: side, depth: side), group = MTLSize(width: 8, height: 8, depth: 8)
        var s = Soup(side: UInt32(side))
        if kind == .journey {
            // Each time one comes to a new heart, seeds wake there, and are not those of the last time.
            let level = Int(whole(time + dt)); s.gate = SIMD4(SIMD3<Float>(Self.entry(level)), 1)
            if level != self.level {
                self.level = level; steps = 0; fresh = true; buds = 8
                // What comes to be takes after what was, and differs from it by what has happened there: the state in which life stands, and how well the last one throve.
                let m = (own ?? outer)?.matter ?? SIMD3(0.31, 0.37, 0.32), throve = own == nil ? 0 : mass / 0.02 - 0.9
                func chance(_ k: Double) -> Double { ((m.x * 7919 + m.y * 104729 * k) * k).truncatingRemainder(dividingBy: 1) }
                for i in 0..<4 { kin[i] = Float((Double(kin[i]) + 0.55 * (chance(1 + 0.37 * Double(i)) - 0.5) + (i == 1 ? 0.12 * throve : 0) + 2).truncatingRemainder(dividingBy: 1)) }
                heirs[level] = kin; heirs[level - 3] = nil
                // What was within is now about us, with all it remembers. What is within now has yet to be conceived.
                outer = inner ?? spirit(1.7, encoder, side: 192, spread: 4); own = spirit(Float(6.283 * chance(2.11)), encoder, side: 128, spread: 4, parent: outer, reach: Self.ownReach)
                inner = spirit(Float(6.283 * chance(3.07)), encoder, side: 192, spread: 4, parent: own, reach: Self.innerReach)
            }
            s.kin = kin; s.seeds = 8; s.born = 0
            for body in [outer!, own!, inner!] { live(body, by: dt, spread: 4, encoder) }
            trade(outer!, own!, reach: Self.ownReach, by: dt, encoder); trade(own!, inner!, reach: Self.innerReach, by: dt, encoder)
        }
        if soup.isEmpty || fresh {
            fresh = false
            if soup.isEmpty {
            let d = MTLTextureDescriptor(); d.textureType = .type3D; d.pixelFormat = .rgba16Float; (d.width, d.height, d.depth) = (side, side, side); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
            soup = [device.makeTexture(descriptor: d)!, device.makeTexture(descriptor: d)!]
            }
            encoder.setComputePipelineState(sow); encoder.setTexture(soup[0], index: 0); encoder.setBytes(&s, length: MemoryLayout<Soup>.stride, index: 0); encoder.dispatchThreads(all, threadsPerThreadgroup: group)
        }
        if kind == .journey, steps > 0 {
            mass = Double(weight.contents().load(as: Float.self)) / Double(side * side * side)
            var (a, b) = (5, 8); while b < 233, mass >= Self.unit * Double(a + b) { (a, b) = (b, a + b) }
            if b > buds {
                s.born = UInt32(buds); s.seeds = UInt32(b); encoder.setComputePipelineState(bear); encoder.setTexture(soup[steps % 2], index: 0); encoder.setBytes(&s, length: MemoryLayout<Soup>.stride, index: 0)
                encoder.dispatchThreads(threads(32, 32, 32 * (b - buds)), threadsPerThreadgroup: group); buds = b
            }
        }
        encoder.setComputePipelineState(react)
        if let own { encoder.setTexture(own.now, index: 2) }
        let until = Int((kind == .journey ? whole(time + dt).truncatingRemainder(dividingBy: 1) * 44 : time + dt) * stepsPerSecond)
        while steps < until {
            s.time = Float(steps); encoder.setBytes(&s, length: MemoryLayout<Soup>.stride, index: 0); encoder.setTexture(soup[steps % 2], index: 0); encoder.setTexture(soup[(steps + 1) % 2], index: 1)
            encoder.dispatchThreads(all, threadsPerThreadgroup: group); steps += 1
        }
        if kind == .journey { count(soup[steps % 2], by: weigh, into: weight, encoder) }
        encoder.endEncoding()
    }

    func draw(at time: Double, into output: MTLTexture, commands: MTLCommandBuffer) {
        let w = Int(Double(output.width) * supersampling), h = Int(Double(output.height) * supersampling)
        var f = FrameData(), eye = place, forward = heading, up = over, angle = 1.0, look: Look
        switch kind {
        case .flower:
            eye = SIMD3(0.10 * sin(0.11 * time), 0.10 * cos(0.083 * time), 1.0); forward = simd_normalize(SIMD3(0.10 * sin(0.047 * time + 1), 0.08 * sin(0.061 * time), 0) - eye); up = SIMD3(0, 1, 0); angle = 1.15
            // Two florets a second are born in the deep. Each step of the law is one turn by the golden angle, so whole numbers may be dropped.
            f.twistB = Float((2.4 * time).rounded(.down).truncatingRemainder(dividingBy: 4096)); let born = 2.4 * time, whole = born.rounded(.down); f.base = Float(born - whole); f.phase = Float((whole * 2.399963229728653).remainder(dividingBy: 2 * .pi))
            look = Look(reach: 3, haze: 0.42, near: 0.05, air: SIMD3(0.0010, 0.0045, 0.0065), glow: 9, key: 1.05)
        case .cathedral:
            f.base = 9.5 + Float(2.5 * sin(0.21 * time)); angle = 1.2; look = Look(reach: 22, haze: 0.13, near: 0.12, air: SIMD3(0.0018, 0.0078, 0.0100), glow: 7, key: 1.2)
        case .threshold:
            f.twistA = Float(fold(time)); angle = 1.2; look = Look(reach: 5, haze: 0.75, near: 0.012, air: SIMD3(0.0025, 0.0060, 0.0110), glow: 45, key: 1.1)
        case .journey: angle = 1.15; look = Look(reach: 0, haze: 0, near: 0, air: SIMD3(0.0016, 0.0056, 0.0085), glow: Float(Self.smooth(0, 0.05, whole(time).truncatingRemainder(dividingBy: 1))), key: 1.05)
        case .birth:
            let round = 0.035 * time, far = 1.05 + 0.55 * min(time / 34, 1); eye = SIMD3(sin(round), 0.28 * sin(0.05 * time), cos(round)) * far; forward = simd_normalize(SIMD3(0.12 * sin(0.04 * time), 0.05, 0) - eye); up = SIMD3(0, 1, 0); angle = 1.0
            look = Look(reach: 3, haze: 0.9, near: 0.02, air: SIMD3(0.0014, 0.0058, 0.0078), glow: 0.5, key: 0.72)
        }
        var passage = Passage(foldOut: 1, foldIn: 1, clearOut: 0, clearIn: 0, haze: 1, small: 1, hueOut: 0, hueIn: 0)
        if kind == .journey { (passage, eye, forward) = self.passage(at: time); up = SIMD3(0.10 * sin(0.05 * time), 1, 0) }
        let right = simd_normalize(simd_cross(forward, up)), top = simd_cross(right, forward), focal = 1 / tan(angle / 2)
        func four(_ v: SIMD3<Double>) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), 0) }
        (f.eye, f.right, f.up, f.forward) = (four(eye), four(right), four(top), four(forward))
        (f.focal, f.height, f.aspect, f.time, f.size) = (Float(focal), Float(h), Float(w) / Float(h), Float(time), SIMD2(UInt32(w), UInt32(h))); f.bloom = 0.22; f.exposure = 1.35
        func run(_ p: MTLComputePipelineState, _ textures: [MTLTexture]) {
            let c = commands.makeComputeCommandEncoder()!, size = p === view ? textures[0] : textures.last!
            c.setComputePipelineState(p); c.setBytes(&f, length: MemoryLayout<FrameData>.stride, index: 0); c.setBytes(&look, length: MemoryLayout<Look>.stride, index: 1); c.setBytes(&passage, length: MemoryLayout<Passage>.stride, index: 2)
            for (i, t) in textures.enumerated() { c.setTexture(t, index: i) }
            c.dispatchThreads(MTLSize(width: size.width, height: size.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); c.endEncoding()
        }
        let color = texture("color", w, h), half = texture("half", w / 4, h / 4), eighth = texture("eighth", w / 16, h / 16), glow = texture("glow", w / 4, h / 4), halo = texture("halo", w / 16, h / 16)
        run(view, kind == .journey ? [color, soup[steps % 2], outer!.now, inner!.now, own!.now] : kind == .birth ? [color, soup[steps % 2]] : [color]); run(bright, [color, half]); run(bright, [half, eighth])
        MPSImageGaussianBlur(device: device, sigma: Float(h) / 4 * 0.008).encode(commandBuffer: commands, sourceTexture: half, destinationTexture: glow)
        MPSImageGaussianBlur(device: device, sigma: Float(h) / 16 * 0.05).encode(commandBuffer: commands, sourceTexture: eighth, destinationTexture: halo)
        run(develop, [color, glow, halo, output])
    }
}
