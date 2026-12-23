import Metal
import simd

/// Brings a finished picture into a window, whatever the size of either, and lets it come out of the dark
/// and go back into it. Made by `Renderer.presenter()`.
public final class Presenter {
    /// Of what it draws into. Values are encoded as sRGB, so that is the colour space a layer has to have.
    public static let format = MTLPixelFormat.bgra8Unorm

    private struct Uniforms {
        var shade: Float, chance: UInt32
    }

    private let pipeline: MTLRenderPipelineState
    private var frame: UInt32 = 0

    init(device: MTLDevice, library: MTLLibrary) throws {
        pipeline = try Renderer.screenPipeline(device, library, library.makeFunction(name: "presentFragment")!, Self.format)
    }

    /// `picture` is one that the `Renderer` has drawn. `shade` is the share of its light that is let through.
    public func encode(_ picture: MTLTexture, to target: MTLTexture, shade: Double, into commands: MTLCommandBuffer) {
        frame &+= 1
        var uniforms = Uniforms(shade: Float(min(max(shade, 0), 1)), chance: frame)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "present"
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(picture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
