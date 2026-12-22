import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import simd

/// Pictures without a window.
public enum Offscreen {
    /// Larger pictures are put together from tiles, so that they need no more memory than this.
    public static let largestTile = 2560

    /// Draws the scene that `renderer` has, at the size of its profile, and waits for it. `simTime`
    /// is the moment to show, `light` the direction toward the key light in the world.
    public static func render(_ renderer: Renderer, pose: CameraPose, light: SIMD3<Double>, simTime: Double, largestTile: Int = largestTile) throws -> CGImage {
        let width = renderer.profile.width, height = renderer.profile.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.storageMode = .managed
        descriptor.usage = .renderTarget
        guard let texture = renderer.device.makeTexture(descriptor: descriptor),
              let commands = renderer.queue.makeCommandBuffer() else {
            throw RenderError.outOfMemory("a picture of \(width) × \(height)")
        }
        try renderer.encode(pose: pose, light: light, simTime: simTime, into: FrameTarget(commands: commands, texture: texture), largestTile: largestTile)
        let blit = commands.makeBlitCommandEncoder()!
        blit.synchronize(resource: texture)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw RenderError.failed("the GPU gave up: \(error.localizedDescription)") }
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        texture.getBytes(&pixels, bytesPerRow: 4 * width, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw RenderError.failed("no image of \(width) × \(height) can be made")
        }
        return image
    }
}
