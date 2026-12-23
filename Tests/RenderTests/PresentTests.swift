import Foundation
import Metal
import Testing
@testable import MorphoRender

extension RenderTests {
    /// What the window shows of a picture that is given pixel by pixel, in bytes of blue, green, red and alpha.
    private func shown(_ picture: [UInt8], _ size: (Int, Int), as target: (Int, Int), shade: Double) throws -> [UInt8] {
        let device = try #require(MTLCreateSystemDefaultDevice()), renderer = try Renderer(device: device), presenter = try renderer.presenter()
        func texture(_ format: MTLPixelFormat, _ size: (Int, Int), _ usage: MTLTextureUsage) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.0, height: size.1, mipmapped: false)
            (descriptor.usage, descriptor.storageMode) = (usage, .managed)
            return try #require(device.makeTexture(descriptor: descriptor))
        }
        let source = try texture(Renderer.outputFormat, size, .shaderRead), window = try texture(Presenter.format, target, .renderTarget)
        source.replace(region: MTLRegionMake2D(0, 0, size.0, size.1), mipmapLevel: 0, withBytes: picture, bytesPerRow: 4 * size.0)
        let commands = try #require(renderer.queue.makeCommandBuffer())
        presenter.encode(source, to: window, shade: shade, into: commands)
        let blit = try #require(commands.makeBlitCommandEncoder())
        blit.synchronize(resource: window)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: 4 * target.0 * target.1)
        window.getBytes(&pixels, bytesPerRow: 4 * target.0, from: MTLRegionMake2D(0, 0, target.0, target.1), mipmapLevel: 0)
        return pixels
    }

    @Test(.enabled(if: hasGPU, noGPU)) func aWindowShowsThePictureAsItIs() throws {
        let size = (64, 36)
        let picture = (0..<size.0 * size.1).flatMap { index -> [UInt8] in [7, 13, 29].map { UInt8(index * $0 % 256) } + [255] }
        let same = try shown(picture, size, as: size, shade: 1)
        #expect(zip(picture, same).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "no more than the noise that hides steps")
        #expect(try shown(picture, size, as: (160, 90), shade: 0).enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 }, "the dark is black")
        // An edge stays one: no brighter and no darker lines beside it, and in its place.
        let edge = (0..<size.0 * size.1).flatMap { index -> [UInt8] in index % size.0 < size.0 / 2 ? [40, 40, 40, 255] : [200, 200, 200, 255] }
        let wide = try shown(edge, size, as: (256, 144), shade: 1), row = (0..<256).map { Int(wide[4 * (70 * 256 + $0)]) }
        #expect(row.allSatisfy { (38...202).contains($0) })
        #expect(row[..<124].allSatisfy { $0 <= 42 } && row[132...].allSatisfy { $0 >= 198 })
    }
}
