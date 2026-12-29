import Foundation
import ImageIO
import CoreGraphics
// part <out.jpg> <x> <y> <w> <h> <columns> <picture> ... : the same piece of several pictures, enlarged, side by side
let a = CommandLine.arguments, r = CGRect(x: Double(a[2])!, y: Double(a[3])!, width: Double(a[4])!, height: Double(a[5])!), nx = Int(a[6])!, f = Array(a[7...]), w = 1400 / nx, h = Int(Double(w) * r.height / r.width), rows = (f.count + nx - 1) / nx, c = CGContext(data: nil, width: w * nx, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
for (i, k) in f.enumerated() { let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: k) as CFURL, nil)!, p = CGImageSourceCreateImageAtIndex(s, 0, nil)!.cropping(to: r)!; c.interpolationQuality = .none; c.draw(p, in: CGRect(x: i % nx * w, y: (rows - 1 - i / nx) * h, width: w - 4, height: h - 4)) }
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
