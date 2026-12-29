import Metal
import simd
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// A path tracer for living tissue, see Light.metal. Give it meshes and where they stand, a camera and lamps, and it makes stills and films.
final class Light {
    struct Body { var place, normal, flesh, glow, corner: MTLBuffer; var corners: Int, places: Int, kind: UInt32 = 0, was: MTLBuffer? = nil }          // triangles: `corners` counts them
    struct Placed { var turn = matrix_identity_float4x4, tint = SIMD4<Float>(1, 1, 1, 1); var mesh: UInt32 = 0, first: UInt32 = 0, unused1: UInt32 = 0, unused2: UInt32 = 0 }
    struct Lamp { var place: SIMD4<Float>, light: SIMD4<Float> }
    struct Scene {
        var eye = SIMD4<Float>(0, 0, 3, 0), right = SIMD4<Float>(1, 0, 0, 0), up = SIMD4<Float>(0, 1, 0, 0), ahead = SIMD4<Float>(0, 0, -1, 0), skyLow = SIMD4<Float>(0.004, 0.004, 0.006, 0), skyHigh = SIMD4<Float>(0.012, 0.016, 0.026, 0)
        var width: UInt32 = 0, height: UInt32 = 0, first: UInt32 = 0, count: UInt32 = 0, lamps: UInt32 = 0, bounces: UInt32 = 5, seed: UInt32 = 0, wander: UInt32 = 96
        var focal: Float = 2.4, lens: Float = 0, focus: Float = 3, reach: Float = 1e4, film: Float = 0, coat: Float = 1.42, rough: Float = 0.30, haze: Float = 0; var hazeTint = SIMD4<Float>()
        mutating func look(from e: SIMD3<Float>, at a: SIMD3<Float>, up u: SIMD3<Float> = SIMD3(0, 1, 0)) { let f = simd_normalize(a - e), r = simd_normalize(simd_cross(f, u)), v = simd_cross(r, f); eye = SIMD4(e, 0); ahead = SIMD4(f, 0); right = SIMD4(r, 0); up = SIMD4(v, 0); focus = simd_length(a - e) }
    }
    struct Print { var exposure: Float = 1, bloom: Float = 0.05, contrast: Float = 1.18, colour: Float = 1.18, edge: Float = 0.25, unused0: Float = 0, unused1: Float = 0, unused2: Float = 0 }
    private struct Calm { var stride: Int32, bright: Float, turn: Float, flesh: Float }
    private struct Mesh { var place, normal, flesh, glow, corner, was: UInt64; var kind: UInt32, pad: UInt32 = 0 }

