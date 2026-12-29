import Metal
import simd
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import QuartzCore

/// A path tracer for living tissue, see Light.metal. Give it meshes and where they stand, a camera and lamps, and it makes stills and films.
final class Light {
    struct Body { var place, normal, flesh, glow, corner: MTLBuffer; var corners: Int, places: Int, kind: UInt32 = 0 }          // triangles: `corners` counts them
    struct Placed { var turn = matrix_identity_float4x4, tint = SIMD4<Float>(1, 1, 1, 1); var mesh: UInt32 = 0, unused0: UInt32 = 0, unused1: UInt32 = 0, unused2: UInt32 = 0 }
    struct Lamp { var place: SIMD4<Float>, light: SIMD4<Float> }
    struct Scene {
        var eye = SIMD4<Float>(0, 0, 3, 0), right = SIMD4<Float>(1, 0, 0, 0), up = SIMD4<Float>(0, 1, 0, 0), ahead = SIMD4<Float>(0, 0, -1, 0), skyLow = SIMD4<Float>(0.004, 0.004, 0.006, 0), skyHigh = SIMD4<Float>(0.012, 0.016, 0.026, 0)
        var width: UInt32 = 0, height: UInt32 = 0, first: UInt32 = 0, count: UInt32 = 0, lamps: UInt32 = 0, bounces: UInt32 = 5, seed: UInt32 = 0, wander: UInt32 = 96
        var focal: Float = 2.4, lens: Float = 0, focus: Float = 3, reach: Float = 1e4, film: Float = 0, coat: Float = 1.42, rough: Float = 0.30, haze: Float = 0; var hazeTint = SIMD4<Float>()
        mutating func look(from e: SIMD3<Float>, at a: SIMD3<Float>, up u: SIMD3<Float> = SIMD3(0, 1, 0)) { let f = simd_normalize(a - e), r = simd_normalize(simd_cross(f, u)), v = simd_cross(r, f); eye = SIMD4(e, 0); ahead = SIMD4(f, 0); right = SIMD4(r, 0); up = SIMD4(v, 0); focus = simd_length(a - e) }
    }
    struct Print { var exposure: Float = 1, bloom: Float = 0.05, contrast: Float = 1.18, colour: Float = 1.18, edge: Float = 0.25, unused0: Float = 0, unused1: Float = 0, unused2: Float = 0 }
    private struct Calm { var stride: Int32, bright: Float, turn: Float, flesh: Float }
    private struct Mesh { var place, normal, flesh, glow, corner: UInt64; var kind: UInt32, pad: UInt32 = 0 }

    let device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary; let width: Int, height: Int
    private let trace, settle, shrink, develop: MTLComputePipelineState; private var bodies: [Body] = [], shapes: [MTLAccelerationStructure] = [], world: MTLAccelerationStructure?, spare: MTLBuffer?, meshes, placed, lampBuffer: MTLBuffer?; private var count = 0
    private(set) var sum, guide, skin, calmA, calmB, out: MTLTexture!, soft: [MTLTexture] = []
    var quick = false, place0 = false; var scene = Scene(), print = Print(), lamps: [Lamp] = []; private(set) var seconds = 0.0

