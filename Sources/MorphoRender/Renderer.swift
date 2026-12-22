import Foundation
import Metal
import MorphoCamera
import MorphoCore
import simd

public enum RenderError: Error, CustomStringConvertible {
    case noDevice
    case outOfMemory(String)
    /// A delta that does not follow on the one before.
    case missedDelta(expected: Int?, got: Int)
    /// Updates did not reach the GPU. It needs a delta that replaces everything, from a new `SceneBuilder`.
    case lostScene
    case failed(String)

    public var description: String {
        switch self {
        case .noDevice: return "there is no Metal device"
        case .outOfMemory(let what): return "the GPU has no memory for \(what)"
        case .missedDelta(let expected, let got):
            return "expected \(expected.map { "a change since revision \($0)" } ?? "a whole scene"), got a change since revision \(got)"
        case .lostScene: return "the scene on the GPU is lost"
        case .failed(let what): return what
        }
    }
}

/// Where a frame goes.
public struct FrameTarget {
    /// From `Renderer.queue`. The caller commits it before it calls the renderer again; if not, it
    /// must never do so, for the renderer takes the frame for dropped. A frame that may be dropped
    /// must not be enqueued: the queue would wait for it for ever.
    public let commands: MTLCommandBuffer
    /// In `Renderer.outputFormat`, of any size that is the profile's or a tile of it.
    public let texture: MTLTexture
    /// Which part of the whole picture the texture shows: its upper left corner, in pixels.
    public var x = 0
    public var y = 0

    public init(commands: MTLCommandBuffer, texture: MTLTexture, x: Int = 0, y: Int = 0) {
        self.commands = commands
        self.texture = texture
        self.x = x
        self.y = y
    }
}

public struct RenderStats: Equatable {
    /// Of the latest frame that was encoded.
    public var triangles = 0
    public var pieces = 0
    public var drawCalls = 0
    public var visibleLimbs = 0
    public var limbs = 0
    /// Seconds in which the processor chose what to draw.
    public var cullTime = 0.0
    /// Copied to the GPU for it.
    public var uploadedBytes = 0
    /// Nodes, limbs, pieces, collars, and grids.
    public var geometryBytes = 0
    public var targetBytes = 0
    public var stagingBytes = 0
    /// Seconds that the GPU spent on the latest frame that is complete.
    public var gpuTime = 0.0
}

/// Draws the organism as `SceneDelta`s describe it. It never sees the living one.
///
/// Use it from one thread at a time. If a frame fails or is dropped the updates that went with it
/// are lost. `revision` is nil from then on, and the caller has to begin with a new `SceneBuilder`.
public final class Renderer {
    public static let outputFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let colorFormat = MTLPixelFormat.rgba16Float
    static let depthFormat = MTLPixelFormat.depth32Float
    static let samples = 4
    private static let framesInFlight = 3

    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public var profile = RenderProfile.interactive
    public var look = LookConfig()
    /// Of the scene as last applied. Nil if there is none, or if it is lost: then only a delta that
    /// replaces everything will do. Ask before each frame.
    public var revision: Int? { isLost ? nil : applied }
    private var applied: Int?
    /// Counts the deltas that replaced everything, and which of these scenes was lost last. A frame
    /// that fails late does not spoil the scene that came after its own.
    private var scene = 0
    private let lostScene = Locked(-1)
    private var isLost: Bool { lostScene.value >= scene }
    private var timeStep = 0.1

    let store: NodeStore
    private var culling = Culling()
    /// One for each frame in flight.
    private var pieceBuffers: [MTLBuffer]
    private let indexBuffers: [MTLBuffer]
    private let surfacePipeline: MTLRenderPipelineState
    /// For limbs finer than a pixel, which cover only some of its samples.
    private let finePipeline: MTLRenderPipelineState
    private let screenPipeline: MTLRenderPipelineState
    private let columnPipeline: MTLComputePipelineState
    private let placePipeline: MTLComputePipelineState
    private let depthState: MTLDepthStencilState
    /// Written by the GPU at the start of every frame, and only used within it.
    private var columns: GPUBuffer<CollarColumn>
    private var places: GPUBuffer<PackedVector>
    private var targets: Targets?

