import Foundation
import Metal
import MetalPerformanceShaders
import simd

/// What the eye does. The world has no size: `depth` is the logarithm of how far in one is, and may rise or fall for ever.
struct Journey {
    var depth = 40.0, time = 0.0
    /// Logarithms a second: above zero inward, below zero outward.
    var pace = 0.13

    mutating func advance(by dt: Double) { depth += pace * dt; time += dt }
}

struct FrameData {
    var viewProjection = matrix_identity_float4x4
    var eye = SIMD4<Float>(), right = SIMD4<Float>(), up = SIMD4<Float>(), forward = SIMD4<Float>()
    var focal: Float = 1, height: Float = 1, aspect: Float = 1, time: Float = 0
    var base: Float = 0, phase: Float = 0, twistA: Float = 0, twistB: Float = 0
    var firstNode: Int32 = 0, firstV: Float = 0, spacing: Float = 0, flow: Float = 0
    var focus: Float = 1, aperture: Float = 0.005, exposure: Float = 1.25, headroom: Float = 1
    var size = SIMD2<UInt32>(), bloom: Float = 0.35, taps: Float = 110
}

/// Grows all that can be seen anew for each frame, on the GPU, and draws it. Nothing is stored, so there is nothing to run out of.
final class World {
    static let phi = (1 + 5.0.squareRoot()) / 2
    /// Turns of the golden spiral for each logarithm of its size: a quarter turn for each φ.
    static let winding = Double.pi / (2 * log(phi))
    private struct Expansion { var capacity: UInt32, leastPixels: Float }
    private struct Order { var capacity, strands, vertices: UInt32 }
    private struct Bundle { var strands, left, segments: UInt32, girth: Float }
    private struct Level { let fronds, count, dispatch, draw: MTLBuffer, bundle: Bundle, capacity: Int, leastPixels: Float }

    let device: MTLDevice, queue: MTLCommandQueue
    private let expand, order, lens, bright, develop: MTLComputePipelineState, lines: MTLRenderPipelineState, depthState: MTLDepthStencilState
    private var levels: [Level] = [], targets: [String: MTLTexture] = [:]
    /// `taps` are those of the lens; `detail` is the share of the full number of steps along a line.
    var supersampling = 1.0, taps = 110, detail = 1.0
    private(set) var counts: [Int] = []

