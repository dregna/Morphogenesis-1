import Metal
import simd

/// From the linear picture to the display: the lens, the glow around bright light, and film.
final class PostChain {
    private let device: MTLDevice, library: MTLLibrary, tally: DrawTally
    private let lensPrepare: MTLRenderPipelineState, lens: MTLRenderPipelineState
    private let bloomPrepare: MTLRenderPipelineState, bloomDown: MTLRenderPipelineState, bloomUp: MTLRenderPipelineState
    private var screens: [Parts: MTLRenderPipelineState] = [:]
    private var targets: Targets?

    /// What of it a profile has.
    struct Parts: Hashable {
        var hasLens: Bool, hasBloom: Bool
    }

    private struct Targets {
        let width: Int, height: Int
        /// Of half the size.
        let small: MTLTexture, soft: MTLTexture
        /// Each half as large as the one before.
        let glow: [MTLTexture]
    }

    private static let bloomLevels = 6
    private static let bloomFormat = MTLPixelFormat.rg11b10Float

    init(device: MTLDevice, tally: DrawTally, library: MTLLibrary) throws {
        (self.device, self.library, self.tally) = (device, library, tally)
        func pipeline(_ fragment: String, _ format: MTLPixelFormat, adds: Bool = false) throws -> MTLRenderPipelineState {
            try Renderer.screenPipeline(device, library, library.makeFunction(name: fragment)!, format, adds: adds)
        }
        lensPrepare = try pipeline("lensPrepareFragment", Renderer.colorFormat)
        lens = try pipeline("lensFragment", Renderer.colorFormat)
        bloomPrepare = try pipeline("bloomPrepareFragment", Self.bloomFormat)
        bloomDown = try pipeline("bloomDownFragment", Self.bloomFormat)
        bloomUp = try pipeline("bloomUpFragment", Self.bloomFormat, adds: true)
    }

    var bytes: Int { targets.map { ([$0.small, $0.soft] + $0.glow).reduce(0) { $0 + $1.allocatedSize } } ?? 0 }

    func prepare(_ parts: Parts) throws {
        guard screens[parts] == nil else { return }
        let constants = MTLFunctionConstantValues()
        var (hasLens, hasBloom) = (parts.hasLens, parts.hasBloom)
        constants.setConstantValue(&hasLens, type: .bool, index: 3)
        constants.setConstantValue(&hasBloom, type: .bool, index: 4)
        screens[parts] = try Renderer.screenPipeline(device, library, library.makeFunction(name: "screenFragment", constantValues: constants),
                                                     Renderer.outputFormat)
    }

    func prepare(width: Int, height: Int, parts: Parts) throws {
        try prepare(parts)
        guard targets?.width != width || targets?.height != height else { return }
        targets = nil
        func texture(_ format: MTLPixelFormat, _ divisor: Int, _ label: String) throws -> MTLTexture {
            try Renderer.texture(device, format, width: max((width + divisor - 1) / divisor, 1), height: max((height + divisor - 1) / divisor, 1),
                                 usage: [.renderTarget, .shaderRead], label)
        }
        targets = Targets(width: width, height: height, small: try texture(Renderer.colorFormat, 2, "half the picture"),
                          soft: try texture(Renderer.colorFormat, 2, "out of focus"),
                          glow: try (0..<Self.bloomLevels).map { try texture(Self.bloomFormat, 4 << $0, "bloom") })
    }

    func encode(color: MTLTexture, depth: MTLTexture, to screen: MTLTexture, frame: FrameUniforms, look: LookUniforms, widestBlur: Float, taps: Int,
                parts: Parts, into commands: MTLCommandBuffer, timer: PassTimer?) {
        guard let targets, let screenPipeline = screens[parts] else { return }
        var frame = frame, look = look, how = LensUniforms(widest: max(widestBlur * Float(color.height), 1), taps: Int32(taps))
        func pass(_ name: String, _ pipeline: MTLRenderPipelineState, _ inputs: [MTLTexture?], to output: MTLTexture, keeps: Bool = false) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = output
            pass.colorAttachments[0].loadAction = keeps ? .load : .dontCare
            pass.colorAttachments[0].storeAction = .store
            let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
            encoder.label = name
            timer?.start(name, encoder)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&how, length: MemoryLayout<LensUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 2)
            for (index, input) in inputs.enumerated() { encoder.setFragmentTexture(input, index: index) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            tally.add(triangles: 1)
            timer?.stop(encoder)
            encoder.endEncoding()
        }
        if parts.hasLens || parts.hasBloom { pass("lens", lensPrepare, [color, depth], to: targets.small) }
        if parts.hasLens { pass("lens", lens, [targets.small], to: targets.soft) }
        if parts.hasBloom {
            pass("bloom", bloomPrepare, [parts.hasLens ? targets.soft : targets.small], to: targets.glow[0])
            for index in 1..<targets.glow.count { pass("bloom", bloomDown, [targets.glow[index - 1]], to: targets.glow[index]) }
            for index in (1..<targets.glow.count).reversed() { pass("bloom", bloomUp, [targets.glow[index]], to: targets.glow[index - 1], keeps: true) }
        }
        pass("film", screenPipeline, [color, depth, targets.soft, targets.glow[0]], to: screen)
    }
}
