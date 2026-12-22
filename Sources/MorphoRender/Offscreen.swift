import CoreGraphics
import Foundation
import Metal
import MorphoCamera

/// Pictures without a window.
public enum Offscreen {
    /// Larger pictures are put together from tiles, so that they need no more memory than this.
    public static let largestTile = 2560

    /// Draws the scene that `renderer` has, at the size of its profile, and waits for it. `simTime`
    /// is the moment to show.
    public static func render(_ renderer: Renderer, pose: CameraPose, simTime: Double, largestTile: Int = largestTile) throws -> CGImage {
        let width = renderer.profile.width, height = renderer.profile.height
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        for y in stride(from: 0, to: height, by: largestTile) {
            for x in stride(from: 0, to: width, by: largestTile) {
                try renderTile(renderer, pose: pose, simTime: simTime, x: x, y: y, width: min(largestTile, width - x),
                               height: min(largestTile, height - y), into: &pixels)
            }
        }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw RenderError.failed("no image of \(width) × \(height) can be made")
        }
        return image
    }

    private static func renderTile(_ renderer: Renderer, pose: CameraPose, simTime: Double, x: Int, y: Int, width: Int,
                                   height: Int, into pixels: inout [UInt8]) throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.storageMode = .managed
        descriptor.usage = .renderTarget
        guard let texture = renderer.device.makeTexture(descriptor: descriptor),
              let commands = renderer.queue.makeCommandBuffer() else {
            throw RenderError.outOfMemory("a picture of \(width) × \(height)")
        }
        try renderer.encode(pose: pose, simTime: simTime, into: FrameTarget(commands: commands, texture: texture, x: x, y: y))
        let blit = commands.makeBlitCommandEncoder()!
        blit.synchronize(resource: texture)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw RenderError.failed("the GPU gave up: \(error.localizedDescription)") }
        let row = 4 * renderer.profile.width
        pixels.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!.advanced(by: y * row + 4 * x), bytesPerRow: row,
                             from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
    }
}