    init(device: MTLDevice, shaders: URL, outputFormat: MTLPixelFormat) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        let library = try device.makeLibrary(source: String(contentsOf: shaders, encoding: .utf8), options: nil)
        func kernel(_ name: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: library.makeFunction(name: name)!) }
        (expand, order, lens, bright, develop) = (try kernel("expand"), try kernel("order"), try kernel("lens"), try kernel("bright"), try kernel("develop"))
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "line"); d.fragmentFunction = library.makeFunction(name: "tissue")
        d.colorAttachments[0].pixelFormat = .rgba16Float; d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = 4; d.isAlphaToCoverageEnabled = true
        lines = try device.makeRenderPipelineState(descriptor: d)
        let z = MTLDepthStencilDescriptor(); z.depthCompareFunction = .greater; z.isDepthWriteEnabled = true
        depthState = device.makeDepthStencilState(descriptor: z)!
        // Strands wind both ways round each spiral, in neighbouring Fibonacci numbers, as the seeds of a flower do.
        let shapes: [(Int, Bundle, Float)] = [
            (1, Bundle(strands: 34, left: 13, segments: 1400, girth: 0.0042), 0),
            (64, Bundle(strands: 34, left: 13, segments: 700, girth: 0.0050), 3),
            (4096, Bundle(strands: 21, left: 8, segments: 600, girth: 0.0070), 2.5),
            (120_000, Bundle(strands: 8, left: 3, segments: 180, girth: 0.011), 2),
            (900_000, Bundle(strands: 3, left: 1, segments: 60, girth: 0.018), 2)
        ]
        for (capacity, bundle, least) in shapes {
            func buffer(_ length: Int, _ mode: MTLResourceOptions = .storageModeShared) -> MTLBuffer { device.makeBuffer(length: length, options: mode)! }
            levels.append(Level(fronds: buffer(capacity * 96, capacity == 1 ? .storageModeShared : .storageModePrivate), count: buffer(16), dispatch: buffer(16), draw: buffer(16),
                                bundle: bundle, capacity: capacity, leastPixels: least))
        }
    }

    private func texture(_ name: String, _ format: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int = 1) -> MTLTexture {
        if let old = targets[name], old.width == w, old.height == h { return old }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead, .shaderWrite]; d.storageMode = .private
        if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples; d.usage = .renderTarget; d.storageMode = .memoryless }
        let made = device.makeTexture(descriptor: d)!; targets[name] = made; return made
    }

    func frame(_ j: Journey, width: Int, height: Int, headroom: Float) -> FrameData {
        var f = FrameData(); let t = j.time, spacing = log(Self.phi) / 3
        func rest(_ x: Double) -> Float { Float(x.remainder(dividingBy: 2 * .pi)) }
        (f.base, f.phase) = (Float(j.depth.truncatingRemainder(dividingBy: 10240)), rest(Self.winding * j.depth))
        (f.twistA, f.twistB) = (rest(2.1 * j.depth), rest(-1.3 * j.depth))
        let first = ((j.depth - 3.4) / spacing).rounded(.up)
        (f.firstNode, f.firstV, f.spacing) = (Int32(truncatingIfNeeded: Int(first)), Float(first * spacing - j.depth), Float(spacing))
        // The eye turns nearly with the spiral, so that what is seen unrolls slowly.
        let round = Self.winding * j.depth * 0.93 + 0.031 * t, lift = 0.75 + 0.45 * sin(0.043 * t + 0.6), far = 1.45 + 0.4 * sin(0.057 * t)
        let eye = SIMD3<Double>(cos(round) * cos(lift), sin(round) * cos(lift), sin(lift)) * far
        let aim = SIMD3<Double>(0.16 * sin(0.071 * t), 0.16 * cos(0.053 * t), 0.12 * sin(0.037 * t + 1))
        let forward = simd_normalize(aim - eye), lean = 0.35 * sin(0.029 * t)
        var right = simd_normalize(simd_cross(forward, SIMD3(0, 0, 1))), up = simd_cross(right, forward)
        (right, up) = (cos(lean) * right + sin(lean) * up, cos(lean) * up - sin(lean) * right)
        let focal = 1 / tan(0.5 * 0.95), aspect = Double(width) / Double(height), near = 0.004
        func four(_ v: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(w)) }
        let x = four(right * focal / aspect, -simd_dot(right, eye) * focal / aspect), y = four(up * focal, -simd_dot(up, eye) * focal), w = four(forward, -simd_dot(forward, eye))
        f.viewProjection = float4x4(rows: [x, y, SIMD4(0, 0, 0, Float(near)), w])
        (f.eye, f.right, f.up, f.forward) = (four(eye, 1), four(right), four(up), four(forward))
        (f.focal, f.height, f.aspect, f.time) = (Float(focal), Float(height), Float(aspect), Float(t))
        f.taps = Float(taps)
        (f.focus, f.headroom, f.size) = (Float(simd_distance(eye, aim)) * 0.86, headroom, SIMD2(UInt32(width), UInt32(height)))
        return f
    }

    private func steps(_ level: Level) -> UInt32 { UInt32(Double(level.bundle.segments) * detail) }

    func draw(_ j: Journey, into output: MTLTexture, commands: MTLCommandBuffer, headroom: Float = 1) {
        let w = Int(Double(output.width) * supersampling), h = Int(Double(output.height) * supersampling)
        var f = frame(j, width: w, height: h, headroom: headroom)
        let length = MemoryLayout<FrameData>.stride
        counts = levels.map { Int($0.count.contents().load(as: UInt32.self)) }
        let root = levels[0].fronds.contents().bindMemory(to: SIMD4<Float>.self, capacity: 6)
        (root[0], root[1], root[2], root[3]) = (SIMD4(0, 0, 0, 1), SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0))
        root[4] = SIMD4(0.42, Float(Self.winding), 0.17, 0.3)
        let tail = levels[0].fronds.contents().advanced(by: 80)
        tail.storeBytes(of: 1618, as: UInt32.self); tail.storeBytes(of: 0, toByteOffset: 4, as: UInt32.self)
        tail.storeBytes(of: 1, toByteOffset: 8, as: Float.self); tail.storeBytes(of: 0, toByteOffset: 12, as: Float.self)

        let blit = commands.makeBlitCommandEncoder()!
        for level in levels { blit.fill(buffer: level.count, range: 0..<16, value: 0) }
        blit.fill(buffer: levels[0].count, range: 0..<1, value: 1); blit.endEncoding()
        let c = commands.makeComputeCommandEncoder()!
        for (i, level) in levels.enumerated() {
            if i > 0 {
                let from = levels[i - 1]; var e = Expansion(capacity: UInt32(level.capacity), leastPixels: level.leastPixels * Float(h) / 1620)
                c.setComputePipelineState(expand)
                c.setBytes(&f, length: length, index: 0); c.setBuffer(from.fronds, offset: 0, index: 1); c.setBuffer(from.count, offset: 0, index: 2)
                c.setBuffer(level.fronds, offset: 0, index: 3); c.setBuffer(level.count, offset: 0, index: 4); c.setBytes(&e, length: 8, index: 5)
                c.dispatchThreadgroups(indirectBuffer: from.dispatch, indirectBufferOffset: 0, threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
            }
            var o = Order(capacity: UInt32(level.capacity), strands: level.bundle.strands, vertices: 2 * (steps(level) + 1))
            c.setComputePipelineState(order)
            c.setBuffer(level.count, offset: 0, index: 0); c.setBuffer(level.dispatch, offset: 0, index: 1); c.setBuffer(level.draw, offset: 0, index: 2); c.setBytes(&o, length: 12, index: 3)
            c.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        }
        c.endEncoding()

        let color = texture("color", .rgba16Float, w, h), depth = texture("depth", .depth32Float, w, h), pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture("color4", .rgba16Float, w, h, samples: 4); pass.colorAttachments[0].resolveTexture = color
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .multisampleResolve; pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0015, green: 0.0056, blue: 0.0074, alpha: 1)
        pass.depthAttachment.texture = texture("depth4", .depth32Float, w, h, samples: 4); pass.depthAttachment.resolveTexture = depth
        pass.depthAttachment.loadAction = .clear; pass.depthAttachment.clearDepth = 0; pass.depthAttachment.storeAction = .multisampleResolve; pass.depthAttachment.depthResolveFilter = .max
        let r = commands.makeRenderCommandEncoder(descriptor: pass)!
        r.setRenderPipelineState(lines); r.setDepthStencilState(depthState)
        r.setVertexBytes(&f, length: length, index: 0); r.setFragmentBytes(&f, length: length, index: 0)
        for level in levels {
            var bundle = level.bundle; bundle.segments = steps(level)
            r.setVertexBuffer(level.fronds, offset: 0, index: 1); r.setVertexBytes(&bundle, length: 16, index: 2)
            r.drawPrimitives(type: .triangleStrip, indirectBuffer: level.draw, indirectBufferOffset: 0)
        }
        r.endEncoding()

        func run(_ p: MTLComputePipelineState, _ textures: [MTLTexture], _ into: MTLTexture) {
            let c = commands.makeComputeCommandEncoder()!
            c.setComputePipelineState(p); c.setBytes(&f, length: length, index: 0)
            for (i, t) in (textures + [into]).enumerated() { c.setTexture(t, index: i) }
            c.dispatchThreads(MTLSize(width: into.width, height: into.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)); c.endEncoding()
        }
        let soft = texture("soft", .rgba16Float, w, h), half = texture("half", .rgba16Float, w / 4, h / 4), eighth = texture("eighth", .rgba16Float, w / 16, h / 16)
        let glow = texture("glow", .rgba16Float, w / 4, h / 4), halo = texture("halo", .rgba16Float, w / 16, h / 16)
        run(lens, [color, depth], soft); run(bright, [soft], half); run(bright, [half], eighth)
        MPSImageGaussianBlur(device: device, sigma: Float(h) / 4 * 0.008).encode(commandBuffer: commands, sourceTexture: half, destinationTexture: glow)
        MPSImageGaussianBlur(device: device, sigma: Float(h) / 16 * 0.05).encode(commandBuffer: commands, sourceTexture: eighth, destinationTexture: halo)
        run(develop, [soft, glow, halo], output)
    }
}