    init(device: MTLDevice = MTLCreateSystemDefaultDevice()!, width: Int, height: Int, shader: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Light.metal")) throws {
        self.device = device; queue = device.makeCommandQueue()!; (self.width, self.height) = (width, height); let o = MTLCompileOptions(); o.languageVersion = .version3_2; library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: o)
        let l = library; func k(_ n: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: l.makeFunction(name: n)!) }; (trace, settle, shrink, develop) = (try k("trace"), try k("settle"), try k("shrink"), try k("develop"))
        func t(_ w: Int, _ h: Int, _ f: MTLPixelFormat, shared: Bool = false) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(w, 1), height: max(h, 1), mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = shared ? .shared : .private; return device.makeTexture(descriptor: d)! }
        (sum, guide, skin) = (t(width, height, .rgba32Float), t(width, height, .rgba32Float), t(width, height, .rgba32Float)); (calmA, calmB) = (t(width, height, .rgba32Float), t(width, height, .rgba32Float)); out = t(width, height, .rgba8Unorm, shared: true); soft = (1...6).map { t(width >> $0, height >> $0, .rgba32Float) }
    }
    private func wait(_ c: MTLCommandBuffer) { c.commit(); c.waitUntilCompleted(); if let e = c.error { fatalError("\(e)") } }
    /// Takes a mesh, and returns its number. Give a `number` to put another in its place.
    @discardableResult func add(_ b: Body, as number: Int? = nil) -> Int {
        let g = MTLAccelerationStructureTriangleGeometryDescriptor(); g.vertexBuffer = b.place; g.vertexStride = 12; g.vertexFormat = .float3; g.indexBuffer = b.corner; g.indexType = .uint32; g.triangleCount = b.corners; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]; if quick { d.usage = .preferFastBuild }
        let s = build(d); if let number { bodies[number] = b; shapes[number] = s; return number }; bodies.append(b); shapes.append(s); return bodies.count - 1
    }
    private func build(_ d: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
        let z = device.accelerationStructureSizes(descriptor: d), s = device.makeAccelerationStructure(size: z.accelerationStructureSize)!; if (spare?.length ?? 0) < z.buildScratchBufferSize { spare = device.makeBuffer(length: max(z.buildScratchBufferSize, 1 << 20), options: .storageModePrivate)! }
        let c = queue.makeCommandBuffer()!, e = c.makeAccelerationStructureCommandEncoder()!; e.build(accelerationStructure: s, descriptor: d, scratchBuffer: spare!, scratchBufferOffset: 0); e.endEncoding(); wait(c); return s
    }
    func place(_ all: [Placed]) {
        count = all.count; let b = device.makeBuffer(length: MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride * max(count, 1), options: .storageModeShared)!, p = b.contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self, capacity: count)
        for (i, q) in all.enumerated() { var x = MTLAccelerationStructureInstanceDescriptor(); x.accelerationStructureIndex = q.mesh; x.mask = 255; x.options = [.opaque]; let t = q.turn; func c(_ v: SIMD4<Float>) -> MTLPackedFloat3 { MTLPackedFloat3Make(v.x, v.y, v.z) }; x.transformationMatrix = MTLPackedFloat4x3(columns: (c(t.columns.0), c(t.columns.1), c(t.columns.2), c(t.columns.3))); p[i] = x }
        let d = MTLInstanceAccelerationStructureDescriptor(); d.instancedAccelerationStructures = shapes; d.instanceCount = count; d.instanceDescriptorBuffer = b; world = build(d); placed = device.makeBuffer(bytes: all, length: MemoryLayout<Placed>.stride * count, options: .storageModeShared)
        let m = bodies.map { Mesh(place: $0.place.gpuAddress, normal: $0.normal.gpuAddress, flesh: $0.flesh.gpuAddress, glow: $0.glow.gpuAddress, corner: $0.corner.gpuAddress, kind: $0.kind) }; meshes = device.makeBuffer(bytes: m, length: MemoryLayout<Mesh>.stride * m.count, options: .storageModeShared)
    }
    /// Lets `samples` paths start in each pixel, and develops the picture.
    func render(samples: Int, calm: Int = 0, seed: Int = 0) {
        let began = Date(); scene.width = UInt32(width); scene.height = UInt32(height); scene.lamps = UInt32(lamps.count); scene.seed = UInt32(seed); let l = lamps.isEmpty ? [Lamp(place: .zero, light: .zero)] : lamps; lampBuffer = device.makeBuffer(bytes: l, length: MemoryLayout<Lamp>.stride * l.count, options: .storageModeShared)
        let part = max(1, min(16, 24_000_000 / (width * height))); var done = 0
        while done < samples { scene.first = UInt32(done); scene.count = UInt32(min(part, samples - done)); let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(trace); for (i, t) in [sum!, guide!, skin!].enumerated() { e.setTexture(t, index: i) }; e.setBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0); e.setAccelerationStructure(world, bufferIndex: 1); for (i, b) in [meshes, placed, lampBuffer].enumerated() { e.setBuffer(b, offset: 0, index: i + 2) }
            e.useResources(shapes, usage: .read); e.useResources(bodies.flatMap { [$0.place, $0.normal, $0.flesh, $0.glow, $0.corner] }, usage: .read); e.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); e.endEncoding(); wait(c); done += Int(scene.count) }
        let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!, all = MTLSize(width: width, height: height, depth: 1), g = MTLSize(width: 8, height: 8, depth: 1); var last = sum!
        for i in 0..<calm { let to = i % 2 == 0 ? calmA! : calmB!; var k = Calm(stride: Int32(1 << i), bright: 2.0 * Float(1 << i), turn: 12, flesh: 60); e.setComputePipelineState(settle); for (n, t) in [last, to, guide!, skin!].enumerated() { e.setTexture(t, index: n) }; e.setBytes(&k, length: MemoryLayout<Calm>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); last = to }
        e.setComputePipelineState(shrink); var from = last; for t in soft { e.setTexture(from, index: 0); e.setTexture(t, index: 1); e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: g); from = t }
        e.setComputePipelineState(develop); e.setTexture(last, index: 0); e.setTexture(out, index: 1); e.setTextures(soft, range: 2..<8); e.setBytes(&print, length: MemoryLayout<Print>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); e.endEncoding(); wait(c); seconds = Date().timeIntervalSince(began)
    }
    // MARK: live
    /// A body as it was at one moment, ready for the light. Woven on a queue of its own while the eye goes on looking at the one before.
    final class World { var body: Body?, shape: MTLAccelerationStructure?, world: MTLAccelerationStructure?, spare: MTLBuffer?, placed: MTLBuffer?, meshes: MTLBuffer?; var middle = SIMD3<Float>.zero, size: Float = 1, youth: Float = 0, cells = 0, veils = 0, age = 0, life = 0 }
    private lazy var weaver = device.makeCommandQueue()!
    func weave(_ b: Body, into w: World) {
        let g = MTLAccelerationStructureTriangleGeometryDescriptor(); g.vertexBuffer = b.place; g.vertexStride = 12; g.vertexFormat = .float3; g.indexBuffer = b.corner; g.indexType = .uint32; g.triangleCount = b.corners; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]; d.usage = .preferFastBuild
        let z = device.accelerationStructureSizes(descriptor: d); if (w.shape?.size ?? 0) < z.accelerationStructureSize { w.shape = device.makeAccelerationStructure(size: z.accelerationStructureSize * 5 / 4)! }
        var x = MTLAccelerationStructureInstanceDescriptor(); x.accelerationStructureIndex = 0; x.mask = 255; x.options = [.opaque]; func c(_ x: Float, _ y: Float, _ z: Float) -> MTLPackedFloat3 { MTLPackedFloat3Make(x, y, z) }; x.transformationMatrix = MTLPackedFloat4x3(columns: (c(1, 0, 0), c(0, 1, 0), c(0, 0, 1), c(0, 0, 0)))
        let i = MTLInstanceAccelerationStructureDescriptor(); i.instancedAccelerationStructures = [w.shape!]; i.instanceCount = 1; i.instanceDescriptorBuffer = device.makeBuffer(bytes: &x, length: MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride, options: .storageModeShared); let y = device.accelerationStructureSizes(descriptor: i); if (w.world?.size ?? 0) < y.accelerationStructureSize { w.world = device.makeAccelerationStructure(size: y.accelerationStructureSize)! }
        let need = max(z.buildScratchBufferSize, y.buildScratchBufferSize, 1 << 16); if (w.spare?.length ?? 0) < need { w.spare = device.makeBuffer(length: need * 5 / 4, options: .storageModePrivate)! }
        let k = weaver.makeCommandBuffer()!; var e = k.makeAccelerationStructureCommandEncoder()!; e.build(accelerationStructure: w.shape!, descriptor: d, scratchBuffer: w.spare!, scratchBufferOffset: 0); e.endEncoding(); e = k.makeAccelerationStructureCommandEncoder()!; e.build(accelerationStructure: w.world!, descriptor: i, scratchBuffer: w.spare!, scratchBufferOffset: 0); e.endEncoding(); wait(k)
        var p = Placed(); w.placed = device.makeBuffer(bytes: &p, length: MemoryLayout<Placed>.stride, options: .storageModeShared); var m = Mesh(place: b.place.gpuAddress, normal: b.normal.gpuAddress, flesh: b.flesh.gpuAddress, glow: b.glow.gpuAddress, corner: b.corner.gpuAddress, kind: b.kind); w.meshes = device.makeBuffer(bytes: &m, length: MemoryLayout<Mesh>.stride, options: .storageModeShared); w.body = b
    }
    private struct Carry { var eye, right, up, ahead, eye0, right0, up0, ahead0: SIMD4<Float>; var focal, focal0, most, again: Float }
    private var old: [MTLTexture] = [], oldGuide: [MTLTexture] = [], evenOut: MTLTexture!, before: Scene?, turnOf = 0; private lazy var carry = made("carry"); private lazy var even = made("even"); private lazy var shown = made("show")
    private func made(_ n: String) -> MTLComputePipelineState { try! device.makeComputePipelineState(function: library.makeFunction(name: n)!) }
    private(set) var traceMs = 0.0
    /// One picture of a film that is being lived: few paths, joined to the light of the pictures before.
    func live(_ w: World, paths: Int, most: Float, calm: Int, seed: Int, onto drawable: CAMetalDrawable? = nil) {
        if old.isEmpty { func t() -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: height, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private; return device.makeTexture(descriptor: d)! }; old = [t(), t()]; oldGuide = [t(), t()]; evenOut = t() }
        scene.width = UInt32(width); scene.height = UInt32(height); scene.lamps = UInt32(lamps.count); scene.seed = UInt32(seed); scene.first = 0; scene.count = UInt32(paths); lampBuffer = device.makeBuffer(bytes: lamps, length: MemoryLayout<Lamp>.stride * lamps.count, options: .storageModeShared)
        let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!, all = MTLSize(width: width, height: height, depth: 1), g = MTLSize(width: 8, height: 8, depth: 1)
        e.setComputePipelineState(trace); for (i, t) in [sum!, guide!, skin!].enumerated() { e.setTexture(t, index: i) }; e.setBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0); e.setAccelerationStructure(w.world!, bufferIndex: 1); for (i, b) in [w.meshes, w.placed, lampBuffer].enumerated() { e.setBuffer(b, offset: 0, index: i + 2) }
        e.useResource(w.shape!, usage: .read); let y = w.body!; e.useResources([y.place, y.normal, y.flesh, y.glow, y.corner], usage: .read); e.dispatchThreads(all, threadsPerThreadgroup: g)
        let b = before ?? scene, i = turnOf % 2, j = 1 - i; var q = Carry(eye: scene.eye, right: scene.right, up: scene.up, ahead: scene.ahead, eye0: b.eye, right0: b.right, up0: b.up, ahead0: b.ahead, focal: scene.focal, focal0: b.focal, most: most, again: before == nil ? 0 : 1); before = scene; turnOf += 1
        e.setComputePipelineState(carry); for (n, t) in [sum!, guide!, skin!, old[i], oldGuide[i], old[j], oldGuide[j]].enumerated() { e.setTexture(t, index: n) }; e.setBytes(&q, length: MemoryLayout<Carry>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g)
        e.setComputePipelineState(even); e.setTexture(old[j], index: 0); e.setTexture(evenOut, index: 1); e.dispatchThreads(all, threadsPerThreadgroup: g); var last: MTLTexture = evenOut
        for i in 0..<calm { let to = i % 2 == 0 ? calmA! : calmB!; var k = Calm(stride: Int32(1 << i), bright: 1.2 * Float(1 << i), turn: 12, flesh: 60); e.setComputePipelineState(settle); for (n, t) in [last, to, guide!, skin!].enumerated() { e.setTexture(t, index: n) }; e.setBytes(&k, length: MemoryLayout<Calm>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); last = to }
        e.setComputePipelineState(shrink); var from = last; for t in soft { e.setTexture(from, index: 0); e.setTexture(t, index: 1); e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: g); from = t }
        e.setComputePipelineState(develop); e.setTexture(last, index: 0); e.setTexture(out, index: 1); e.setTextures(soft, range: 2..<8); e.setBytes(&print, length: MemoryLayout<Print>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g)
        if let drawable { e.setComputePipelineState(shown); e.setTexture(out, index: 0); e.setTexture(drawable.texture, index: 1); e.dispatchThreads(MTLSize(width: drawable.texture.width, height: drawable.texture.height, depth: 1), threadsPerThreadgroup: g) }
        e.endEncoding(); if let drawable { c.present(drawable) }; wait(c); traceMs = (c.gpuEndTime - c.gpuStartTime) * 1000
    }
    func forget() { before = nil }
    /// The light found in one pixel, before it is developed.
    func raw(_ x: Int, _ y: Int) -> SIMD3<Float> { let b = device.makeBuffer(length: 16, options: .storageModeShared)!, c = queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!; e.copy(from: sum, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0), sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: 16, destinationBytesPerImage: 16); e.endEncoding(); wait(c); let v = b.contents().load(as: SIMD4<Float>.self); return SIMD3(v.x, v.y, v.z) / v.w }
    func image() -> CGImage { var b = [UInt8](repeating: 0, count: width * height * 4); out.getBytes(&b, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0); return CGContext(data: &b, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()! }
    /// Writes a .png or .jpg.
    func save(_ path: String) { let png = path.hasSuffix("png"), d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, (png ? UTType.png : .jpeg).identifier as CFString, 1, nil)!; CGImageDestinationAddImage(d, image(), [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary); CGImageDestinationFinalize(d) }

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
