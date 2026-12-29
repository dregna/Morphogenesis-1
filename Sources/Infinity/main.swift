import AVFoundation
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

// infinity still --at DEPTH --time SECONDS --size WxH --out FILE.png
// infinity                live on the screen: F full screen, space the other way, arrows the pace, Esc ends
// infinity film --seconds N --size WxH --fps N --out FILE.mov [--turn SECOND]   inward, and from --turn on outward
var options: [String: String] = [:], words = Array(CommandLine.arguments.dropFirst()), command = "live"
if let first = words.first, !first.hasPrefix("--") { command = first; words.removeFirst() }
while words.count >= 2 { options[String(words[0].dropFirst(2))] = words[1]; words.removeFirst(2) }
func number(_ name: String, _ usual: Double) -> Double { options[name].flatMap(Double.init) ?? usual }
let size = (options["size"] ?? "3840x2160").split(separator: "x").compactMap { Int($0) }
let shaders = options["shaders"].map { URL(fileURLWithPath: $0) } ?? Bundle.module.resourceURL!.appendingPathComponent("Shaders/Infinity.metal")
let device = MTLCreateSystemDefaultDevice()!

/// How fast the eye goes in at this moment: gently off, on, and round again without a stop one could name.
func pace(_ t: Double, turn: Double?) -> Double {
    let usual = number("pace", 0.13)
    guard let turn else { return usual }
    let x = min(max((t - turn + 4) / 8, 0), 1), s = x * x * (3 - 2 * x)
    return usual * (1 - s) - 1.9 * usual * s
}

func still() throws {
    let world = try World(device: device, shaders: shaders, outputFormat: .rgba8Unorm)
    world.supersampling = number("ss", 1.5); world.taps = Int(number("taps", 110)); world.detail = number("detail", 1)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size[0], height: size[1], mipmapped: false)
    d.usage = [.shaderWrite, .shaderRead]; d.storageMode = .shared
    let picture = device.makeTexture(descriptor: d)!
    var j = Journey(); j.depth = number("at", 40); j.time = number("time", 10)
    var took = 0.0
    for _ in 0..<6 { let c = world.queue.makeCommandBuffer()!; world.draw(j, into: picture, commands: c); c.commit(); c.waitUntilCompleted(); took = c.gpuEndTime - c.gpuStartTime; if let e = c.error { print(e) } }
    var bytes = [UInt8](repeating: 0, count: size[0] * size[1] * 4)
    picture.getBytes(&bytes, bytesPerRow: size[0] * 4, from: MTLRegionMake2D(0, 0, size[0], size[1]), mipmapLevel: 0)
    let image = CGImage(width: size[0], height: size[1], bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size[0] * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: options["out"] ?? "still.png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, nil); CGImageDestinationFinalize(file)
    print(String(format: "GPU %.1f ms", took * 1e3), "spirals by level", world.counts)
}

func fresh(outputURL url: URL, fileType: AVFileType) throws -> AVAssetWriter {
    try? FileManager.default.removeItem(at: url)
    return try AVAssetWriter(outputURL: url, fileType: fileType)
}