    let device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary; let width: Int, height: Int
    private let trace, settle, shrink, develop: MTLComputePipelineState; private var bodies: [Body] = [], shapes: [MTLAccelerationStructure] = [], world: MTLAccelerationStructure?, spare: MTLBuffer?, meshes, placed, lampBuffer: MTLBuffer?; private var count = 0
    fileprivate var sum, guide, skin, spread, calmA, calmB, out: MTLTexture!, soft: [MTLTexture] = []
    var scene = Scene(), print = Print(), lamps: [Lamp] = []; private(set) var seconds = 0.0, traced = 0.0; var rawSum: MTLTexture { sum }
    /// Mean colour of the light in the last picture.
    func mean() -> SIMD3<Float> { let t = soft[5], b = device.makeBuffer(length: t.width * t.height * 16, options: .storageModeShared)!, c = queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!; e.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: t.width * 16, destinationBytesPerImage: t.width * t.height * 16); e.endEncoding(); wait(c); let p = b.at(SIMD4<Float>.self); var s = SIMD3<Float>.zero; for i in 0..<t.width * t.height { s += p[i].xyz }; return s / Float(t.width * t.height) }
    /// Mean brightness of the last picture before it was developed, from its smallest copy.
    func brightness() -> Float { let t = soft[5], b = device.makeBuffer(length: t.width * t.height * 16, options: .storageModeShared)!, c = queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!; e.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: t.width * 16, destinationBytesPerImage: t.width * t.height * 16); e.endEncoding(); wait(c); let p = b.at(SIMD4<Float>.self); var s: Float = 0; for i in 0..<t.width * t.height { s += log(max(0.3 * p[i].x + 0.6 * p[i].y + 0.1 * p[i].z, 1e-6)) }; return exp(s / Float(t.width * t.height)) }

    init(device: MTLDevice = MTLCreateSystemDefaultDevice()!, width: Int, height: Int, shader: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Light.metal")) throws {
        self.device = device; queue = device.makeCommandQueue()!; (self.width, self.height) = (width, height); let o = MTLCompileOptions(); o.languageVersion = .version3_2; library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: o)
        let l = library; func k(_ n: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: l.makeFunction(name: n)!) }; (trace, settle, shrink, develop) = (try k("trace"), try k("settle"), try k("shrink"), try k("develop"))
        func t(_ w: Int, _ h: Int, _ f: MTLPixelFormat, shared: Bool = false) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(w, 1), height: max(h, 1), mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = shared ? .shared : .private; return device.makeTexture(descriptor: d)! }
        (sum, guide, skin) = (t(width, height, .rgba32Float), t(width, height, .rgba32Float), t(width, height, .rgba32Float)); spread = t(width, height, .rgba32Float); (calmA, calmB) = (t(width, height, .rgba32Float), t(width, height, .rgba32Float)); out = t(width, height, .rgba8Unorm, shared: true); soft = (1...6).map { t(width >> $0, height >> $0, .rgba32Float) }
    }
    @discardableResult private func wait(_ c: MTLCommandBuffer) -> Double { c.commit(); c.waitUntilCompleted(); if let e = c.error { fatalError("\(e)") }; let s = c.gpuEndTime - c.gpuStartTime; Quiet.rest(s); return s }
    private var last = 0.0; private var cut: [Int] = []; private var slices = 8
    /// Takes a mesh, and returns its number. Give a `number` to put another in its place.
    @discardableResult func add(_ b: Body, as number: Int? = nil) -> Int {
        if let number { bodies[number] = b } else { bodies.append(b) }; shapes = []; cut = []     // one body only: it is cut into slices one behind the other, each with a tree of its own
        let most = max(1 << 18, min(8_000_000, Int(Quiet.piece / (Quiet.rate["tree"] ?? 1.5e-8)))), n = (b.corners + most - 1) / most; for i in 0..<max(n, 1) { let from = b.corners / max(n, 1) * i, to = i == n - 1 ? b.corners : b.corners / n * (i + 1)
            let g = MTLAccelerationStructureTriangleGeometryDescriptor(); g.vertexBuffer = b.place; g.vertexStride = 12; g.vertexFormat = .float3; g.indexBuffer = b.corner; g.indexBufferOffset = from * 12; g.indexType = .uint32; g.triangleCount = to - from; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]
            shapes.append(build(d)); cut.append(from); if to - from > 1 << 18 { Quiet.rate["tree"] = max(last / Double(to - from), (Quiet.rate["tree"] ?? 0) * 0.9) } }; return number ?? bodies.count - 1
    }
    private func build(_ d: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
        let z = device.accelerationStructureSizes(descriptor: d), s = device.makeAccelerationStructure(size: z.accelerationStructureSize)!; if (spare?.length ?? 0) < z.buildScratchBufferSize { spare = device.makeBuffer(length: max(z.buildScratchBufferSize, 1 << 20), options: .storageModePrivate)! }
        let c = queue.makeCommandBuffer()!, e = c.makeAccelerationStructureCommandEncoder()!; e.build(accelerationStructure: s, descriptor: d, scratchBuffer: spare!, scratchBufferOffset: 0); e.endEncoding(); last = wait(c); return s
    }
    var has: Bool { !bodies.isEmpty }
    func place(_ one: [Placed]) {
        let all = shapes.indices.map { i in var q = one[0]; q.mesh = 0; q.first = UInt32(cut[i]); return q }
        count = all.count; let b = device.makeBuffer(length: MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride * max(count, 1), options: .storageModeShared)!, p = b.contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self, capacity: count)
        for (i, q) in all.enumerated() { var x = MTLAccelerationStructureInstanceDescriptor(); x.accelerationStructureIndex = UInt32(i); x.mask = 255; x.options = [.opaque]; let t = q.turn; func c(_ v: SIMD4<Float>) -> MTLPackedFloat3 { MTLPackedFloat3Make(v.x, v.y, v.z) }; x.transformationMatrix = MTLPackedFloat4x3(columns: (c(t.columns.0), c(t.columns.1), c(t.columns.2), c(t.columns.3))); p[i] = x }
        let d = MTLInstanceAccelerationStructureDescriptor(); d.instancedAccelerationStructures = shapes; d.instanceCount = count; d.instanceDescriptorBuffer = b; world = build(d); placed = device.makeBuffer(bytes: all, length: MemoryLayout<Placed>.stride * count, options: .storageModeShared)
        let m = bodies.map { Mesh(place: $0.place.gpuAddress, normal: $0.normal.gpuAddress, flesh: $0.flesh.gpuAddress, glow: $0.glow.gpuAddress, corner: $0.corner.gpuAddress, was: $0.was?.gpuAddress ?? $0.place.gpuAddress, kind: $0.kind) }; meshes = device.makeBuffer(bytes: m, length: MemoryLayout<Mesh>.stride * m.count, options: .storageModeShared)
    }
    /// Lets `samples` paths start in each pixel, and develops the picture.
    func render(samples: Int, calm: Int = 0, seed: Int = 0, clear: Remember? = nil) {
        let began = Date(); scene.width = UInt32(width); scene.height = UInt32(height); scene.lamps = UInt32(lamps.count); scene.seed = UInt32(seed); let l = lamps.isEmpty ? [Lamp(place: .zero, light: .zero)] : lamps; lampBuffer = device.makeBuffer(bytes: l, length: MemoryLayout<Lamp>.stride * l.count, options: .storageModeShared)
        Quiet.pieces("trace", samples * height, grain: 8, first: 128) { at, k in          // rows of the picture, one sample after the other; several whole samples at once when they are quick
            var used = 0, took = 0.0; while used < k { let row = (at + used) % height, whole = row == 0 && k - used >= height, rows = whole ? height : min(height - row, k - used), n = whole ? min((k - used) / height, 8) : 1
                scene.first = UInt32((at + used) / height); scene.count = UInt32(n); let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(trace); for (i, t) in [sum!, guide!, skin!, spread!].enumerated() { e.setTexture(t, index: i) }; e.setBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0); e.setAccelerationStructure(world, bufferIndex: 1); for (i, b) in [meshes, placed, lampBuffer].enumerated() { e.setBuffer(b, offset: 0, index: i + 2) }; var from = SIMD2<UInt32>(0, UInt32(row)); e.setBytes(&from, length: 8, index: 5)
                e.useResources(shapes, usage: .read); e.useResources(bodies.flatMap { [$0.place, $0.normal, $0.flesh, $0.glow, $0.corner] + ($0.was.map { [$0] } ?? []) }, usage: .read); e.dispatchThreads(MTLSize(width: width, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); e.endEncoding(); took += wait(c); used += rows * n }
            return took }
        traced = Date().timeIntervalSince(began); if let clear { let c = queue.makeCommandBuffer()!; clear.encode(c, self) { e in e.setBytes(&self.scene, length: MemoryLayout<Scene>.stride, index: 0); e.setAccelerationStructure(self.world, bufferIndex: 1); e.setBuffer(self.meshes, offset: 0, index: 2); e.setBuffer(self.placed, offset: 0, index: 3); e.useResources(self.shapes, usage: .read); e.useResources(self.bodies.flatMap { [$0.place, $0.normal, $0.flesh, $0.glow, $0.corner] + ($0.was.map { [$0] } ?? []) }, usage: .read) }; wait(c) }
        let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!, all = MTLSize(width: width, height: height, depth: 1), g = MTLSize(width: 8, height: 8, depth: 1); var last = clear?.done ?? sum!
        for i in 0..<calm { let to = i % 2 == 0 ? calmA! : calmB!; var k = Calm(stride: Int32(1 << i), bright: 2.0 * Float(1 << i), turn: 12, flesh: 60); e.setComputePipelineState(settle); for (n, t) in [last, to, guide!, skin!].enumerated() { e.setTexture(t, index: n) }; e.setBytes(&k, length: MemoryLayout<Calm>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); last = to }
        e.setComputePipelineState(shrink); var from = last; for t in soft { e.setTexture(from, index: 0); e.setTexture(t, index: 1); e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: g); from = t }
        e.setComputePipelineState(develop); e.setTexture(last, index: 0); e.setTexture(out, index: 1); e.setTextures(soft, range: 2..<8); e.setBytes(&print, length: MemoryLayout<Print>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); e.endEncoding(); wait(c); seconds = Date().timeIntervalSince(began)
    }
    /// The light found in one pixel, before it is developed.
    func raw(_ x: Int, _ y: Int) -> SIMD3<Float> { let b = device.makeBuffer(length: 16, options: .storageModeShared)!, c = queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!; e.copy(from: sum, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0), sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: 16, destinationBytesPerImage: 16); e.endEncoding(); wait(c); let v = b.contents().load(as: SIMD4<Float>.self); return SIMD3(v.x, v.y, v.z) / v.w }
    func image() -> CGImage { var b = [UInt8](repeating: 0, count: width * height * 4); out.getBytes(&b, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0); return CGContext(data: &b, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()! }
    /// Writes a .png or .jpg.
    func save(_ path: String) { let png = path.hasSuffix("png"), d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, (png ? UTType.png : .jpeg).identifier as CFString, 1, nil)!; CGImageDestinationAddImage(d, image(), [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary); CGImageDestinationFinalize(d) }

    /// Takes the grain out: see `remember` and `soften` in Light.metal.
    final class Remember {
        struct Then { var right, up, ahead: SIMD4<Float>; var near: Float = 0.001, unused0: Float = 0, unused1: Float = 0, unused2: Float = 0 }; struct Memory { var most: Float, wide: Float, unused0: Float = 0, unused1: Float = 0 }; struct Spread { var stride: Int32, light: Float, turn: Float, flesh: Float }
        let first, remember, soften: MTLComputePipelineState, six: [MTLTexture]; var old, now, oldForm, form, doubt, doubt2, a, b, done: MTLTexture; var then: Then?, fresh = true, most: Float = 8, wide: Float = 1.5, rounds = 4, light: Float = 1.6, turn: Float = 40, flesh: Float = 400
        init(_ l: Light) { func k(_ n: String) -> MTLComputePipelineState { try! l.device.makeComputePipelineState(function: l.library.makeFunction(name: n)!) }; (first, remember, soften) = (k("first"), k("remember"), k("soften")); func t(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: l.width, height: l.height, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private; return l.device.makeTexture(descriptor: d)! }
            six = [t(.r32Float), t(.rg16Float), t(.rgba16Float), t(.rgba16Float), t(.rgba16Float), t(.r16Float)]; (old, now, oldForm, form) = (t(.rgba32Float), t(.rgba32Float), t(.rgba32Float), t(.rgba32Float)); (doubt, doubt2, a, b) = (t(.r32Float), t(.r32Float), t(.rgba32Float), t(.rgba32Float)); done = a }
        func encode(_ c: MTLCommandBuffer, _ l: Light, _ bind: (MTLComputeCommandEncoder) -> Void) {
            let s = l.scene; var z = then ?? Then(right: s.right, up: s.up, ahead: s.ahead); let all = MTLSize(width: l.width, height: l.height, depth: 1), g = MTLSize(width: 8, height: 8, depth: 1), e = c.makeComputeCommandEncoder()!; func go() { e.dispatchThreads(all, threadsPerThreadgroup: g) }; func set(_ t: [MTLTexture]) { for (i, x) in t.enumerated() { e.setTexture(x, index: i) } }
            e.setComputePipelineState(first); bind(e); set(six); e.setBytes(&z, length: MemoryLayout<Then>.stride, index: 4); go()
            swap(&old, &now); swap(&oldForm, &form); var m = Memory(most: fresh ? 1 : most, wide: wide); e.setComputePipelineState(remember); set([l.sum, l.guide, l.skin, l.spread, six[1], old, oldForm, now, form, doubt]); e.setBytes(&m, length: 16, index: 0); go()
            var last = now; e.setComputePipelineState(soften); for i in 0..<rounds { let to = i % 2 == 0 ? a : b; var k = Spread(stride: Int32(1 << i), light: light, turn: turn, flesh: flesh); set([last, to, l.guide, l.skin, l.spread, doubt, doubt2]); e.setBytes(&k, length: 16, index: 0); go(); swap(&doubt, &doubt2); last = to }; done = last; e.endEncoding(); fresh = false; then = Then(right: s.right, up: s.up, ahead: s.ahead)
        }
    }
    /// A film, picture by picture.
    final class Film {
        private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor; private let fps: Int; private(set) var frames = 0
        init(_ path: String, width: Int, height: Int, fps: Int = 30, megabits: Double = 20) throws { let u = URL(fileURLWithPath: path); try? FileManager.default.removeItem(at: u); writer = try AVAssetWriter(outputURL: u, fileType: .mp4); self.fps = fps
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2], AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: megabits * 1e6, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]); input.expectsMediaDataInRealTime = false
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height]); writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero) }
        func add(_ i: CGImage) { while !input.isReadyForMoreMediaData { usleep(1000) }; var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &b); CVPixelBufferLockBaseAddress(b!, []); let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); CVPixelBufferUnlockBaseAddress(b!, []); adaptor.append(b!, withPresentationTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps))); frames += 1 }
        func end() { input.markAsFinished(); let s = DispatchSemaphore(value: 0); writer.finishWriting { s.signal() }; s.wait(); if let e = writer.error { Swift.print(e) } }
    }
}
extension MTLDevice { func buffer<T>(_ a: [T]) -> MTLBuffer { a.withUnsafeBytes { makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16), options: .storageModeShared)! } } }
