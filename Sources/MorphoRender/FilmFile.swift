import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Metal
import VideoToolbox

/// Writes a film to a local file, in HEVC, or in H.264 where that cannot be.
///
/// It grows under a hidden name and is given its own only when it is finished and can be played. What has been written is put in order every two
/// seconds, so that whatever happens, there is a film up to then or none, and never a file that nothing can open: see `sweep`.
///
/// Use it from one thread at a time.
public final class FilmFile {
    public enum Codec: String, CaseIterable, Sendable {
        case hevc, h264
        var type: AVVideoCodecType { self == .hevc ? .hevc : .h264 }
        /// Bits for a pixel of a frame. With much fewer the grain goes, and what is dark falls into bands. A recording has less time to write.
        func bits(isLive: Bool) -> Double { (self == .hevc ? 1.2 : 1.8) * (isLive ? 0.5 : 1) }
        public var name: String { self == .hevc ? "HEVC" : "H.264" }
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case noCodec(SIMD2<Int>), noRoom, brokenOff(String)
        public var description: String {
            switch self {
            case .noCodec(let size): return "this computer writes no film of \(size.x) × \(size.y)"
            case .noRoom: return "the disk is nearly full, and the rest is left for the lives"
            case .brokenOff(let why): return "the film broke off: \(why)"
            }
        }
    }

    /// A frame to be drawn into, in `Presenter.format`, and then given to `add`.
    public struct Frame {
        let buffer: CVPixelBuffer, surface: CVMetalTexture?
        public let texture: MTLTexture?
    }

    public let codec: Codec, size: SIMD2<Int>
    /// Frames that were written, and those of a recording that came too fast for that.
    public private(set) var count = 0
    /// Those that were left out. One thread may draw into a film while another adds what is drawn.
    public var missed: Int { counting.withLock { left } }
    private var left = 0
    private let counting = NSLock()
    private func miss() { counting.withLock { left += 1 } }
    /// Seconds of film so far.
    public private(set) var length = 0.0

    private let folder: URL, name: String, hidden: URL
    private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let isLive: Bool, reserve: Int64, freeSpace: (URL) -> Int64
    private var textures: CVMetalTextureCache?
    private static let scale: CMTimeScale = 60_000
    private static let sign = ".unfinished."
    /// What is always left on the disk.
    public static let usualReserve: Int64 = 2 << 30