func film() throws {
    let vision = try options["world"].flatMap(Visions.Kind.init(rawValue:)).map { try Visions(device: device, shaders: shaders, kind: $0) }
    vision?.supersampling = number("ss", 1.5)
    let world = try World(device: device, shaders: shaders, outputFormat: .bgra8Unorm), fps = Int(number("fps", 60)), frames = Int(number("seconds", 30) * Double(fps))
    world.supersampling = number("ss", 1.5); world.taps = Int(number("taps", 110)); world.detail = number("detail", 1)
    let url = URL(fileURLWithPath: options["out"] ?? "film.mov"), writer = try fresh(outputURL: url, fileType: url.pathExtension == "mp4" ? .mp4 : .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: options["codec"] == "h264" ? AVVideoCodecType.h264 : .hevc, AVVideoWidthKey: size[0], AVVideoHeightKey: size[1],
        AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(number("mbit", 60) * 1e6)]])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: size[0], kCVPixelBufferHeightKey as String: size[1], kCVPixelBufferMetalCompatibilityKey as String: true])
    writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var cache: CVMetalTextureCache?; CVMetalTextureCacheCreate(nil, nil, device, [kCVMetalTextureUsage: MTLTextureUsage([.shaderWrite, .shaderRead]).rawValue] as CFDictionary, &cache)
    var j = Journey(); j.depth = number("at", 40); j.time = number("time", 10); let turn = options["turn"].flatMap(Double.init), begun = Date()
    for i in 0..<frames {
        autoreleasepool {
            while !input.isReadyForMoreMediaData { usleep(500) }
            var buffer: CVPixelBuffer?, wrapped: CVMetalTexture?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVMetalTextureCacheCreateTextureFromImage(nil, cache!, buffer!, nil, .bgra8Unorm, size[0], size[1], 0, &wrapped)
            let c = world.queue.makeCommandBuffer()!
            let into = CVMetalTextureGetTexture(wrapped!)!, t = Double(i) / Double(fps)
            if let vision { vision.live(from: t, by: 1 / Double(fps), commands: c); vision.draw(at: t + 1 / Double(fps), into: into, commands: c) } else { world.draw(j, into: into, commands: c) }
            c.commit(); c.waitUntilCompleted()
            if let e = c.error { print(e) }
            if let vision, i % (fps * 4) == 0, !vision.ledger.isEmpty { print(Int(t), "s", vision.ledger); fflush(stdout) }
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
            j.pace = pace(Double(i) / Double(fps), turn: turn); j.advance(by: 1 / Double(fps))
        }
    }
    input.markAsFinished(); let done = DispatchSemaphore(value: 0); writer.finishWriting { done.signal() }; done.wait()
    print(writer.status == .completed ? "film" : "failed \(String(describing: writer.error))", url.path, String(format: "%d frames in %.1f s", frames, Date().timeIntervalSince(begun)))
}

/// Pictures of one world as it lives: infinity sheet --world NAME --times 5,15,30 --out PREFIX
func sheet() throws {
    let world = try Visions(device: device, shaders: shaders, kind: Visions.Kind(rawValue: options["world"] ?? "")!); world.supersampling = number("ss", 2); world.side = Int(number("side", 512))
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size[0], height: size[1], mipmapped: false); d.usage = [.shaderWrite, .shaderRead]; d.storageMode = .shared
    let picture = device.makeTexture(descriptor: d)!; var t = 0.0
    for (i, at) in (options["times"] ?? "10").split(separator: ",").compactMap({ Double($0) }).enumerated() {
        while t < at { let c = world.queue.makeCommandBuffer()!; world.live(from: t, by: 1.0 / 30, commands: c); c.commit(); c.waitUntilCompleted(); t += 1.0 / 30 }
        let c = world.queue.makeCommandBuffer()!; world.draw(at: t, into: picture, commands: c); c.commit(); c.waitUntilCompleted(); if let e = c.error { print(e) }
        var bytes = [UInt8](repeating: 0, count: size[0] * size[1] * 4); picture.getBytes(&bytes, bytesPerRow: size[0] * 4, from: MTLRegionMake2D(0, 0, size[0], size[1]), mipmapLevel: 0)
        let image = CGImage(width: size[0], height: size[1], bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size[0] * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(options["out"] ?? "sheet")-\(i + 1).jpg") as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary); CGImageDestinationFinalize(file)
        print(options["world"]!, String(format: "at %.0f s: %.0f ms", at, (c.gpuEndTime - c.gpuStartTime) * 1e3), world.ledger)
    }
}

switch command {
case "sheet": try sheet()
case "still": try still()
case "film": try film()
default: MainActor.assumeIsolated { live() }
}
