import Foundation
import Metal
import MorphoCamera
import simd

/// Draws what the key light sees: a fine map of what is in focus and a wide one of what is around it.
///
/// The lamp looks on like any other eye, from outside the organism, so limbs are chosen and drawn for
/// it just as for the picture. Collars are left out: they rest on their hosts and hide nothing more.
final class ShadowPass {
    private let views: [LimbView]
    private let pipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let device: MTLDevice
    private(set) var maps: [MTLTexture] = []
    private var spaces: [ViewSpace] = []
    private var frames: [FrameUniforms] = []

    init(device: MTLDevice, tally: DrawTally, library: MTLLibrary, framesInFlight: Int) throws {
        self.device = device
        views = try (0..<2).map { _ in try LimbView(device: device, tally: tally, framesInFlight: framesInFlight, hasCollars: false) }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "shadows"
        descriptor.vertexFunction = library.makeFunction(name: "shadowVertex")
        descriptor.depthAttachmentPixelFormat = Renderer.depthFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        depthState = Renderer.depthState(device, .greater, writes: true)
    }

    var bytes: Int { maps.reduce(0) { $0 + $1.allocatedSize } }
    var geometryBytes: Int { views.reduce(0) { $0 + $1.bytes } }

    /// Makes maps of `size` for the fine one and half that for the wide one.
    func prepareMaps(size: Int) throws {
        guard maps.first?.width != size else { return }
        maps = []
        maps = try [size, size / 2].map { size in
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.depthFormat, width: size, height: size, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.renderTarget, .shaderRead]
            guard let map = device.makeTexture(descriptor: descriptor) else { throw RenderError.outOfMemory("shadows of \(size) × \(size)") }
            map.label = "shadows"
            return map
        }
    }

    /// How far off a lamp stands that does not go by the size of the body: farther than bodies are large today, by some three times. For one that outgrows
    /// this it stands twice as far off, and so on; in the picture where that happens all shadows shift once, a little.
    private static let steadyDistance = 512.0

    /// Places the lamp for a picture, and returns what the picture's shaders have to know about it.
    /// `bounds` is a sphere around the organism. In a life in which limbs wither away an axis goes from one tick to the next with all its length, and that
    /// sphere shrinks with it. If `isSteady` the lamp does not go by it, or all shadows in the picture would leap.
    func aim(for space: ViewSpace, light: SIMD3<Float>, lamp: Float, bounds: (center: SIMD3<Double>, radius: Double), isSteady: Bool,
             uniforms: (ViewSpace) -> FrameUniforms) -> ShadowUniforms {
        let pose = space.pose, half = tan(pose.fovY / 2), aspect = Double(space.width) / Double(space.height)
        let seen = 1.15 * pose.focusDistance * half * (1 + aspect * aspect).squareRoot()
        let focus = pose.position + simd_normalize(pose.forward) * pose.focusDistance, direction = SIMD3<Double>(light)
        var result = ShadowUniforms()
        result.lamp = lamp
        spaces = []
        for (index, reach) in [seen, 6 * seen].enumerated() {
            let isWhole = reach >= bounds.radius && !isSteady
            let center = isWhole ? bounds.center : focus, radius = isWhole ? bounds.radius : reach
            // Beyond all that might stand in its light, and far enough for shadows to be nearly parallel.
            var distance = max(simd_distance(center, bounds.center) + bounds.radius + 0.1 * radius, 3 * radius)
            if isSteady { distance = Self.steadyDistance * exp2(max(log2(distance / Self.steadyDistance), 0).rounded(.up)) }
            let half = asin(min(radius / distance, 0.9)), size = maps[index].width
            let lampPose = CameraPose(position: center + distance * direction, forward: -direction, up: pose.up, fovY: 2 * half,
                                      focusDistance: distance, aperture: 0)
            let view = ViewSpace(lampPose, width: size, height: size), across = Float(2 * distance * tan(half))
            spaces.append(view)
            var shift = matrix_identity_float4x4
            shift.columns.3 = SIMD4(SIMD3<Float>(pose.position - lampPose.position), 1)
            let matrix = view.clipFromEye(view.whole) * shift
            if index == 0 { result.clipFromEye.0 = matrix } else { result.clipFromEye.1 = matrix }
            result.texel[index] = across / Float(size)
            result.uvPerUnit[index] = 1 / across
            result.size[index] = Float(size)
            result.search[index] = 0.35 * Float(radius)
        }
        frames = spaces.map(uniforms)
        return result
    }

    /// What the finer map shows, for whoever else casts shadows.
    var nearby: Frustum { spaces[0].frustum(spaces[0].whole) }

    /// `choose` may run on several threads, each with an index of its own.
    var choices: Int { views.count }
    func choose(_ index: Int, from limbs: ContiguousArray<NodeStore.Limb>, departed: Departed) {
        views[index].choose(from: limbs, frustum: spaces[index].frustum(spaces[index].whole), frame: frames[index], detail: .shadows, departed: departed)
    }

    func prepare(slot: Int) throws { for view in views { try view.prepare(slot: slot) } }
    func fill(slot: Int) { for view in views { view.fill(slot: slot) } }

    /// `others` adds what is no limb to a map.
    func draw(slot: Int, limbs: [MTLBuffer], indices: [MTLBuffer], into commands: MTLCommandBuffer, timer: PassTimer?,
              others: (FrameUniforms, MTLRenderCommandEncoder) -> Void) {
        for (index, view) in views.enumerated() {
            let pass = MTLRenderPassDescriptor()
            pass.depthAttachment.texture = maps[index]
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .store
            pass.depthAttachment.clearDepth = 0
            let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
            encoder.label = "shadows"
            timer?.start("shadows", encoder)
            encoder.setDepthStencilState(depthState)
            view.draw(frames[index], slot: slot, limbs: limbs, indices: indices, with: encoder) { _ in pipeline }
            timer?.stop(encoder)
            timer?.start("shadows of sheets", encoder)
            others(frames[index], encoder)
            timer?.stop(encoder)
            encoder.endEncoding()
        }
    }
}
