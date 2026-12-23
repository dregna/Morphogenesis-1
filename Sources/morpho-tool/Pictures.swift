import CoreGraphics
import Foundation
import MorphoRender

/// Many small pictures in rows on one, in the order of time.
func contactSheet(_ images: [CGImage], columns: Int, width: Int) throws -> CGImage {
    guard let first = images.first else { throw RenderError.failed("there are no pictures for a sheet") }
    let height = width * first.height / first.width, rows = (images.count + columns - 1) / columns, gap = 4
    guard let context = CGContext(data: nil, width: columns * (width + gap) + gap, height: rows * (height + gap) + gap, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw RenderError.failed("no sheet of \(images.count) pictures can be made")
    }
    context.interpolationQuality = .high
    for (index, image) in images.enumerated() {
        let x = gap + index % columns * (width + gap), y = gap + (rows - 1 - index / columns) * (height + gap)
        context.draw(image, in: CGRect(x: x, y: y, width: width, height: height))
    }
    guard let sheet = context.makeImage() else { throw RenderError.failed("no sheet can be made") }
    return sheet
}
