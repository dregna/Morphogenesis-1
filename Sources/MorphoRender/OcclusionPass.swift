import Metal
import simd

/// Finds from the depth of the picture how far neighbouring limbs close places in.
final class OcclusionPass {
    private let occlude: MTLComputePipelineState, smooth: MTLComputePipelineState
    private let device: MTLDevice
    private var rough: MTLTexture?
    /// Of half the size of the picture: the share of light that gets there, the distance, and which way
    /// normals bend where another limb touches.
    private(set) var result: MTLTexture?

    init(device: MTLDevice, library: MTLLibrary) throws {
        self.device = device
        occlude = try device.makeComputePipelineState(function: library.makeFunction(name: "occlude")!)
        smooth = try device.makeComputePipelineState(function: library.makeFunction(name: "smoothOcclusion")!)
    }

    var bytes: Int { [rough, result].compactMap { $0?.allocatedSize }.reduce(0, +) }

    func prepare(width: Int, height: Int) throws {
        guard result?.width != (width + 1) / 2 || result?.height != (height + 1) / 2 else { return }
        (rough, result) = (nil, nil)
        func make() throws -> MTLTexture {
            try Renderer.texture(device, .rgba16Float, width: (width + 1) / 2, height: (height + 1) / 2, usage: [.shaderRead, .shaderWrite], "occlusion")
        }
        (rough, result) = (try make(), try make())
    }

    func encode(depth: MTLTexture, space: ViewSpace, look: LookConfig, taps: Int, into commands: MTLCommandBuffer, timer: PassTimer?) {
        guard let rough, let result else { return }
        var how = OcclusionUniforms(middle: SIMD2(Float(space.width), Float(space.height)) / 2, perPixel: 1 / space.focal,
                                    reach: look.sound(\.light.occlusionReach) * Float(space.height), contactReach: look.sound(\.light.contactReach) * Float(space.height), strength: look.sound(\.light.occlusion), taps: Int32(taps))
        let encoder = commands.makeComputeCommandEncoder()!
        encoder.label = "occlusion"
        timer?.start("occlusion", encoder)
        encoder.setBytes(&how, length: MemoryLayout<OcclusionUniforms>.stride, index: 0)
        let group = MTLSize(width: 8, height: 8, depth: 1), size = MTLSize(width: result.width, height: result.height, depth: 1)
        encoder.setComputePipelineState(occlude)
        encoder.setTexture(depth, index: 0)
        encoder.setTexture(rough, index: 1)
        encoder.dispatchThreads(size, threadsPerThreadgroup: group)
        encoder.setComputePipelineState(smooth)
        encoder.setTexture(rough, index: 0)
        encoder.setTexture(result, index: 1)
        encoder.dispatchThreads(size, threadsPerThreadgroup: group)
        timer?.stop(encoder)
        encoder.endEncoding()
    }
}
