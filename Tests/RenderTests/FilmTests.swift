import AVFoundation
import CoreGraphics
import Foundation
import Metal
import Testing
@testable import MorphoRender

/// Films are written, survive what may happen meanwhile, and show what was put in. Only in temporary folders.
@Suite(.serialized) struct FilmTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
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
