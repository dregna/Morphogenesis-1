// Puts pictures side by side: sheet out.jpg columns width a.jpg b.jpg ...
import ImageIO
import CoreGraphics
import Foundation
let a = CommandLine.arguments, n = Int(a[2])!, w = Int(a[3])!; let im = a[4...].map { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: $0) as CFURL, nil)!, 0, nil)! }
let cw = w / n, ch = cw * im[0].height / im[0].width, rows = (im.count + n - 1) / n; let c = CGContext(data: nil, width: cw * n, height: ch * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.interpolationQuality = .high
for (i, m) in im.enumerated() { c.draw(m, in: CGRect(x: i % n * cw, y: (rows - 1 - i / n) * ch, width: cw, height: ch)) }
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary); CGImageDestinationFinalize(d)
