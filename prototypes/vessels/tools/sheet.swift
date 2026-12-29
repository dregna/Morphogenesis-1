import AVFoundation
import ImageIO
// sheet <film> <out.jpg> <columns> <frame> <frame> ... : pictures out of a film, side by side
let a = CommandLine.arguments, g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: a[1]))); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
let nx = Int(a[3])!, f = a[4...].map { Int($0)! }, w = 1920 / nx, h = w * 9 / 16, rows = (f.count + nx - 1) / nx, c = CGContext(data: nil, width: w * nx, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.interpolationQuality = .high
for (i, k) in f.enumerated() { let p = try await g.image(at: CMTime(value: CMTimeValue(k), timescale: 30)).image; c.draw(p, in: CGRect(x: i % nx * w, y: (rows - 1 - i / nx) * h, width: w, height: h)) }
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
