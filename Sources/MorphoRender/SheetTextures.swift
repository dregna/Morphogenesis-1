import Foundation
import Metal
import simd

/// Patterns that all sheets are cut from. They are the same on every start.
struct SheetTextures {
    /// See `makeLace` in the shaders. Three-dimensional, so it can be cut by any surface without being stretched.
    let lace: MTLTexture
    /// Long fibres that wander from top to bottom and cross.
    let tangle: MTLTexture

    var bytes: Int { lace.allocatedSize + tangle.allocatedSize }

    private static let laceSize = 128, tangleSize = 1024

    init(device: MTLDevice, library: MTLLibrary, queue: MTLCommandQueue) throws {
        let volume = MTLTextureDescriptor()
        volume.textureType = .type3D
        volume.pixelFormat = .rg16Float
        (volume.width, volume.height, volume.depth) = (Self.laceSize, Self.laceSize, Self.laceSize)
        volume.mipmapLevelCount = 6
        volume.usage = [.shaderRead, .shaderWrite]
        volume.storageMode = .private
        let plane = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: Self.tangleSize, height: Self.tangleSize, mipmapped: true)
        plane.usage = .shaderRead
        plane.storageMode = .managed
        guard let lace = device.makeTexture(descriptor: volume), let tangle = device.makeTexture(descriptor: plane), let commands = queue.makeCommandBuffer() else {
            throw RenderError.outOfMemory("the patterns of sheets")
        }
        (lace.label, tangle.label) = ("lace", "tangle")
        tangle.replace(region: MTLRegionMake2D(0, 0, Self.tangleSize, Self.tangleSize), mipmapLevel: 0, withBytes: Self.fibres(), bytesPerRow: Self.tangleSize)
        let encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(try device.makeComputePipelineState(function: library.makeFunction(name: "makeLace")!))
        encoder.setTexture(lace, index: 0)
        encoder.dispatchThreads(MTLSize(width: Self.laceSize, height: Self.laceSize, depth: Self.laceSize), threadsPerThreadgroup: MTLSize(width: 4, height: 4, depth: 4))
        encoder.endEncoding()
        let blit = commands.makeBlitCommandEncoder()!
        blit.generateMipmaps(for: lace)
        blit.generateMipmaps(for: tangle)
        blit.endEncoding()
        commands.commit()
        (self.lace, self.tangle) = (lace, tangle)
    }

    /// It repeats in both directions.
    private static func fibres() -> [UInt8] {
        let size = tangleSize
        var light = [Float](repeating: 0, count: size * size), state: UInt64 = 0x5EED
        func chance() -> Float {
            // SplitMix64.
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
        }
        for index in 0..<230 {
            var place = SIMD2(chance(), chance()) * Float(size)
            // Most run along, some astray.
            var angle = (chance() - 0.5) * (index % 4 == 0 ? 2.6 : 0.9)
            let start = angle, length = Int(Float(size) * (0.25 + 0.9 * chance())), strength = 0.25 + 0.75 * chance() * chance()
            let (a, b, c) = (0.004 + 0.012 * chance(), 0.02 + 0.03 * chance(), 6.28 * chance()), wide = 0.8 + 1.4 * chance() * chance() * chance()
            for step in 0..<length {
                let t = Float(step), part = t / Float(length)
                angle = start + 0.7 * sin(a * t + c) + 0.25 * sin(b * t + 2 * c)
                place += SIMD2(sin(angle), cos(angle))
                let bright = strength * min(8 * part, 8 * (1 - part), 1), x = Int(place.x.rounded(.down)), y = Int(place.y.rounded(.down))
                for j in -2...2 {
                    for i in -2...2 {
                        let off = SIMD2(Float(x + i), Float(y + j)) + 0.5 - place
                        let value = bright * exp(-simd_length_squared(off) / (wide * wide)), spot = ((y + j) & (size - 1)) * size + ((x + i) & (size - 1))
                        light[spot] = max(light[spot], value)
                    }
                }
            }
        }
        return light.map { UInt8(min($0, 1) * 255) }
    }
}