    /// The latest frame, which the caller has to commit, and what to do if that does not happen.
    private var latestFrame: (commands: MTLCommandBuffer, hasUploads: Bool, finish: Once)?
    /// Failures for tests to try.
    var injected: (preparation: Error?, execution: Error?)

    /// More than this is not left waiting for the next frame, which may be long in coming.
    var mostPending = 16 << 20
    private var uploadedAlone = 0

    private var frame = 0
    private let available = DispatchSemaphore(value: framesInFlight)
    private var latest = RenderStats()
    private let gpuTime = Locked(0.0)

    public init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw RenderError.failed("the GPU gives no command queue") }
        self.queue = queue
        store = try NodeStore(device: device)
        pieceBuffers = try (0..<Self.framesInFlight).map { _ in try Self.pieceBuffer(device, count: 1 << 14) }
        indexBuffers = try Culling.grids.map { try Self.indexBuffer(device, grid: $0) }

        columns = try GPUBuffer(device: device, capacity: 1 << 14, label: "columns of collars")
        places = try GPUBuffer(device: device, capacity: 1 << 17, label: "places of collars")

        let library = try ShaderLibrary.make(device: device)
        columnPipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "collarColumn")!)
        placePipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "collarPlaces")!)
        func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat, configure: (MTLRenderPipelineDescriptor) -> Void) throws
            -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = vertex
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = format
            configure(descriptor)
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        func surface(isFine: Bool) throws -> MTLRenderPipelineState {
            try pipeline("surfaceVertex", "surfaceFragment", Self.colorFormat) {
                $0.depthAttachmentPixelFormat = Self.depthFormat
                $0.rasterSampleCount = Self.samples
                $0.isAlphaToCoverageEnabled = isFine
            }
        }
        surfacePipeline = try surface(isFine: false)
        finePipeline = try surface(isFine: true)
        screenPipeline = try pipeline("screenVertex", "screenFragment", Self.outputFormat) { _ in }
        // The far end is at 0, where floats are finest.
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .greater
        depth.isDepthWriteEnabled = true
        depthState = device.makeDepthStencilState(descriptor: depth)!
    }

    public var stats: RenderStats {
        var stats = latest
        stats.limbs = store.limbs.count
        stats.geometryBytes = store.bufferBytes + columns.buffer.length + places.buffer.length + (pieceBuffers + indexBuffers).reduce(0) { $0 + $1.length }
        stats.targetBytes = targets?.bytes ?? 0
        stats.stagingBytes = store.staging.allocatedBytes
        stats.gpuTime = gpuTime.value
        return stats
    }

    deinit { settleLatestFrame() }

    /// Takes over a change of the organism. It reaches the GPU with the next frame, or before.
    public func apply(_ delta: SceneDelta) throws {
        settleLatestFrame()
        if let base = delta.base, base != revision { throw RenderError.missedDelta(expected: revision, got: base) }
        if delta.base == nil {
            scene += 1
            // It replaces also what is still pending.
            store.staging.discard()
        }
        timeStep = delta.timeStep
        do {
            try store.apply(delta)
            if store.staging.pendingBytes > mostPending { try upload() }
        } catch {
            // Done by half. What is pending is of no use any more, and its memory may be what is missing.
            lostScene.value = scene
            store.staging.discard()
            throw error
        }
        applied = delta.revision
    }

    /// Brings to the GPU what is pending. All frames before are committed, so it keeps its turn.
    private func upload() throws {
        guard let commands = queue.makeCommandBuffer() else { throw RenderError.outOfMemory("uploads") }
        commands.label = "uploads"
        uploadedAlone += store.staging.pendingBytes
        store.staging.flush(into: commands)
        commands.addCompletedHandler { [scene, lostScene] commands in
            if commands.error != nil { lostScene.update { $0 = max($0, scene) } }
        }
        commands.commit()
    }

    /// If the caller has not committed the latest frame, it was dropped.
    private func settleLatestFrame() {
        guard let latestFrame else { return }
        self.latestFrame = nil
        guard latestFrame.commands.status == .notEnqueued || latestFrame.commands.status == .enqueued else { return }
        latestFrame.finish()
        // The others in flight have the other places.
        frame -= 1
        if latestFrame.hasUploads { lostScene.value = scene }
    }

    /// Adds a frame to the target's command buffer. `simTime` is the moment to show, in simulated
    /// seconds: between the last two deltas everything moves smoothly from the one to the other.
    /// If it throws, nothing was added and nothing is lost.
    public func encode(pose: CameraPose, simTime: Double, into target: FrameTarget) throws {
        settleLatestFrame()
        if isLost { throw RenderError.lostScene }
        let targets = try self.targets(width: target.texture.width, height: target.texture.height)
        let (uniforms, frustum) = view(pose, simTime: simTime, x: target.x, y: target.y, width: target.texture.width,
                                       height: target.texture.height)
        let start = DispatchTime.now().uptimeNanoseconds
        culling.choose(from: store.limbs, frustum: frustum, frame: uniforms, profile: profile)
        latest.cullTime = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9

        // From here on `slot` is this frame's, but until one of those in flight is complete its memory is not.
        let slot = frame % Self.framesInFlight
        try prepareBatches(slot: slot)

        // Nothing throws after this.
        available.wait()
        frame += 1
        let commands = target.commands, hasUploads = !store.staging.isEmpty
        latest.uploadedBytes = store.staging.pendingBytes + uploadedAlone
        uploadedAlone = 0
        let returnStaging = store.staging.flush(into: commands)
        let finish = Once { [available] in
            available.signal()
            returnStaging()
        }
        commands.addCompletedHandler { [gpuTime, scene, lostScene, failure = injected.execution] commands in
            if commands.error ?? failure != nil {
                lostScene.update { $0 = max($0, scene) }
            } else {
                gpuTime.value = commands.gpuEndTime - commands.gpuStartTime
            }
            finish()
        }
        latestFrame = (commands, hasUploads, finish)
        fillPieces(slot: slot)
        shapeCollars(uniforms, slot: slot, into: commands)
        drawLimbs(uniforms, slot: slot, targets: targets, into: commands)
        drawScreen(uniforms, from: targets.color, to: target.texture, into: commands)
    }

    /// A draw call: which pieces, and where their collars' columns are if they have any.
    private struct Batch {
        let index: Int
        let grid: Culling.Grid
        let count: Int
        /// Into the buffer of pieces, in bytes.
        let pieces: Int
        let collars: Collars?
    }

    /// Into the buffers of collars, in bytes.
    private struct Collars {
        let columns: Int, places: Int
    }

    private var batches: [Batch] = []

    /// Decides on the draw calls and makes room for all they need.
    private func prepareBatches(slot: Int) throws {
        if let error = injected.preparation { throw error }
        let needed = culling.pieceCount
        if pieceBuffers[slot].length < needed * MemoryLayout<SurfacePiece>.stride {
            pieceBuffers[slot] = try Self.pieceBuffer(device, count: needed * 3 / 2)
        }
        batches = []
        var first = 0, columnCount = 0, placeCount = 0
        for (index, grid) in Culling.grids.enumerated() where !culling.pieces[index].isEmpty {
            let count = culling.pieces[index].count, offset = first * MemoryLayout<SurfacePiece>.stride
            first += count
            let isCollar = index >= Culling.levels.count
            batches.append(Batch(index: index, grid: grid, count: count, pieces: offset,
                                 collars: isCollar ? Collars(columns: columnCount * MemoryLayout<CollarColumn>.stride,
                                                             places: placeCount * MemoryLayout<PackedVector>.stride) : nil))
            guard isCollar else { continue }
            columnCount += count << grid.level
            placeCount += count * grid.rows << grid.level
        }
        try columns.reserve(columnCount)
        try places.reserve(placeCount)
        latest.triangles = culling.triangleCount
        latest.pieces = needed
        latest.drawCalls = batches.count
        latest.visibleLimbs = culling.visibleLimbs
    }

    private func fillPieces(slot: Int) {
        for batch in batches {
            culling.pieces[batch.index].withUnsafeBytes {
                pieceBuffers[slot].contents().advanced(by: batch.pieces).copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            }
        }
    }

    /// Everything about the limbs, for shaders that call for `Limbs`.
    var limbBuffers: [MTLBuffer] {
        [store.records.buffer, store.shapes.buffer, store.girths.buffer, store.origins.buffer]
    }

    private func shapeCollars(_ uniforms: FrameUniforms, slot: Int, into commands: MTLCommandBuffer) {
        guard batches.contains(where: { $0.collars != nil }) else { return }
        var uniforms = uniforms
        let encoder = commands.makeComputeCommandEncoder()!
        encoder.label = "collars"
        encoder.setBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in limbBuffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
        for batch in batches {
            guard let collars = batch.collars else { continue }
            var grid = PieceGrid(level: UInt32(batch.grid.level), rows: UInt32(batch.grid.rows))
            encoder.setBuffer(pieceBuffers[slot], offset: batch.pieces, index: 5)
            encoder.setBytes(&grid, length: MemoryLayout<PieceGrid>.stride, index: 6)
            encoder.setBuffer(columns.buffer, offset: collars.columns, index: 7)
            encoder.setBuffer(places.buffer, offset: collars.places, index: 8)
            encoder.setComputePipelineState(columnPipeline)
            encoder.dispatchThreads(MTLSize(width: 1 << batch.grid.level, height: batch.count, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            encoder.setComputePipelineState(placePipeline)
            encoder.dispatchThreads(MTLSize(width: 1 << batch.grid.level, height: batch.grid.rows, depth: batch.count),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        encoder.endEncoding()
    }

    private func drawLimbs(_ uniforms: FrameUniforms, slot: Int, targets: Targets, into commands: MTLCommandBuffer) {
        var uniforms = uniforms
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.colorSamples
        pass.colorAttachments[0].resolveTexture = targets.color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(look.background.x), green: Double(look.background.y),
                                                            blue: Double(look.background.z), alpha: 1)
        pass.depthAttachment.texture = targets.depthSamples
        pass.depthAttachment.resolveTexture = targets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .multisampleResolve
        pass.depthAttachment.clearDepth = 0
        let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.label = "limbs"
        encoder.setDepthStencilState(depthState)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in limbBuffers.enumerated() { encoder.setVertexBuffer(buffer, offset: 0, index: index + 1) }
        encoder.setVertexBuffer(columns.buffer, offset: 0, index: 7)
        encoder.setVertexBuffer(places.buffer, offset: 0, index: 8)
        for batch in batches {
            var grid = PieceGrid(level: UInt32(batch.grid.level), rows: UInt32(batch.grid.rows))
            encoder.setRenderPipelineState(batch.grid.level <= 3 ? finePipeline : surfacePipeline)
            encoder.setVertexBuffer(pieceBuffers[slot], offset: batch.pieces, index: 5)
            encoder.setVertexBytes(&grid, length: MemoryLayout<PieceGrid>.stride, index: 6)
            if let collars = batch.collars {
                encoder.setVertexBufferOffset(collars.columns, index: 7)
                encoder.setVertexBufferOffset(collars.places, index: 8)
            }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: 6 * batch.grid.rows << batch.grid.level,
                                          indexType: .uint16, indexBuffer: indexBuffers[batch.index],
                                          indexBufferOffset: 0, instanceCount: batch.count)
        }
        encoder.endEncoding()
    }

    private func drawScreen(_ uniforms: FrameUniforms, from picture: MTLTexture, to target: MTLTexture,
                            into commands: MTLCommandBuffer) {
        var uniforms = uniforms
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.label = "screen"
        encoder.setRenderPipelineState(screenPipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(picture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// What the shaders and the culling know about a view of the part of the picture that starts at `x`, `y`.
    func view(_ pose: CameraPose, simTime: Double, x: Int, y: Int, width: Int, height: Int)
        -> (FrameUniforms, Frustum) {
        let forward = SIMD3<Float>(simd_normalize(pose.forward))
        var right = simd_cross(forward, SIMD3<Float>(pose.up))
        if simd_length(right) < 1e-6 { right = simd_cross(forward, abs(forward.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)) }
        right = simd_normalize(right)
        let up = simd_cross(right, forward)

        // Tangents of the angles from the middle of the whole picture to the edges of this tile.
        let focal = Float(profile.height) / (2 * Float(tan(pose.fovY / 2)))
        let left = (Float(x) - Float(profile.width) / 2) / focal
        let top = (Float(profile.height) / 2 - Float(y)) / focal
        let low = SIMD2(left, top - Float(height) / focal)
        let high = SIMD2(left + Float(width) / focal, top)
        let size = high - low, middle = (high + low) / 2
        // No far plane: depth is the near distance over the distance.
        let clipFromView = simd_float4x4(rows: [
            SIMD4(2 / size.x, 0, -2 * middle.x / size.x, 0), SIMD4(0, 2 / size.y, -2 * middle.y / size.y, 0),
            SIMD4(0, 0, 0, Frustum.near), SIMD4(0, 0, 1, 0),
        ])
        let viewFromEye = simd_float4x4(rows: [SIMD4(right, 0), SIMD4(up, 0), SIMD4(forward, 0), SIMD4(0, 0, 0, 1)])

        var uniforms = FrameUniforms()
        uniforms.clipFromEye = clipFromView * viewFromEye
        uniforms.eyeCell = NodeStore.origin(near: pose.position)
        let cell = SIMD3(Double(uniforms.eyeCell.x), Double(uniforms.eyeCell.y), Double(uniforms.eyeCell.z))
        uniforms.eyeOffset = SIMD4(SIMD3<Float>(pose.position - cell), 0)
        let light = simd_normalize(look.light)
        uniforms.light = SIMD4(light.x * right + light.y * up - light.z * forward, 0)
        uniforms.clay = SIMD4(look.clay, 1)
        uniforms.background = SIMD4(look.background, 1)
        uniforms.ambient = look.ambient
        uniforms.exposure = look.exposure
        uniforms.focalPixels = focal
        uniforms.tolerance = profile.tolerance
        uniforms.minimumRadius = profile.minimumRadius
        let ticks = simTime / timeStep, tick = (ticks + 1e-6).rounded(.down)
        uniforms.tick = SceneClock.tick(Int(tick))
        uniforms.tickFraction = Float(max(ticks - tick, 0))
        return (uniforms, Frustum(eye: pose.position, right: right, up: up, forward: forward, low: low, high: high))
    }

    // MARK: Memory

    /// What the limbs are drawn into. Made once for each size.
    private struct Targets {
        let colorSamples: MTLTexture, depthSamples: MTLTexture
        /// One value per pixel: linear colour, and the near distance over the distance.
        let color: MTLTexture, depth: MTLTexture
        var bytes: Int { [colorSamples, depthSamples, color, depth].reduce(0) { $0 + $1.allocatedSize } }
    }

    private func targets(width: Int, height: Int) throws -> Targets {
        if let targets, targets.color.width == width, targets.color.height == height { return targets }
        self.targets = nil
        func texture(_ format: MTLPixelFormat, samples: Int, _ label: String) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = samples > 1 ? .renderTarget : [.renderTarget, .shaderRead]
            descriptor.sampleCount = samples
            descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw RenderError.outOfMemory("a picture of \(width) × \(height)")
            }
            texture.label = label
            return texture
        }
        let made = Targets(colorSamples: try texture(Self.colorFormat, samples: Self.samples, "colour samples"),
                           depthSamples: try texture(Self.depthFormat, samples: Self.samples, "depth samples"),
                           color: try texture(Self.colorFormat, samples: 1, "colour"),
                           depth: try texture(Self.depthFormat, samples: 1, "depth"))
        targets = made
        return made
    }

    private static func pieceBuffer(_ device: MTLDevice, count: Int) throws -> MTLBuffer {
        guard let buffer = device.makeBuffer(length: count * MemoryLayout<SurfacePiece>.stride,
                                             options: [.storageModeShared, .cpuCacheModeWriteCombined]) else {
            throw RenderError.outOfMemory("pieces")
        }
        buffer.label = "pieces"
        return buffer
    }

    /// Two triangles for every cell. Columns close to a ring, rows do not.
    private static func indexBuffer(_ device: MTLDevice, grid: Culling.Grid) throws -> MTLBuffer {
        let columns = 1 << grid.level
        var indices: [UInt16] = []
        for row in 0..<grid.rows {
            for column in 0..<columns {
                let next = (column + 1) % columns
                let a = row * columns + column, b = row * columns + next
                let c = a + columns, d = b + columns
                indices += [a, b, c, b, d, c].map { UInt16($0) }
            }
        }
        guard let buffer = device.makeBuffer(bytes: indices, length: 2 * indices.count, options: .storageModeManaged) else {
            throw RenderError.outOfMemory("grids")
        }
        buffer.label = "grid \(columns) × \(grid.rows)"
        return buffer
    }
}

/// A value that several threads use.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func update(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
