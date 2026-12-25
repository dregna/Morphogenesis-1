import AVFoundation
import CoreGraphics
import Foundation
import Metal
import Testing
@testable import MorphoRender

/// Films are written, survive what may happen meanwhile, and show what was put in. Only in temporary folders.
@Suite(.serialized) struct FilmTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        // One coder at a time, as in the application: a second one that works meanwhile is given fewer bits by the system.
        let coder = open(FileManager.default.temporaryDirectory.appendingPathComponent("morphogenesis-tests.coder").path, O_CREAT | O_RDWR, 0o600)
        flock(coder, LOCK_EX)
        defer { close(coder) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("films " + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    /// Patches from dark to light and some colours, and a bar whose place tells which frame it is.
    private func picture(_ index: Int, _ size: SIMD2<Int>) -> CGImage {
        let context = CGContext(data: nil, width: size.x, height: size.y, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (place, color) in Self.patches.enumerated() {
            context.setFillColor(red: CGFloat(color.x) / 255, green: CGFloat(color.y) / 255, blue: CGFloat(color.z) / 255, alpha: 1)
            context.fill(CGRect(x: place * size.x / 8, y: 0, width: size.x / 8, height: size.y / 2))
        }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: size.y / 2, width: size.x, height: size.y / 2))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: index * size.x / 64, y: size.y / 2, width: size.x / 64, height: size.y / 2))
        return context.makeImage()!
    }
    private static let patches = [SIMD3(8, 14, 16), SIMD3(24, 36, 40), SIMD3(60, 60, 60), SIMD3(120, 120, 120), SIMD3(200, 200, 200), SIMD3(242, 230, 202), SIMD3(217, 135, 37), SIMD3(30, 110, 130)]

    private func bytes(_ image: CGImage) -> (SIMD2<Int>) -> SIMD3<Int> {
        var data = [UInt8](repeating: 0, count: 4 * image.width * image.height)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 4 * image.width, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let width = image.width
        // From the lower left, as it was drawn.
        return { [data] place in let i = 4 * ((image.height - 1 - place.y) * width + place.x); return SIMD3(Int(data[i]), Int(data[i + 1]), Int(data[i + 2])) }
    }

    private func still(_ url: URL, at time: Double) throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.zero, .zero)
        return try generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 60_000), actualTime: nil)
    }

    /// The brightness of a frame as it is in the film, row by row, without a way through other colors.
    private func brightness(_ url: URL, frame: Int) throws -> [Int] {
        let asset = AVURLAsset(url: url), loaded = DispatchSemaphore(value: 0), reader = try AVAssetReader(asset: asset)
        var tracks: [AVAssetTrack] = [], found: [Int] = []
        asset.loadTracks(withMediaType: .video) { some, _ in tracks = some ?? []; loaded.signal() }
        loaded.wait()
        let samples = AVAssetReaderTrackOutput(track: try #require(tracks.first), outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(samples)
        reader.startReading()
        for _ in 0..<frame { _ = samples.copyNextSampleBuffer() }
        let buffer = try #require(samples.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let start = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<CVPixelBufferGetHeight(buffer) { for x in 0..<CVPixelBufferGetWidth(buffer) { found.append(Int(start[y * row + x])) } }
        return found
    }

    @Test(arguments: FilmFile.Codec.allCases) func aFilmShowsWhatWasPutIn(codec: FilmFile.Codec) throws {
        try withFolder { folder in
            let size = SIMD2(640, 360)
            guard FilmFile.canWrite(codec, size) else { return print("no \(codec) here") }
            // Not evenly in time, as when some were left out.
            let film = try FilmFile(in: folder, named: "Seed 1", size: size, only: codec), times = (0..<60).map { Double($0) / 30 }.filter { $0 < 0.5 || $0 >= 0.8 }
            for time in times { try film.add(picture(Int((time * 30).rounded()), size), at: time) }
            #expect(film.count == times.count && film.codec == codec)
            let url = try #require(film.finish(at: 2))
            #expect(url.lastPathComponent == "Seed 1.mov" && abs((FilmFile.length(of: url) ?? 0) - 2) < 0.04)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Seed 1.mov"])
            for (time, frame) in [(0.02, 0), (0.45, 13), (0.7, 14), (1.02, 30), (1.99, 59)] {
                let shown = bytes(try still(url, at: time))
                let bar = (0..<64).max { shown(SIMD2($0 * 10 + 5, 270)).x < shown(SIMD2($1 * 10 + 5, 270)).x }!
                #expect(bar == frame, "at \(time)")
                for (place, color) in Self.patches.enumerated() {
                    let found = shown(SIMD2(place * 80 + 40, 90)), off = (0..<3).map { abs(found[$0] - color[$0]) }.max()!
                    #expect(off <= 6, "\(color) became \(found)")
                }
            }
        }
    }

    /// A film whose first frame comes late, as when a journey skips what comes before, begins with that frame and has all others in their time.
    @Test func aFilmBeginsWithItsFirstFrame() throws {
        try withFolder { folder in
            let size = SIMD2(640, 360), film = try FilmFile(in: folder, named: "Late", size: size)
            for index in 0..<30 { try film.add(picture(index, size), at: 40 + Double(index) / 30) }
            #expect(abs(film.length - 29.0 / 30) < 1e-6)
            let url = try #require(film.finish(at: 41))
            #expect(abs((FilmFile.length(of: url) ?? 0) - 1) < 0.04, "\(FilmFile.length(of: url) ?? 0)")
            for (time, frame) in [(0.01, 0), (0.05, 1), (0.52, 15), (0.98, 29)] {
                let shown = bytes(try still(url, at: time))
                #expect((0..<64).max { shown(SIMD2($0 * 10 + 5, 270)).x < shown(SIMD2($1 * 10 + 5, 270)).x }! == frame, "at \(time)")
            }
        }
    }

    /// The grain that keeps the dark from falling into bands is the first thing that a coder saves on.
    @Test func theDarkKeepsItsGrain() throws {
        try withFolder { folder in
            let size = SIMD2(1280, 720), film = try FilmFile(in: folder, named: "Dark", size: size)
            func dark(_ x: Int, _ y: Int) -> Double { 14 + 9 * Double(x) / Double(size.x) + 4 * Double(y) / Double(size.y) }
            var random = SystemRandomNumberGenerator()
            for index in 0..<30 {
                var data = Data(count: 4 * size.x * size.y)
                data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Void in
                    for y in 0..<size.y { for x in 0..<size.x {
                        let noise = random.next(), grain = 0.9 * (Double(noise & 0xffff) - Double(noise >> 16 & 0xffff)) / 65536
                        // Something for the coder to spend on, as a body is.
                        let body = x > size.x * 2 / 3 ? 60 * abs(sin(Double(x * y % 977) + Double(index) * 0.1)) : 0
                        for channel in 0..<3 { bytes[4 * (y * size.x + x) + channel] = UInt8((dark(x, y) + grain + body).rounded()) }
                        bytes[4 * (y * size.x + x) + 3] = 255
                    } }
                }
                try film.add(PictureFile.image(pixels: data, width: size.x, height: size.y), at: Double(index) / 30)
            }
            let shown = try brightness(#require(film.finish(at: 1)), frame: 20)
            // Averages of small squares follow the slope, if there is grain. In bands they go in steps. The slope itself may be a little another
            // after the way through the colors of a film, so the best line through them is what counts.
            var points: [(meant: Double, found: Double)] = []
            for y in stride(from: 100, to: 600, by: 12) { for x in stride(from: 100, to: 700, by: 12) {
                var sum = 0
                for j in 0..<12 { for i in 0..<12 { sum += shown[(y + j) * size.x + x + i] } }
                points.append((dark(x + 6, y + 6), Double(sum) / 144))
            } }
            let n = Double(points.count), meant = points.reduce(0) { $0 + $1.meant } / n, found = points.reduce(0) { $0 + $1.found } / n
            let slope = points.reduce(0) { $0 + ($1.meant - meant) * ($1.found - found) } / points.reduce(0) { $0 + ($1.meant - meant) * ($1.meant - meant) }
            let bands = points.reduce(0) { $0 + abs($1.found - found - slope * ($1.meant - meant)) } / n
            // With four bits for every pixel, 0.147 are left, which is what the few steps of a film cannot show. With 0.2 bits there are 0.23.
            #expect(bands < 0.19, "\(bands)")
        }
    }

    /// So many frames of nothing but grain, on which a coder spends all that it is given.
    private func grain(_ film: FilmFile, _ frames: Int, rate: Int) throws -> URL {
        var random = SystemRandomNumberGenerator()
        for index in 0..<frames {
            var data = Data(capacity: 4 * film.size.x * film.size.y)
            for _ in 0..<film.size.x * film.size.y / 2 { withUnsafeBytes(of: random.next() & 0x3f3f3f3f_3f3f3f3f) { data.append(contentsOf: $0) } }
            try film.add(PictureFile.image(pixels: data, width: film.size.x, height: film.size.y), at: Double(index) / Double(rate))
        }
        return try #require(film.finish(at: Double(frames) / Double(rate)))
    }

    /// Twice as many frames in a second need twice the bits, and the size that is told beforehand is what comes of it.
    @Test func everyFrameHasItsBitsHoweverManyThereAre() throws {
        try withFolder { folder in
            var perFrame: [Double] = []
            for rate in [30, 60] {
                let film = try FilmFile(in: folder, named: "\(rate)", size: SIMD2(640, 360), framesPerSecond: rate), url = try grain(film, 4 * rate, rate: rate)
                let bytes = try Double(#require(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)), told = Double(FilmFile.bytes(film.codec, film.size, framesPerSecond: rate, seconds: 4))
                perFrame.append(bytes / Double(4 * rate))
                #expect(abs(bytes / told - 1) < 0.25, "\(bytes) at \(rate), told were \(told)")
            }
            #expect(perFrame[1] > 0.8 * perFrame[0], "\(perFrame)")
        }
    }

    @Test func picturesLeaveTheLivesTheirRoom() throws {
        try withFolder { folder in
            let image = picture(1, SIMD2(64, 36))
            #expect(throws: FilmFile.Problem.noRoom) { _ = try PictureFile.keep(image, in: folder, named: "A", freeSpace: { _ in FilmFile.usualReserve }) }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            #expect(left.isEmpty)
            let kept = try PictureFile.keep(image, in: folder, named: "A", freeSpace: { _ in FilmFile.usualReserve + 1 })
            #expect(kept.lastPathComponent == "A.png")
        }
    }

    @Test func aNameThatIsTakenStays() throws {
        try withFolder { folder in
            for name in ["Seed 1.mov", "Seed 1 (2).mov"] {
                let film = try FilmFile(in: folder, named: "Seed 1", size: SIMD2(320, 180))
                for index in 0..<5 { try film.add(picture(index, SIMD2(320, 180)), at: Double(index) / 30) }
                #expect(film.finish()?.lastPathComponent == name)
            }
            let image = picture(1, SIMD2(64, 36))
            let kept = try (0..<2).map { _ in try PictureFile.keep(image, in: folder, named: "A").lastPathComponent }
            #expect(kept == ["A.png", "A (2).png"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4)
        }
    }

    /// Without HEVC it is H.264, and without either it says so and leaves nothing.
    @Test func thereIsAWayBackToTheOlderCodec() throws {
        try withFolder { folder in
            let codec = try FilmFile(in: folder, named: "A", size: SIMD2(320, 180), canWrite: { codec, _ in codec == .h264 }).codec
            #expect(codec == .h264)
            #expect(throws: FilmFile.Problem.noCodec(SIMD2(320, 180))) { _ = try FilmFile(in: folder, named: "B", size: SIMD2(320, 180), canWrite: { _, _ in false }) }
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(left.isEmpty)
        }
    }

    /// The lives keep their room, and what was filmed until then can be played.
    @Test func aFullDiskEndsTheFilmAndNotTheLife() throws {
        try withFolder { folder in
            #expect(throws: FilmFile.Problem.noRoom) { _ = try FilmFile(in: folder, named: "A", size: SIMD2(320, 180), freeSpace: { _ in 1 << 30 }) }
            var room: Int64 = 100 << 30
            let film = try FilmFile(in: folder, named: "A", size: SIMD2(320, 180), freeSpace: { _ in room })
            #expect(throws: FilmFile.Problem.noRoom) {
                for index in 0..<200 {
                    if index == 70 { room = 1 << 30 }
                    try film.add(picture(index % 64, SIMD2(320, 180)), at: Double(index) / 30)
                }
            }
            let url = try #require(film.finish())
            #expect(film.count == 90 && abs((FilmFile.length(of: url) ?? 0) - 89.0 / 30) < 0.05)
        }
    }

    /// Killed in the middle: a film up to a few seconds before, and none of what is no film.
    @Test func whatWasNeverFinishedIsLookedAfter() throws {
        try withFolder { folder in
            var film: FilmFile? = try FilmFile(in: folder, named: "Seed 9", size: SIMD2(320, 180))
            for index in 0..<300 { try film!.add(picture(index % 64, SIMD2(320, 180)), at: Double(index) / 30) }
            // What is on the disk at this moment, as a crash would leave it.
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path), after = folder.appendingPathComponent("after", isDirectory: true)
            #expect(names.count == 1 && names[0].hasPrefix("."), "a film that is not finished does not look like one")
            sleep(1)
            try FileManager.default.createDirectory(at: after, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: folder.appendingPathComponent(names[0]), to: after.appendingPathComponent(names[0]))
            try Data([1, 2, 3]).write(to: after.appendingPathComponent(".unfinished.12345678.Seed 8.mov"))
            try Data([1]).write(to: after.appendingPathComponent("other.mov"))
            let saved = FilmFile.sweep(after)
            #expect(saved.map(\.lastPathComponent) == ["Seed 9.mov"] && (FilmFile.length(of: saved[0]) ?? 0) > 5)
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: after.path)) == ["Seed 9.mov", "other.mov"])
            film = nil
            #expect(FilmFile.sweep(folder).isEmpty && FilmFile.sweep(folder.appendingPathComponent("nowhere")).isEmpty)
        }
    }

    /// Only what certainly has no film in it is taken away. If the system fails to look, the film is still there the next time.
    @Test func aFilmThatCannotBeLookedAtNowIsKept() throws {
        try withFolder { folder in
            let film = try FilmFile(in: folder, named: "Seed 9", size: SIMD2(320, 180))
            for index in 0..<30 { try film.add(picture(index, SIMD2(320, 180)), at: Double(index) / 30) }
            let hidden = ".unfinished.12345678.Seed 9.mov", bad = ".unfinished.12345678.Seed 7.mov"
            try FileManager.default.moveItem(at: #require(film.finish()), to: folder.appendingPathComponent(hidden))
            // It says that it is one, but its insides are gone.
            var data = try Data(contentsOf: folder.appendingPathComponent(hidden))
            let start = try #require(data.range(of: Data("moov".utf8))).upperBound
            data.replaceSubrange(start..<data.count, with: Data(repeating: 0xff, count: data.count - start))
            try data.write(to: folder.appendingPathComponent(bad))
            func names() throws -> Set<String> { try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) }
            #expect(FilmFile.sweep(folder, look: { _ in .unknown("busy") }).isEmpty)
            let kept = try names()
            #expect(kept == [hidden, bad])
            #expect(FilmFile.sweep(folder).map(\.lastPathComponent) == ["Seed 9.mov"])
            let left = try names()
            #expect(left == ["Seed 9.mov", bad])
        }
    }

    /// It is whole, and that is what is said.
    @Test func aFilmThatCannotBeGivenItsNameIsNotCalledBroken() throws {
        try withFolder { folder in
            let film = try FilmFile(in: folder, named: "A", size: SIMD2(320, 180))
            for index in 0..<30 { try film.add(picture(index, SIMD2(320, 180)), at: Double(index) / 30) }
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
            #expect(film.finish() == nil)
            #expect(film.trouble?.contains("whole") == true && film.trouble?.contains("name") == true, "\(film.trouble ?? "nothing")")
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(left.count == 1)
        }
    }

    /// What the GPU draws for a film is in it, in its proportions.
    @Test(.enabled(if: hasGPU, noGPU)) func theGPUDrawsStraightIntoAFilm() throws {
        try withFolder { folder in
            let device = try #require(MTLCreateSystemDefaultDevice()), renderer = try Renderer(device: device), presenter = try renderer.presenter()
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: 64, height: 64, mipmapped: false)
            (descriptor.usage, descriptor.storageMode) = (.shaderRead, .managed)
            let source = try #require(device.makeTexture(descriptor: descriptor)), film = try FilmFile(in: folder, named: "A", size: SIMD2(640, 360), isLive: true, device: device)
            for index in 0..<20 {
                let pixels: [UInt8] = (0..<64 * 64).flatMap { _ -> [UInt8] in [40, UInt8(100 + index), 200, 255] }
                source.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: pixels, bytesPerRow: 256)
                guard let frame = try film.frame(), let texture = frame.texture, let commands = renderer.queue.makeCommandBuffer() else { continue }
                presenter.encode(source, to: texture, shade: 1, keepsShape: true, into: commands)
                commands.commit()
                commands.waitUntilCompleted()
                try film.add(frame, at: Double(index) / 30)
                usleep(20_000)
            }
            #expect(film.count + film.missed == 20 && film.count > 10)
            let url = try #require(film.finish())
            let shown = bytes(try still(url, at: 0.01))
            let middle = shown(SIMD2(320, 180)), side = shown(SIMD2(60, 180))
            #expect(abs(middle.x - 200) <= 6 && abs(middle.y - 100) <= 6 && abs(middle.z - 40) <= 6 && side.x <= 3, "\(middle), \(side)")
        }
    }
}
