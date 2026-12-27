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
    /// In `Renderer.outputFormat`. The picture has its size.
    public let texture: MTLTexture

    public init(commands: MTLCommandBuffer, texture: MTLTexture) {
        self.commands = commands
        self.texture = texture
    }
}

/// Of the latest frame that was encoded.
public struct RenderStats: Equatable, Sendable {
    /// Of the limbs in view, each counted once.
    public var triangles = 0
    public var pieces = 0
    /// For these, in one pass.
    public var drawCalls = 0
    /// Of everything, in all passes together: shadows, depth, surfaces, film, hairs and what comes after.
    public var allDrawCalls = 0, allTriangles = 0
    public var visibleLimbs = 0
    public var limbs = 0
    /// Webs and fans in view, and the strands and hairs that are drawn one by one.
    public var visibleSheets = 0
    public var strands = 0
    public var sheetTriangles = 0
    /// Seconds in which the processor chose what to draw, and worked out the energy in the limbs.
    public var cullTime = 0.0
    /// Copied to the GPU for it.
    public var uploadedBytes = 0
    /// Nodes, limbs, pieces, collars, and grids.
    public var geometryBytes = 0
    public var targetBytes = 0
    public var stagingBytes = 0
    /// Seconds that the GPU spent on the latest frame that is complete.
    public var gpuTime = 0.0
    /// The same by passes, if `Renderer.timesPasses`. Passes then wait for each other, so together
    /// they may take longer than a frame does otherwise.
    public var passTimes: [PassTime] = []

    public init() {}
}

/// Draws the organism as `SceneDelta`s describe it. It never sees the living one.
///
/// Use it from one thread at a time. If a frame fails or is dropped the updates that went with it
/// are lost. `revision` is nil from then on, and the caller has to let its `SceneBuilder` start over.
public final class Renderer {
    public static let outputFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let colorFormat = MTLPixelFormat.rgba16Float
    static let depthFormat = MTLPixelFormat.depth32Float
    static let samples = 4
    static let framesInFlight = 3

    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public var profile = RenderProfile.interactive
    public var look = LookConfig()
    /// For measuring only, see `RenderStats.passTimes`.
    public var timesPasses = false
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
    let sheetStore: MembraneStore
    /// What the picture shows. The shadows have their own.
    private let picture: LimbView
    private let tally = DrawTally()
    private let shadows: ShadowPass
    private let occlusion: OcclusionPass
    private let filaments: FilamentPass
    private let post: PostChain
    private let library: MTLLibrary
    private let indexBuffers: [MTLBuffer]
    private let depthPipeline: MTLRenderPipelineState
    /// For limbs finer than a pixel, which cover only some of its samples.
    private let fineDepthPipeline: MTLRenderPipelineState
    private let airPipeline: MTLRenderPipelineState
    private let hairPipeline: MTLRenderPipelineState
    /// Whether the scene has a limb that withers from behind.
    private var hasWithered = false
    /// Whether limbs of any size may cover a part of their samples only, as they do where they are all but dark.
    private var hasDusk = false
    private var heirs: Set<BranchID> = []
    private var life: UUID?
    /// What has given way and is left out of the picture, since it was once out of it.
    private(set) var departed = Departed()
    /// Limbs that have given way and are still shown.
    public var waitingLimbs: Int { departed.waiting }
    /// Shows again all that was left out, for a picture that has nothing to do with the last.
    public func recall() { departed = Departed() }
    /// Whether a limb of the scene is not left out.
    public func shows(_ id: BranchID) -> Bool { departed.limbs[id] == nil }
    private var surfacePipelines: [SurfaceParts: SurfacePipelines] = [:]
    /// `LimbFlow`s of all limbs, for each frame in flight.
    private var flowBuffers: [MTLBuffer]
    private let breathing: BreathingPass
    /// Everything about the limbs as they are drawn in the frame at hand, for shaders that call for `Limbs`.
    private var drawnLimbs: [MTLBuffer] = []
    private let collarPipelines: CollarPipelines
    /// The first finds what is in front, the second draws just that and what is empty, and the third all that lies before it.
    private let depthStates: (find: MTLDepthStencilState, same: MTLDepthStencilState, before: MTLDepthStencilState)
    private var targets: Targets?
    /// For each frame in flight one, since it is read only when its frame is complete.
    private lazy var timers = (0..<Self.framesInFlight).map { _ in PassTimer(device: device) }

