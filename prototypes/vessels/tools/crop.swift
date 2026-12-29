import AVFoundation
import ImageIO
// crop <film> <out.jpg> <x> <y> <w> <h> <columns> <frame> ... : the same piece of several pictures, enlarged, side by side
let a = CommandLine.arguments, g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: a[1]))); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
let r = CGRect(x: Double(a[3])!, y: Double(a[4])!, width: Double(a[5])!, height: Double(a[6])!), nx = Int(a[7])!, f = a[8...].map { Int($0)! }, w = 1900 / nx, h = Int(Double(w) * r.height / r.width), rows = (f.count + nx - 1) / nx, c = CGContext(data: nil, width: w * nx, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
for (i, k) in f.enumerated() { let p = try await g.image(at: CMTime(value: CMTimeValue(k), timescale: 30)).image.cropping(to: r)!; c.draw(p, in: CGRect(x: i % nx * w, y: (rows - 1 - i / nx) * h, width: w - 4, height: h - 4)) }
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
