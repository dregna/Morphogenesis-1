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
    /// With `keepsShape` a target of other proportions has black beside the picture, or above and below it, instead of a picture that is stretched.
    public func encode(_ picture: MTLTexture, to target: MTLTexture, shade: Double, keepsShape: Bool = false, into commands: MTLCommandBuffer) {
        frame &+= 1
        var uniforms = Uniforms(shade: Float(min(max(shade, 0), 1)), chance: frame)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = keepsShape ? .clear : .dontCare
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "present"
        if keepsShape {
            let scale = min(Double(target.width) / Double(picture.width), Double(target.height) / Double(picture.height))
            let wide = min((Double(picture.width) * scale).rounded(), Double(target.width)), high = min((Double(picture.height) * scale).rounded(), Double(target.height))
            encoder.setViewport(MTLViewport(originX: ((Double(target.width) - wide) / 2).rounded(.down), originY: ((Double(target.height) - high) / 2).rounded(.down), width: wide, height: high, znear: 0, zfar: 1))
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(picture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
