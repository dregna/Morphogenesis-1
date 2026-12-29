import Metal
import simd
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// A path tracer for living tissue, see Light.metal. Give it meshes and where they stand, a camera and lamps, and it makes stills and films.
final class Light {
    struct Body { var place, normal, flesh, glow, corner: MTLBuffer; var corners: Int, places: Int, kind: UInt32 = 0, start = 0; var was: MTLBuffer? = nil }          // triangles: `corners` counts them
    struct Placed { var turn = matrix_identity_float4x4, tint = SIMD4<Float>(1, 1, 1, 1); var mesh: UInt32 = 0, unused0: UInt32 = 0, unused1: UInt32 = 0, unused2: UInt32 = 0 }
    struct Lamp { var place: SIMD4<Float>, light: SIMD4<Float> }
    struct Scene {
        var eye = SIMD4<Float>(0, 0, 3, 0), right = SIMD4<Float>(1, 0, 0, 0), up = SIMD4<Float>(0, 1, 0, 0), ahead = SIMD4<Float>(0, 0, -1, 0), skyLow = SIMD4<Float>(0.004, 0.004, 0.006, 0), skyHigh = SIMD4<Float>(0.012, 0.016, 0.026, 0)
        var width: UInt32 = 0, height: UInt32 = 0, first: UInt32 = 0, count: UInt32 = 0, lamps: UInt32 = 0, bounces: UInt32 = 5, seed: UInt32 = 0, wander: UInt32 = 96
        var focal: Float = 2.4, lens: Float = 0, focus: Float = 3, reach: Float = 1e4, film: Float = 0, coat: Float = 1.42, rough: Float = 0.30, haze: Float = 0; var hazeTint = SIMD4<Float>(), oldRight = SIMD4<Float>(), oldUp = SIMD4<Float>(), oldAhead = SIMD4<Float>()
        mutating func look(from e: SIMD3<Float>, at a: SIMD3<Float>, up u: SIMD3<Float> = SIMD3(0, 1, 0)) { let f = simd_normalize(a - e), r = simd_normalize(simd_cross(f, u)), v = simd_cross(r, f); eye = SIMD4(e, 0); ahead = SIMD4(f, 0); right = SIMD4(r, 0); up = SIMD4(v, 0); focus = simd_length(a - e) }
    }
    struct Print { var exposure: Float = 1, bloom: Float = 0.05, contrast: Float = 1.18, colour: Float = 1.18, edge: Float = 0.25, unused0: Float = 0, unused1: Float = 0, unused2: Float = 0 }
    private struct Calm { var stride: Int32, bright: Float, turn: Float, flesh: Float, last: UInt32, u0: UInt32 = 0, u1: UInt32 = 0, u2: UInt32 = 0 }
    private struct Mesh { var place, normal, flesh, glow, corner, was: UInt64; var kind: UInt32, pad: UInt32 = 0 }

    let device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary; let width: Int, height: Int
    private let trace, proof, carry, gauge, settle, shrink, develop: MTLComputePipelineState; private var bodies: [Body] = [], shapes: [MTLAccelerationStructure] = [], world: MTLAccelerationStructure?, spare: MTLBuffer?, meshes, placed, lampBuffer: MTLBuffer?; private var count = 0
    private var past: [MTLTexture] = [], turnOver = 0; private var sum, guide, skin, moved, calmA, calmB, out: MTLTexture!, soft: [MTLTexture] = []
    var calmLight: Float = 2.5; var scene = Scene(), print = Print(), lamps: [Lamp] = []; private(set) var seconds = 0.0

