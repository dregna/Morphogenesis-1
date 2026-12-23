import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Finished pictures: from pixels to images, and from these to files.
public enum PictureFile {
    /// `pixels` as a texture of 8-bit BGRA has them, encoded as sRGB, row by row without gaps.
    public static func image(pixels: Data, width: Int, height: Int) throws -> CGImage {
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard pixels.count == 4 * width * height, let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw RenderError.failed("no image of \(width) × \(height) can be made")
        }
        return image
    }

    /// As PNG or, by the name of the file, as JPEG.
    public static func write(_ image: CGImage, to url: URL) throws {
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased()), kind = isJPEG ? UTType.jpeg : UTType.png
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, kind.identifier as CFString, 1, nil) else {
            throw RenderError.failed("cannot write to \(url.path)")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.failed("cannot write to \(url.path)") }
    }
}
