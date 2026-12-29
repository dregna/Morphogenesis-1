// grid <out.jpg> <columns> <picture> ... : pictures side by side
import ImageIO
import Foundation
import CoreGraphics
let a = CommandLine.arguments, nx = Int(a[2])!, f = Array(a[3...]), w = 1920 / nx, h = w * 9 / 16, rows = (f.count + nx - 1) / nx, c = CGContext(data: nil, width: w * nx, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.interpolationQuality = .high
for (i, k) in f.enumerated() { guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: k) as CFURL, nil), let p = CGImageSourceCreateImageAtIndex(s, 0, nil) else { continue }; c.draw(p, in: CGRect(x: i % nx * w, y: (rows - 1 - i / nx) * h, width: w, height: h)) }
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