    /// `isLive` for one that is recorded as it happens, and does not wait. `device` is needed for frames that a GPU draws into.
    public init(in folder: URL, named name: String, size: SIMD2<Int>, isLive: Bool = false, device: MTLDevice? = nil, reserve: Int64 = usualReserve,
                freeSpace: @escaping (URL) -> Int64 = FilmFile.freeSpace, canWrite: (Codec, SIMD2<Int>) -> Bool = FilmFile.canWrite, only: Codec? = nil) throws {
        guard let codec = Codec.allCases.first(where: { (only == nil || $0 == only) && canWrite($0, size) }) else { throw Problem.noCodec(size) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard freeSpace(folder) > reserve else { throw Problem.noRoom }
        (self.folder, self.name, self.size, self.codec, self.isLive, self.reserve, self.freeSpace) = (folder, name, size, codec, isLive, reserve, freeSpace)
        hidden = folder.appendingPathComponent(Self.sign + UUID().uuidString.prefix(8) + "." + name + ".mov")
        writer = try AVAssetWriter(outputURL: hidden, fileType: .mov)
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.settings(codec, size, isLive: isLive))
        input.expectsMediaDataInRealTime = isLive
        input.mediaTimeScale = Self.scale
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.x, kCVPixelBufferHeightKey as String: size.y,
            kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        writer.add(input)
        if let device, CVMetalTextureCacheCreate(nil, nil, device, nil, &textures) != kCVReturnSuccess { throw Problem.brokenOff("no memory for its frames") }
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: hidden)
            throw Problem.brokenOff(writer.error?.localizedDescription ?? "it cannot be written")
        }
        writer.startSession(atSourceTime: .zero)
    }

    deinit { if writer.status == .writing { writer.cancelWriting(); try? FileManager.default.removeItem(at: hidden) } }

    private static func settings(_ codec: Codec, _ size: SIMD2<Int>, isLive: Bool) -> [String: Any] {
        [AVVideoCodecKey: codec.type, AVVideoWidthKey: size.x, AVVideoHeightKey: size.y,
         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: min(Double(size.x * size.y) * 30 * codec.bits(isLive: isLive), 400e6)],
         AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                     AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
    }

    /// Whether this computer has a coder for such a film: it is asked for one.
    public static func canWrite(_ codec: Codec, _ size: SIMD2<Int>) -> Bool {
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: nil, width: Int32(size.x), height: Int32(size.y), codecType: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                                                encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard status == noErr, let session else { return false }
        defer { VTCompressionSessionInvalidate(session) }
        return VTCompressionSessionPrepareToEncodeFrames(session) == noErr
    }

    /// Bytes on the disk of this folder.
    public static func freeSpace(at folder: URL) -> Int64 {
        let values = try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacity.map(Int64.init) ?? 0
    }

    // MARK: Frames

    /// The next frame to draw into. Nil if a recording has none to spare now: then this frame is left out.
    public func frame() throws -> Frame? {
        guard writer.status == .writing else { throw problem }
        if isLive, !input.isReadyForMoreMediaData {
            miss()
            return nil
        }
        var buffer: CVPixelBuffer?
        // As many as can be on their way. If that is not enough, it is too slow.
        let limit = [kCVPixelBufferPoolAllocationThresholdKey as String: 12] as CFDictionary
        guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &buffer) == kCVReturnSuccess, let buffer else {
            guard isLive else { throw Problem.brokenOff("no memory for its frames") }
            miss()
            return nil
        }
        // What is drawn is sRGB, and becomes what films have.
        for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB),
                             (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] { CVBufferSetAttachment(buffer, key, value, .shouldPropagate) }
        guard let textures else { return Frame(buffer: buffer, surface: nil, texture: nil) }
        var surface: CVMetalTexture?
        let usage = [kCVMetalTextureUsage as String: MTLTextureUsage.renderTarget.rawValue] as CFDictionary
        guard CVMetalTextureCacheCreateTextureFromImage(nil, textures, buffer, usage, Presenter.format, size.x, size.y, 0, &surface) == kCVReturnSuccess,
              let surface, let texture = CVMetalTextureGetTexture(surface) else { throw Problem.brokenOff("no memory for its frames") }
        return Frame(buffer: buffer, surface: surface, texture: texture)
    }

    /// Adds a frame, which the GPU must have finished, to be seen from `time` on until the next one, in seconds. One that is not later than the last is left out.
    public func add(_ frame: Frame, at time: Double) throws {
        if count % 30 == 0, freeSpace(folder) <= reserve { throw Problem.noRoom }
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw problem }
            if isLive {
                miss()
                return
            }
            usleep(1000)
        }
        guard count == 0 || time > length + 0.5e-3 else { return }
        guard adaptor.append(frame.buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: Self.scale)) else { throw problem }
        (count, length) = (count + 1, time)
    }

    /// The same for a picture of this size.
    public func add(_ image: CGImage, at time: Double) throws {
        guard let frame = try frame() else { return }
        CVPixelBufferLockBaseAddress(frame.buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(frame.buffer), width: size.x, height: size.y, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(frame.buffer),
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: size.x, height: size.y))
        CVPixelBufferUnlockBaseAddress(frame.buffer, [])
        guard context != nil else { throw Problem.brokenOff("no memory for its frames") }
        try add(frame, at: time)
    }

    private var problem: Problem {
        // Whatever the system calls it.
        if freeSpace(folder) <= max(reserve, 16 << 20) { return .noRoom }
        return .brokenOff(writer.error?.localizedDescription ?? "nobody knows why")
    }

    // MARK: The end

    /// Ends the film at `end` seconds, and gives it its name. Returns where it is, or nil if there is nothing in it that could be played. Waits for that.
    public func finish(at end: Double? = nil) -> URL? {
        if writer.status == .writing {
            if count > 0 { writer.endSession(atSourceTime: CMTime(seconds: max(end ?? length, length + 1e-3), preferredTimescale: Self.scale)) }
            input.markAsFinished()
            let done = DispatchSemaphore(value: 0)
            writer.finishWriting { done.signal() }
            done.wait()
        }
        return Self.settle(hidden, in: folder, as: name)
    }

    /// Gives a hidden film its name if it can be played, one that nothing else has, and takes it away otherwise.
    private static func settle(_ hidden: URL, in folder: URL, as name: String) -> URL? {
        guard length(of: hidden) != nil else {
            try? FileManager.default.removeItem(at: hidden)
            return nil
        }
        return place(hidden, in: folder, as: name, ending: "mov")
    }

    /// Moves a finished file to a name that nothing has yet: the wanted one, or with a number. Nil if it cannot be moved.
    static func place(_ file: URL, in folder: URL, as name: String, ending: String) -> URL? {
        for number in 1..<10_000 {
            let target = folder.appendingPathComponent(name + (number > 1 ? " (\(number))" : "") + "." + ending)
            if renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            if errno == EEXIST { continue }
            // Not every disk knows how to do that in one step.
            if errno == ENOTSUP || errno == EINVAL, !FileManager.default.fileExists(atPath: target.path), (try? FileManager.default.moveItem(at: file, to: target)) != nil { return target }
            return nil
        }
        return nil
    }

    /// Seconds of a film that can be played. Nil for anything else.
    public static func length(of url: URL) -> Double? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let done = DispatchSemaphore(value: 0), found = Locked<Double?>(nil)
        Task.detached {
            let asset = AVURLAsset(url: url)
            if let (isPlayable, duration) = try? await asset.load(.isPlayable, .duration), isPlayable, let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty, duration.seconds > 0 {
                found.value = duration.seconds
            }
            done.signal()
        }
        done.wait()
        return found.value
    }

    /// Looks after films that were never finished, because the application was killed or the power went: as far as they go they are given their names,
    /// and what cannot be played goes. Only when nobody is writing one there. Returns those that were saved.
    @discardableResult
    public static func sweep(_ folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(sign) && $0.hasSuffix(".mov") }.sorted().compactMap { found in
            let name = String(found.dropFirst(sign.count + 9).dropLast(4))
            return settle(folder.appendingPathComponent(found), in: folder, as: name.isEmpty ? "Film" : name)
        }
    }
}
