import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import MorphoRender
import UniformTypeIdentifiers

/// Writes pictures as PNG or, by the name of the file, as JPEG.
func write(_ image: CGImage, to url: URL) throws {
    let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased()), kind = isJPEG ? UTType.jpeg : UTType.png
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, kind.identifier as CFString, 1, nil) else {
        throw RenderError.failed("cannot write to \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw RenderError.failed("cannot write to \(url.path)") }
}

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

/// Writes a film to a local file, HEVC or H.264, frame by frame.
final class FilmWriter {
    private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let framesPerSecond: Int32
    private var count: Int64 = 0

    init(to url: URL, width: Int, height: Int, framesPerSecond: Int, codec: AVVideoCodecType) throws {
        try? FileManager.default.removeItem(at: url)
        self.framesPerSecond = Int32(framesPerSecond)
        writer = try AVAssetWriter(outputURL: url, fileType: url.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
        let bits = Double(width * height * framesPerSecond) * (codec == .hevc ? 0.12 : 0.2)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bits],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? RenderError.failed("cannot write a film to \(url.path)") }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ image: CGImage) throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? RenderError.failed("the film broke off") }
            usleep(2000)
        }
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
            throw RenderError.failed("no memory for a frame of the film")
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard context != nil, adaptor.append(buffer, withPresentationTime: CMTime(value: count, timescale: framesPerSecond)) else {
            throw writer.error ?? RenderError.failed("the film broke off")
        }
        count += 1
    }

    func finish() throws {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw writer.error ?? RenderError.failed("the film could not be finished") }
    }
}