    init(device: MTLDevice = MTLCreateSystemDefaultDevice()!, width: Int, height: Int, shader: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Light.metal")) throws {
        self.device = device; queue = device.makeCommandQueue()!; (self.width, self.height) = (width, height); let o = MTLCompileOptions(); o.languageVersion = .version3_2; library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: o)
        let l = library; func k(_ n: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: l.makeFunction(name: n)!) }; (trace, proof, carry, gauge, settle, shrink, develop) = (try k("trace"), try k("proof"), try k("carry"), try k("gauge"), try k("settle"), try k("shrink"), try k("develop"))
        func t(_ w: Int, _ h: Int, _ f: MTLPixelFormat, shared: Bool = false) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(w, 1), height: max(h, 1), mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = shared ? .shared : .private; return device.makeTexture(descriptor: d)! }
        moved = t(width, height, .rgba32Float); past = (0..<4).map { _ in t(width, height, .rgba32Float) }; (sum, guide, skin) = (t(width, height, .rgba32Float), t(width, height, .rgba32Float), t(width, height, .rgba32Float)); (calmA, calmB) = (t(width, height, .rgba32Float), t(width, height, .rgba32Float)); out = t(width, height, .rgba8Unorm, shared: true); soft = (1...6).map { t(width >> $0, height >> $0, .rgba32Float) }
    }
    /// `gentle`: somebody else is using the GPU: work goes in short pieces, with a rest as long as the piece after each. `most` is the longest piece so far, in seconds.
    nonisolated(unsafe) static var gentle = false, most = 0.0, used = 0.0, rest = 1.0
    static func wait(_ c: MTLCommandBuffer) { c.commit(); c.waitUntilCompleted(); if let e = c.error { fatalError("\(e)") }; let t = c.gpuEndTime - c.gpuStartTime; used += t; most = max(most, t); usleep(UInt32(min(max(t * (gentle ? rest : 0.1), 0), 0.5) * 1e6)) }
    private func wait(_ c: MTLCommandBuffer) { Light.wait(c) }
    private var pace = 2e7                                        // paths per second of late
    /// Takes a mesh, and returns its number. Give a `number` to put another in its place.
    @discardableResult func add(_ b: Body, as number: Int? = nil) -> Int {
        let g = MTLAccelerationStructureTriangleGeometryDescriptor(); g.vertexBuffer = b.place; g.vertexStride = 12; g.vertexFormat = .float3; g.indexBuffer = b.corner; g.indexBufferOffset = b.start * 12; g.indexType = .uint32; g.triangleCount = b.corners; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]
        let s = build(d); if let number { bodies[number] = b; shapes[number] = s; return number }; bodies.append(b); shapes.append(s); return bodies.count - 1
    }
    /// Puts these meshes in place of all there were, built together. (Added for the meristem: one skin of many scales traces ten times faster in shells.)
    /// Parts that rays do not find: (part, missed, tried).
    func holes(over share: Double = 0.25) -> [(Int, Int, Int)] {
        let n = bodies.count, o = device.makeBuffer(length: n * 8, options: .storageModeShared)!; memset(o.contents(), 0, n * 8); let k = device.buffer(bodies.map { UInt32($0.corners) }); let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(proof); e.setAccelerationStructure(world, bufferIndex: 0); e.setBuffer(meshes, offset: 0, index: 1); e.setBuffer(k, offset: 0, index: 2); e.setBuffer(o, offset: 0, index: 3)
        e.useResources(shapes, usage: .read); e.useResources(bodies.flatMap { [$0.place, $0.corner] }, usage: .read); e.dispatchThreads(MTLSize(width: 256, height: n, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1)); e.endEncoding(); wait(c); let p = o.contents().bindMemory(to: UInt32.self, capacity: n * 2); return (0..<n).filter { p[$0 * 2 + 1] > 8 && Double(p[$0 * 2]) > share * Double(p[$0 * 2 + 1]) }.map { ($0, Int(p[$0 * 2]), Int(p[$0 * 2 + 1])) }
    }
    func lose(_ i: Int) { shapes.remove(at: i); shapes.insert(shapes[0], at: i); place(bodies.indices.map { Placed(mesh: UInt32($0)) }) }        // for testing `holes`: a part is replaced by another
    var apart = false                                           // build the parts one after the other
    private(set) var mended = 0                                  // about once in 200 times the system returned a structure with a part missing; it is then built again
    func fill(_ all: [Body]) {
        build(all); var h = holes(over: 0.05), more = 0
        while !h.isEmpty { more += 1; if more > 8 { fatalError("a part of the body cannot be built") }; build(all); let g = holes(over: 0.05); let same = g.count == h.count && zip(g, h).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 && $0.1 * 2 < $0.2 }; if same { break }; mended += 1; h = g }       // the same few missed twice over: slivers too thin to hit, not a fault
    }
    private func build(_ all: [Body]) {
        bodies = all; shapes = []; var plans: [(MTLPrimitiveAccelerationStructureDescriptor, MTLAccelerationStructure, Int)] = [], room = 0
        for b in all { let g = MTLAccelerationStructureTriangleGeometryDescriptor(); g.vertexBuffer = b.place; g.vertexStride = 12; g.vertexFormat = .float3; g.indexBuffer = b.corner; g.indexBufferOffset = b.start * 12; g.indexType = .uint32; g.triangleCount = b.corners; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]; let z = device.accelerationStructureSizes(descriptor: d); plans.append((d, device.makeAccelerationStructure(size: z.accelerationStructureSize)!, room)); room += (z.buildScratchBufferSize + 65535) & ~65535 }
        if (spare?.length ?? 0) < room { spare = nil; spare = device.makeBuffer(length: room, options: .storageModePrivate)! }; shapes = plans.map { $0.1 }
        var i = 0; var last: MTLCommandBuffer? = nil; while i < plans.count { let c = queue.makeCommandBuffer()!, e = c.makeAccelerationStructureCommandEncoder()!; var n = 0; repeat { let p = plans[i]; e.build(accelerationStructure: p.1, descriptor: p.0, scratchBuffer: spare!, scratchBufferOffset: p.2); n += all[i].corners; i += 1 } while i < plans.count && !apart && n + all[i].corners < 3_000_000; e.endEncoding(); if Light.gentle { wait(c) } else { c.commit(); last = c } }; last?.waitUntilCompleted(); if let e = last?.error { fatalError("\(e)") }; place(all.indices.map { Placed(mesh: UInt32($0)) })
    }
    private func build(_ d: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
        let z = device.accelerationStructureSizes(descriptor: d), s = device.makeAccelerationStructure(size: z.accelerationStructureSize)!; if (spare?.length ?? 0) < z.buildScratchBufferSize { spare = device.makeBuffer(length: max(z.buildScratchBufferSize, 1 << 20), options: .storageModePrivate)! }
        let c = queue.makeCommandBuffer()!, e = c.makeAccelerationStructureCommandEncoder()!; e.build(accelerationStructure: s, descriptor: d, scratchBuffer: spare!, scratchBufferOffset: 0); e.endEncoding(); wait(c); return s
    }
    func place(_ all: [Placed]) {
        count = all.count; let b = device.makeBuffer(length: MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride * max(count, 1), options: .storageModeShared)!, p = b.contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self, capacity: count)
        for (i, q) in all.enumerated() { var x = MTLAccelerationStructureInstanceDescriptor(); x.accelerationStructureIndex = q.mesh; x.mask = 255; x.options = [.opaque]; let t = q.turn; func c(_ v: SIMD4<Float>) -> MTLPackedFloat3 { MTLPackedFloat3Make(v.x, v.y, v.z) }; x.transformationMatrix = MTLPackedFloat4x3(columns: (c(t.columns.0), c(t.columns.1), c(t.columns.2), c(t.columns.3))); p[i] = x }
        let d = MTLInstanceAccelerationStructureDescriptor(); d.instancedAccelerationStructures = shapes; d.instanceCount = count; d.instanceDescriptorBuffer = b; world = build(d); placed = device.makeBuffer(bytes: all, length: MemoryLayout<Placed>.stride * count, options: .storageModeShared)
        let m = bodies.map { Mesh(place: $0.place.gpuAddress, normal: $0.normal.gpuAddress, flesh: $0.flesh.gpuAddress, glow: $0.glow.gpuAddress, corner: $0.corner.gpuAddress + UInt64($0.start * 12), was: $0.was?.gpuAddress ?? 0, kind: $0.kind) }; meshes = device.makeBuffer(bytes: m, length: MemoryLayout<Mesh>.stride * m.count, options: .storageModeShared)
    }
    /// Lets `samples` paths start in each pixel, and develops the picture.
    /// `keep`: how many pictures before this one lend their light (0: none; then this one also starts afresh).
    func render(samples: Int, calm: Int = 0, seed: Int = 0, keep: Int = 0) {
        let began = Date(); scene.width = UInt32(width); scene.height = UInt32(height); scene.lamps = UInt32(lamps.count); scene.seed = UInt32(seed); let l = lamps.isEmpty ? [Lamp(place: .zero, light: .zero)] : lamps; lampBuffer = device.makeBuffer(bytes: l, length: MemoryLayout<Lamp>.stride * l.count, options: .storageModeShared)
        let part = max(1, min(4, 24_000_000 / (width * height))); var done = 0, flying: [(MTLCommandBuffer, Double)] = []; func land() { let (c, work) = flying.removeFirst(); c.waitUntilCompleted(); if let e = c.error { fatalError("\(e)") }; let t = max(c.gpuEndTime - c.gpuStartTime, 1e-5); Light.most = max(Light.most, t); pace = max(min(pace * 1.3, work / t), pace * 0.7) }
        while done < samples { scene.first = UInt32(done); scene.count = UInt32(min(part, samples - done)); var row = 0
            while row < height { let rows = min(height - row, max(Light.gentle ? 8 : 72, Int(pace * (Light.gentle ? 0.013 : 0.018) / Double(width * Int(scene.count))) & ~7)); let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(trace); for (i, t) in [sum!, guide!, skin!, moved!].enumerated() { e.setTexture(t, index: i) }; e.setBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0); e.setAccelerationStructure(world, bufferIndex: 1); for (i, b) in [meshes, placed, lampBuffer].enumerated() { e.setBuffer(b, offset: 0, index: i + 2) }; var below = UInt32(row); e.setBytes(&below, length: 4, index: 5)
                e.useResources(shapes, usage: .read); e.useResources(bodies.flatMap { [$0.place, $0.normal, $0.flesh, $0.glow, $0.corner] + ($0.was.map { [$0] } ?? []) }, usage: .read); e.dispatchThreads(MTLSize(width: width, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); e.endEncoding(); let work = Double(width * rows * Int(scene.count)); func learn(_ c: MTLCommandBuffer) { let t = max(c.gpuEndTime - c.gpuStartTime, 1e-5); pace = max(min(pace * 1.3, work / t), pace * 0.7) }; row += rows
                if Light.gentle { wait(c); learn(c) } else { c.commit(); flying.append((c, work)); if flying.count > 7 { land() } } }        // short pieces, but always a few in the queue: otherwise each would wait for the long pieces of others
            done += Int(scene.count) }
        while !flying.isEmpty { land() }
        let c = queue.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!, all = MTLSize(width: width, height: height, depth: 1), g = MTLSize(width: 8, height: 8, depth: 1); var last = past[turnOver * 2]; do { let o = (1 - turnOver) * 2; var k = SIMD4<UInt32>(UInt32(keep), 0, 0, 0); e.setComputePipelineState(carry); for (n, t) in [sum!, guide!, skin!, moved!, past[o], past[o + 1], last, past[turnOver * 2 + 1]].enumerated() { e.setTexture(t, index: n) }; e.setBytes(&k, length: 16, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); turnOver = 1 - turnOver }
        for i in 0...calm where calm > 0 { let to = i % 2 == 0 ? calmA! : calmB!; var k = Calm(stride: Int32(1 << max(i - 1, 0)), bright: calmLight, turn: 14, flesh: 120, last: i == calm ? 1 : 0); e.setComputePipelineState(i == 0 ? gauge : settle); for (n, t) in [last, to, guide!, skin!].enumerated() { e.setTexture(t, index: n) }; e.setBytes(&k, length: MemoryLayout<Calm>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); last = to }
        e.setComputePipelineState(shrink); var from = last; for t in soft { e.setTexture(from, index: 0); e.setTexture(t, index: 1); e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: g); from = t }
        e.setComputePipelineState(develop); e.setTexture(last, index: 0); e.setTexture(out, index: 1); e.setTextures(soft, range: 2..<8); e.setBytes(&print, length: MemoryLayout<Print>.stride, index: 0); e.dispatchThreads(all, threadsPerThreadgroup: g); e.endEncoding(); wait(c); scene.oldRight = scene.right; scene.oldUp = scene.up; scene.oldAhead = scene.ahead; scene.oldAhead.w = 1; seconds = Date().timeIntervalSince(began)
    }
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