    /// What a profile's surfaces are drawn with.
    private struct SurfaceParts: Hashable {
        let hasShadows: Bool, hasOcclusion: Bool, shadowTaps: Int
        /// Whether something may be withering from behind.
        let hasWithered: Bool

        init(_ profile: RenderProfile, hasWithered: Bool) {
            self.hasWithered = hasWithered
            hasShadows = profile.shadowSize > 0 && profile.shadowTaps > 0
            hasOcclusion = profile.occlusionTaps > 0
            shadowTaps = hasShadows ? profile.shadowTaps : 0
        }
    }

    private struct SurfacePipelines {
        let limbs: MTLRenderPipelineState
        let sheets: SheetPipelines.Surface
    }

    /// How what is drawn goes together with what is behind it.
    enum Blending { case none, covers, filters }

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
    private let passTimes = Locked<[PassTime]>([])

    public init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw RenderError.failed("the GPU gives no command queue") }
        self.queue = queue
        store = try NodeStore(device: device)
        sheetStore = try MembraneStore(device: device, staging: store.staging)
        picture = try LimbView(device: device, tally: tally, framesInFlight: Self.framesInFlight, hasCollars: true)
        indexBuffers = try LimbView.indexBuffers(device)
        flowBuffers = try (0..<Self.framesInFlight).map { _ in try Self.flowBuffer(device, count: 1 << 12) }
        library = try ShaderLibrary.make(device: device)
        shadows = try ShadowPass(device: device, tally: tally, library: library, framesInFlight: Self.framesInFlight)
        breathing = try BreathingPass(device: device, library: library)
        occlusion = try OcclusionPass(device: device, library: library)
        filaments = try FilamentPass(device: device, tally: tally, library: library, queue: queue, framesInFlight: Self.framesInFlight)
        post = try PostChain(device: device, tally: tally, library: library)
        collarPipelines = try CollarPipelines(device: device, library: library)
        depthPipeline = try Self.limbPipeline(device, library, nil, vertex: "depthVertex")
        fineDepthPipeline = try Self.limbPipeline(device, library, library.makeFunction(name: "fineDepthFragment"), vertex: "depthVertex")
        airPipeline = try Self.limbPipeline(device, library, library.makeFunction(name: "airFragment"), vertex: "airVertex", hasColor: true)
        hairPipeline = try Self.limbPipeline(device, library, library.makeFunction(name: "hairFragment"), vertex: "hairVertex", hasColor: true, blending: .covers)
        // The far end is at 0, where floats are finest.
        depthStates = (Self.depthState(device, .greater, writes: true), Self.depthState(device, .equal, writes: false),
                       Self.depthState(device, .greater, writes: false))
    }

    /// For a window, with the same shaders.
    public func presenter() throws -> Presenter { try Presenter(device: device, library: library) }

    private static func flowBuffer(_ device: MTLDevice, count: Int) throws -> MTLBuffer {
        guard let buffer = device.makeBuffer(length: count * MemoryLayout<LimbFlow>.stride, options: .storageModeShared) else {
            throw RenderError.outOfMemory("the energy of limbs")
        }
        buffer.label = "flows"
        return buffer
    }

    static func depthState(_ device: MTLDevice, _ comparison: MTLCompareFunction, writes: Bool) -> MTLDepthStencilState {
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = comparison
        depth.isDepthWriteEnabled = writes
        return device.makeDepthStencilState(descriptor: depth)!
    }

    static func limbPipeline(_ device: MTLDevice, _ library: MTLLibrary, _ fragment: MTLFunction?, vertex: String = "surfaceVertex",
                                     hasColor: Bool = false, blending: Blending = .none) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = fragment?.name ?? vertex
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = fragment
        if hasColor { descriptor.colorAttachments[0].pixelFormat = colorFormat }
        if blending == .filters {
            // The second colour says what share of each colour is kept back, and of what is left of the background.
            descriptor.colorAttachments[0].isBlendingEnabled = true
            descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSource1Color
            descriptor.colorAttachments[0].sourceAlphaBlendFactor = .zero
            descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSource1Alpha
        }
        if blending == .covers {
            // The colour comes multiplied with its share. The fourth channel keeps what is left of what is behind.
            descriptor.colorAttachments[0].isBlendingEnabled = true
            descriptor.colorAttachments[0].sourceAlphaBlendFactor = .zero
            descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        }
        descriptor.depthAttachmentPixelFormat = depthFormat
        descriptor.rasterSampleCount = samples
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// A pass over a whole texture.
    static func screenPipeline(_ device: MTLDevice, _ library: MTLLibrary, _ fragment: MTLFunction, _ format: MTLPixelFormat,
                               adds: Bool = false) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = fragment.name
        descriptor.vertexFunction = library.makeFunction(name: "screenVertex")
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = format
        if adds {
            descriptor.colorAttachments[0].isBlendingEnabled = true
            descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
        }
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    private func surfacePipeline(_ parts: SurfaceParts) throws -> SurfacePipelines {
        if let known = surfacePipelines[parts] { return known }
        let constants = MTLFunctionConstantValues()
        var (hasShadows, hasOcclusion, taps, hasWithered) = (parts.hasShadows, parts.hasOcclusion, Int32(parts.shadowTaps), parts.hasWithered)
        constants.setConstantValue(&hasShadows, type: .bool, index: 0)
        constants.setConstantValue(&hasOcclusion, type: .bool, index: 1)
        constants.setConstantValue(&taps, type: .int, index: 2)
        constants.setConstantValue(&hasWithered, type: .bool, index: 5)
        let made = SurfacePipelines(limbs: try Self.limbPipeline(device, library, library.makeFunction(name: "surfaceFragment", constantValues: constants), hasColor: true),
                                    sheets: try SheetPipelines.surface(device, library, constants))
        surfacePipelines[parts] = made
        return made
    }

    /// Makes ready what these profiles are drawn with. Where the system has not kept it from another time that takes about a second,
    /// which would otherwise pass when a profile is chosen, in the middle of a picture.
    public func prepare(for profiles: [RenderProfile]) throws {
        for profile in profiles {
            for hasWithered in [false, true] { _ = try surfacePipeline(SurfaceParts(profile, hasWithered: hasWithered)) }
            for hasLens in Set([false, profile.lensTaps > 0]) { try post.prepare(PostChain.Parts(hasLens: hasLens, hasBloom: profile.hasBloom)) }
        }
    }

    public var stats: RenderStats {
        var stats = latest
        stats.limbs = store.limbs.count
        stats.geometryBytes = store.bufferBytes + sheetStore.records.buffer.length + filaments.bytes + picture.bytes + breathing.bytes + shadows.geometryBytes + (indexBuffers + flowBuffers).reduce(0) { $0 + $1.length }
        stats.targetBytes = (targets?.bytes ?? 0) + shadows.bytes + occlusion.bytes + post.bytes
        stats.stagingBytes = store.staging.allocatedBytes
        stats.gpuTime = gpuTime.value
        stats.passTimes = passTimes.value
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
        if delta.life != life { (life, departed) = (delta.life, Departed()) }
        if delta.base == nil { (hasWithered, hasDusk) = (false, delta.hasDusk) }
        // Once it has begun it goes on for as long as the life does.
        hasWithered = hasWithered || delta.hasDusk || delta.limbs.contains { $0.record.life.front > LimbLife().front || $0.record.lifeBefore.front > LimbLife().front }
        do {
            try store.apply(delta)
            try sheetStore.apply(delta, limbs: store)
            if store.staging.pendingBytes > mostPending { try upload() }
        } catch {
            // Done by half. What is pending is of no use any more, and its memory may be what is missing.
            lostScene.value = scene
            store.staging.discard()
            throw error
        }
        heirs = delta.heirs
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
    ///
    /// `light` is the direction toward the key light in the world, `usualLight` if it is none. It is for the caller to choose, and
    /// does not follow the eye unless the caller has it do so.
    ///
    /// A picture larger than `largestTile` is drawn in parts, which takes less memory but more time.
    public func encode(pose: CameraPose, light: SIMD3<Double>, simTime: Double, into target: FrameTarget, largestTile: Int = .max) throws {
        settleLatestFrame()
        if isLost { throw RenderError.lostScene }
        let pose = local(pose)
        let width = target.texture.width, height = target.texture.height, space = ViewSpace(pose, width: width, height: height)
        let tiles = Tile.covering(width: width, height: height, largest: largestTile)
        let targets = try self.targets(width: width, height: height, tiles: tiles)
        let needs = SurfaceParts(profile, hasWithered: hasWithered), (hasShadows, hasOcclusion) = (needs.hasShadows, needs.hasOcclusion), surface = try surfacePipeline(needs)
        let parts = PostChain.Parts(hasLens: profile.lensTaps > 0 && pose.aperture > 0, hasBloom: profile.hasBloom)
        try post.prepare(width: width, height: height, parts: parts)
        if hasOcclusion { try occlusion.prepare(width: width, height: height) }
        if hasShadows { try shadows.prepareMaps(size: profile.shadowSize) }

        let toLight = Self.direction(light)
        var lamp = ShadowUniforms()
        if hasShadows {
            lamp = shadows.aim(for: space, light: toLight, lamp: max(look.sound(\.light.lampSize), 1e-3), bounds: bounds(), isSteady: hasWithered) {
                var uniforms = self.uniforms($0, light: toLight, tile: $0.whole, simTime: simTime)
                (uniforms.tolerance, uniforms.minimumRadius) = (0.75, 0.5)
                uniforms.start = departed.shadowStart
                return uniforms
            }
        }
        let start = DispatchTime.now().uptimeNanoseconds
        if hasDusk {
            departed.update(store, sheets: sheetStore.sheets, heirs: heirs, frustum: space.frustum(space.whole), lamp: hasShadows ? shadows.nearby : nil,
                            frame: self.uniforms(space, light: toLight, tile: space.whole, simTime: simTime), time: simTime, thread: profile.hasFilaments ? 1.6 * look.filaments.threadLength : 0)
        }
        let uniforms = self.uniforms(space, light: toLight, tile: space.whole, simTime: simTime), lookUniforms = LookUniforms(look, path: store.origin.path)
        let limbs = store.limbs, detail = Culling.Detail(largestTurn: profile.largestTurn), frustum = space.frustum(space.whole)
        DispatchQueue.concurrentPerform(iterations: hasShadows ? 2 + shadows.choices : 2) { index in
            if index == 0 {
                picture.choose(from: limbs, frustum: frustum, frame: uniforms, detail: detail, departed: departed)
            } else if index == 1 {
                filaments.choose(from: sheetStore, limbs: limbs, frustum: frustum, frame: uniforms, departed: departed, lamp: hasShadows ? shadows.nearby : nil,
                                 look: lookUniforms, profile: profile)
            } else {
                shadows.choose(index - 2, from: limbs, departed: departed)
            }
        }
        let flows = store.flows(at: uniforms, look: lookUniforms)
        latest.cullTime = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9

        // From here on `slot` is this frame's, but until one of those in flight is complete its memory is not.
        let slot = frame % Self.framesInFlight
        if let error = injected.preparation { throw error }
        try picture.prepare(slot: slot)
        try filaments.prepare(slot: slot, sheets: sheetStore)
        if hasShadows { try shadows.prepare(slot: slot) }
        try breathing.prepare(store, flows: flows)
        if flowBuffers[slot].length < flows.count * MemoryLayout<LimbFlow>.stride {
            flowBuffers[slot] = try Self.flowBuffer(device, count: flows.count * 3 / 2)
        }
        latest.triangles = picture.culling.triangleCount
        latest.pieces = picture.culling.pieceCount
        latest.drawCalls = picture.batches.count
        latest.visibleLimbs = picture.culling.visibleLimbs
        (latest.visibleSheets, latest.strands, latest.sheetTriangles) = filaments.counts

        // Nothing throws after this.
        available.wait()
        frame += 1
        tally.reset()
        let commands = target.commands, hasUploads = !store.staging.isEmpty
        latest.uploadedBytes = store.staging.pendingBytes + uploadedAlone
        uploadedAlone = 0
        let returnStaging = store.staging.flush(into: commands)
        let finish = Once { [available] in
            available.signal()
            returnStaging()
        }
        let timer = timesPasses ? timers[slot] : nil
        timer?.reset()
        commands.addCompletedHandler { [gpuTime, passTimes, scene, lostScene, failure = injected.execution] commands in
            if commands.error ?? failure != nil {
                lostScene.update { $0 = max($0, scene) }
            } else {
                gpuTime.value = commands.gpuEndTime - commands.gpuStartTime
                passTimes.value = timer?.result() ?? []
            }
            finish()
        }
        latestFrame = (commands, hasUploads, finish)
        picture.fill(slot: slot)
        flows.withUnsafeBytes { if let bytes = $0.baseAddress { flowBuffers[slot].contents().copyMemory(from: bytes, byteCount: $0.count) } }
        drawnLimbs = limbBuffers
        drawnLimbs[2] = breathing.encode(uniforms, store: store, flows: flows, flowBuffer: flowBuffers[slot], look: lookUniforms, into: commands, timer: timer)
        if picture.hasCollarsToShape {
            let encoder = commands.makeComputeCommandEncoder(dispatchType: .concurrent)!
            encoder.label = "collars"
            timer?.start("collars", encoder)
            picture.shapeCollars(uniforms, slot: slot, limbs: drawnLimbs, rest: store.girths.buffer, pipelines: collarPipelines, with: encoder)
            timer?.stop(encoder)
            encoder.endEncoding()
        }
        filaments.fill(slot: slot)
        filaments.shape(uniforms, slot: slot, limbs: drawnLimbs, sheets: sheetStore.records.buffer,
                        flows: flowBuffers[slot], look: lookUniforms, into: commands, timer: timer)
        if hasShadows {
            shadows.fill(slot: slot)
            shadows.draw(slot: slot, limbs: drawnLimbs, indices: indexBuffers, into: commands, timer: timer) { lamp, encoder in
                filaments.drawShadows(lamp, eye: uniforms, slot: slot, sheets: sheetStore.records.buffer, look: lookUniforms, with: encoder)
            }
        }

        // First only what is in front, so that each pixel is given its material once, and so that
        // it is known how closely limbs crowd.
        let frames = tiles.map { self.uniforms(space, light: toLight, tile: $0, simTime: simTime) }
        for (tile, frame) in zip(tiles, frames) {
            drawDepth(frame, tile: tile, slot: slot, look: lookUniforms, targets: targets, into: commands, timer: timer)
            if tiles.count > 1 { targets.keep(tile, color: false, into: commands) }
        }
        if hasOcclusion {
            occlusion.encode(depth: targets.depth, space: space, look: look, taps: profile.occlusionTaps, into: commands, timer: timer)
        }
        for (tile, frame) in zip(tiles, frames) {
            if tiles.count > 1 { drawDepth(frame, tile: tile, slot: slot, look: lookUniforms, targets: targets, into: commands, timer: timer) }
            drawSurface(frame, space: space, tile: tile, slot: slot, pipeline: surface, look: lookUniforms, lamp: lamp, targets: targets,
                        into: commands, timer: timer)
            if tiles.count > 1 { targets.keep(tile, color: true, into: commands) }
        }
        post.encode(color: targets.color, depth: targets.depth, to: target.texture, frame: uniforms, look: lookUniforms, widestBlur: look.sound(\.film.widestBlur),
                    taps: profile.lensTaps, parts: parts, into: commands, timer: timer)
        (latest.allDrawCalls, latest.allTriangles) = (tally.calls, tally.triangles)
    }

    /// Toward the key light if nobody says anything else: from above, and to the left of the front.
    public static let usualLight = simd_normalize(SIMD3(-0.55, 0.72, 0.42))

    static func direction(_ light: SIMD3<Double>) -> SIMD3<Float> {
        let largest = simd_abs(light).max()
        guard light.x.isFinite, light.y.isFinite, light.z.isFinite, largest > 0 else { return SIMD3<Float>(usualLight) }
        // Not by the square of what may be huge or tiny.
        return SIMD3<Float>(simd_normalize(light / largest))
    }

    /// Everything about the limbs at rest, for shaders that call for `Limbs`.
    var limbBuffers: [MTLBuffer] {
        [store.records.buffer, store.shapes.buffer, store.girths.buffer, store.origins.buffer]
    }

    /// As seen from the scene's origin, like all else that is drawn.
    private func local(_ pose: CameraPose) -> CameraPose {
        var pose = pose
        pose.position -= store.origin.place
        return pose
    }

    /// A sphere around all limbs.
    private func bounds() -> (center: SIMD3<Double>, radius: Double) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for limb in store.limbs {
            let whole = limb.bounds.whole, size = whole.reach + whole.girth
            (low, high) = (simd_min(low, whole.center - size), simd_max(high, whole.center + size))
        }
        guard low.x <= high.x else { return (.zero, 1) }
        return (SIMD3<Double>(low + high) / 2, max(Double(simd_length(high - low)) / 2, 1e-3))
    }

    private func drawDepth(_ uniforms: FrameUniforms, tile: Tile, slot: Int, look: LookUniforms, targets: Targets, into commands: MTLCommandBuffer, timer: PassTimer?) {
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = targets.depthSamples
        pass.depthAttachment.resolveTexture = targets.depthTile
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .storeAndMultisampleResolve
        pass.depthAttachment.clearDepth = 0
        let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.label = "depth"
        timer?.start("depth", encoder)
        encoder.setViewport(tile.viewport)
        encoder.setDepthStencilState(depthStates.find)
        var uniforms = uniforms
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        picture.draw(uniforms, slot: slot, limbs: drawnLimbs, indices: indexBuffers, with: encoder) {
            $0.level <= 3 || hasDusk ? fineDepthPipeline : depthPipeline
        }
        timer?.stop(encoder)
        timer?.start("depth of sheets", encoder)
        encoder.setVertexBuffer(flowBuffers[slot], offset: 0, index: 11)
        filaments.drawDepth(uniforms, slot: slot, limbs: drawnLimbs, sheets: sheetStore.records.buffer, look: look, with: encoder)
        timer?.stop(encoder)
        encoder.endEncoding()
    }

    private func drawSurface(_ uniforms: FrameUniforms, space: ViewSpace, tile: Tile, slot: Int, pipeline: SurfacePipelines, look: LookUniforms,
                             lamp: ShadowUniforms, targets: Targets, into commands: MTLCommandBuffer, timer: PassTimer?) {
        var uniforms = uniforms, look = look, lamp = lamp
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.colorSamples
        pass.colorAttachments[0].resolveTexture = targets.colorTile
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = targets.depthSamples
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .dontCare
        let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.label = "surface"
        timer?.start("surface", encoder)
        encoder.setViewport(tile.viewport)
        encoder.setDepthStencilState(depthStates.same)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBuffer(store.records.buffer, offset: 0, index: 1)
        encoder.setFragmentBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 2)
        encoder.setFragmentBytes(&lamp, length: MemoryLayout<ShadowUniforms>.stride, index: 3)
        for (index, map) in shadows.maps.enumerated() { encoder.setFragmentTexture(map, index: index) }
        encoder.setFragmentTexture(profile.occlusionTaps > 0 ? occlusion.result : nil, index: 2)
        encoder.setVertexBuffer(flowBuffers[slot], offset: 0, index: 9)
        encoder.setFragmentBuffer(flowBuffers[slot], offset: 0, index: 5)
        encoder.setVertexBuffer(flowBuffers[slot], offset: 0, index: 11)
        encoder.setVertexBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 10)
        encoder.setVertexBuffer(store.girths.buffer, offset: 0, index: 12)
        picture.draw(uniforms, slot: slot, limbs: drawnLimbs, indices: indexBuffers, with: encoder) { _ in pipeline.limbs }
        timer?.stop(encoder)
        timer?.start("strands", encoder)
        encoder.setFragmentTexture(targets.depthTile, index: 3)
        filaments.drawSurface(uniforms, slot: slot, limbs: drawnLimbs, sheets: sheetStore.records.buffer, look: look, pipelines: pipeline.sheets, with: encoder)
        timer?.stop(encoder)

        // The air, wherever there is nothing else.
        let (low, high) = space.window(tile)
        var window = SIMD4(lowHalf: (low + high) / 2, highHalf: (high - low) / 2)
        encoder.setRenderPipelineState(airPipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setVertexBytes(&window, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        tally.add(triangles: 1)

        // These let through what is behind them, so they come last.
        encoder.setDepthStencilState(depthStates.before)
        timer?.start("film", encoder)
        filaments.drawFilm(uniforms, slot: slot, pipelines: pipeline.sheets, with: encoder)
        timer?.stop(encoder)
        if profile.hasHairs {
            timer?.start("hairs", encoder)
            encoder.setVertexBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 9)
            encoder.setVertexBuffer(store.girths.buffer, offset: 0, index: 12)
            encoder.setCullMode(.back)
            picture.draw(uniforms, slot: slot, limbs: drawnLimbs, indices: indexBuffers, with: encoder) { grid in
                Self.hairGrids.contains(grid) ? hairPipeline : nil
            }
            timer?.stop(encoder)
        }
        encoder.endEncoding()
    }

    /// Finer limbs are too small on screen for hairs. Collars have none.
    private static let hairGrids = Culling.levels.filter { $0 >= 5 }.map { Culling.Grid(level: $0, rows: Culling.tubeRows) }

    /// What the shaders and the culling know about a view of the scene in the size of the profile, or a part of it.
    func view(_ pose: CameraPose, light: SIMD3<Float> = SIMD3(0, 1, 0), simTime: Double, x: Int, y: Int, width: Int, height: Int) -> (FrameUniforms, Frustum) {
        let space = ViewSpace(local(pose), width: profile.width, height: profile.height), tile = Tile(x: x, y: y, width: width, height: height)
        return (uniforms(space, light: light, tile: tile, simTime: simTime), space.frustum(tile))
    }

    private func uniforms(_ space: ViewSpace, light: SIMD3<Float>, tile: Tile, simTime: Double) -> FrameUniforms {
        var uniforms = FrameUniforms()
        let position = space.pose.position
        uniforms.clipFromEye = space.clipFromEye(tile)
        uniforms.eyeCell = NodeStore.origin(near: position)
        let cell = SIMD3(Double(uniforms.eyeCell.x), Double(uniforms.eyeCell.y), Double(uniforms.eyeCell.z))
        uniforms.eyeOffset = SIMD4(SIMD3<Float>(position - cell), 0)
        uniforms.light = SIMD4(light, 0)
        let rim = space.direction(look.light.rimDirection)
        uniforms.rim = SIMD4(rim.sum().isFinite ? rim : space.up, 0)
        (uniforms.right, uniforms.up, uniforms.forward) = (SIMD4(space.right, 0), SIMD4(space.up, 0), SIMD4(space.forward, 0))
        uniforms.corner = SIMD2(Float(tile.x), Float(tile.y))
        uniforms.focalPixels = space.focal
        uniforms.tolerance = profile.tolerance
        uniforms.minimumRadius = profile.minimumRadius
        uniforms.focusDistance = Float(max(space.pose.focusDistance, 1e-6))
        uniforms.blur = profile.lensTaps == 0 ? 0 : 0.5 * Float(space.pose.aperture) * space.focal / uniforms.focusDistance
        let ticks = simTime / timeStep, tick = (ticks + 1e-6).rounded(.down)
        uniforms.tick = SceneClock.tick(Int(tick))
        uniforms.tickFraction = Float(max(ticks - tick, 0))
        uniforms.timeStep = Float(timeStep)
        (uniforms.beat, uniforms.beatPart) = Self.beat(at: simTime, look, path: store.origin.path)
        uniforms.start = departed.start
        return uniforms
    }

    /// See `FrameUniforms.beat`. `path` is how far crests have come when they pass the scene's origin.
    static func beat(at simTime: Double, _ look: LookConfig, path: Double = 0) -> (Int32, Float) {
        // Fast enough to be a flicker, and not backward.
        let speed = min(max(look.sound(\.glow.crestSpeed), 0), 1000)
        let spacing = LookUniforms(look).crestSpacing, beats = simTime * Double(speed / spacing) - path / Double(spacing), beat = beats.rounded(.down)
        return (Int32(truncatingIfNeeded: Int(beat)), Float(beats - beat))
    }

    // MARK: Memory

    /// What the limbs are drawn into. Made once for each size.
    private struct Targets {
        /// Of the size of the largest tile.
        let colorSamples: MTLTexture, depthSamples: MTLTexture
        /// One value per pixel: linear colour, and the near distance over the distance. First of a
        /// tile, then of the whole picture. They are the same if that is one tile.
        let colorTile: MTLTexture, depthTile: MTLTexture
        let color: MTLTexture, depth: MTLTexture

        var bytes: Int {
            let all = [colorSamples, depthSamples, color, depth] + (colorTile === color ? [] : [colorTile, depthTile])
            return all.reduce(0) { $0 + $1.allocatedSize }
        }

        /// Puts a tile in its place.
        func keep(_ tile: Tile, color isColor: Bool, into commands: MTLCommandBuffer) {
            let blit = commands.makeBlitCommandEncoder()!
            let from: MTLTexture = isColor ? colorTile : depthTile, to: MTLTexture = isColor ? color : depth
            blit.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: tile.width, height: tile.height, depth: 1), to: to,
                      destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: tile.x, y: tile.y, z: 0))
            blit.endEncoding()
        }
    }

    static func texture(_ device: MTLDevice, _ format: MTLPixelFormat, width: Int, height: Int, samples: Int = 1, usage: MTLTextureUsage,
                        _ label: String) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = usage
        descriptor.sampleCount = samples
        descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RenderError.outOfMemory("a picture of \(width) × \(height)")
        }
        texture.label = label
        return texture
    }

    private func targets(width: Int, height: Int, tiles: [Tile]) throws -> Targets {
        let tileWidth = tiles.map(\.width).max()!, tileHeight = tiles.map(\.height).max()!
        if let targets, targets.color.width == width, targets.color.height == height, targets.colorSamples.width == tileWidth,
           targets.colorSamples.height == tileHeight { return targets }
        self.targets = nil
        func make(_ format: MTLPixelFormat, _ width: Int, _ height: Int, _ label: String) throws -> MTLTexture {
            try Self.texture(device, format, width: width, height: height, usage: [.renderTarget, .shaderRead], label)
        }
        func samples(_ format: MTLPixelFormat, _ label: String) throws -> MTLTexture {
            try Self.texture(device, format, width: tileWidth, height: tileHeight, samples: Self.samples, usage: .renderTarget, label)
        }
        let color = try make(Self.colorFormat, width, height, "colour"), depth = try make(Self.depthFormat, width, height, "depth")
        let made = Targets(colorSamples: try samples(Self.colorFormat, "colour samples"), depthSamples: try samples(Self.depthFormat, "depth samples"),
                           colorTile: tiles.count == 1 ? color : try make(Self.colorFormat, tileWidth, tileHeight, "tile"),
                           depthTile: tiles.count == 1 ? depth : try make(Self.depthFormat, tileWidth, tileHeight, "depth of tile"),
                           color: color, depth: depth)
        targets = made
        return made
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
