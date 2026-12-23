import AVFoundation
import Foundation
import Metal
import MorphoCamera
import MorphoRender
import Testing
@testable import MorphoCore
@testable import MorphoLive

private let gpu = MTLCreateSystemDefaultDevice()

/// Films of what is to come. Only in temporary folders.
@Suite(.serialized) struct FilmMakerTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        // One coder at a time, as in the application: a second one that works meanwhile is given fewer bits by the system.
        let coder = open(FileManager.default.temporaryDirectory.appendingPathComponent("morphogenesis-tests.coder").path, O_CREAT | O_RDWR, 0o600)
        flock(coder, LOCK_EX)
        defer { close(coder) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("made " + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func copy(_ runner: SimulationRunner, in folder: URL) throws -> SaveFile {
        let keeper = LifeKeeper(store: SaveStore(directory: folder.appendingPathComponent("Lives")), settings: .beside(folder.appendingPathComponent("Lives")))
        let done = DispatchSemaphore(value: 0)
        var result: Result<SaveFile, SaveError>?
        keeper.copy(runner, camera: nil, render: nil) { result = $0; done.signal() }
        done.wait()
        return try result!.get()
    }

    private func plan(_ seconds: Int) -> FilmPlan { var plan = FilmPlan(); (plan.seconds, plan.height) = (seconds, 180); return plan }

    private func run(_ maker: FilmMaker, onFrame: @escaping (FilmMaker.Progress) -> Void = { _ in }) -> FilmMaker.Outcome {
        let done = DispatchSemaphore(value: 0)
        var outcome: FilmMaker.Outcome?
        maker.start(onFrame: { progress, _ in onFrame(progress) }, then: { outcome = $0; done.signal() })
        done.wait()
        return outcome!
    }

    /// Every frame is there, the living organism has not moved, and the same film comes again.
    @Test(.enabled(if: gpu != nil)) func aFilmHasEveryFrameAndLeavesTheLivingAlone() throws {
        try withFolder { folder in
            let living = SimulationRunner(organism: grown(seed: 2, ticks: 2000), life: UUID()), before = living.digestNow()
            var digests: [UInt64] = [], ticks: [Int] = []
            for index in 0..<2 {
                let maker = try FilmMaker(of: copy(living, in: folder), plan: plan(3), aspect: 16.0 / 9, look: LookConfig(), speeds: [:], folder: folder, name: "Film \(index)", device: gpu!)
                var steps: [Int] = []
                let outcome = run(maker) { steps.append($0.done) }
                #expect(steps == Array(1...90) && outcome.frames == 90 && outcome.problem == nil && outcome.size == SIMD2(320, 180))
                #expect(abs((outcome.url.flatMap(FilmFile.length) ?? 0) - 3) < 0.02)
                let end = maker.runner.digestNow()
                (digests, ticks) = (digests + [end.digest], ticks + [end.tick])
                // The copy has lived as the other one will.
                #expect(end.digest == grown(seed: 2, ticks: end.tick).stateDigest() && end.tick > 2000)
            }
            #expect(digests[0] == digests[1] && ticks[0] == ticks[1])
            #expect(living.digestNow() == before)
        }
    }

    @Test(.enabled(if: gpu != nil)) func aFilmThatIsStoppedKeepsWhatItHas() throws {
        try withFolder { folder in
            let living = SimulationRunner(organism: grown(seed: 2, ticks: 1000), life: UUID())
            let maker = try FilmMaker(of: copy(living, in: folder), plan: plan(60), aspect: 1.5, look: LookConfig(), speeds: ["lifeSpeed": 4], folder: folder, name: "Film", device: gpu!)
            let outcome = run(maker) { if $0.done == 45 { maker.stop() } }
            #expect(outcome.frames == 45 && outcome.problem == nil && abs((outcome.url.flatMap(FilmFile.length) ?? 0) - 1.5) < 0.02)
        }
    }

    @Test(.enabled(if: gpu != nil)) func aFullDiskLeavesAFilmThatCanBePlayed() throws {
        try withFolder { folder in
            let living = SimulationRunner(organism: grown(seed: 2, ticks: 1000), life: UUID())
            var room: Int64 = 100 << 30
            let maker = try FilmMaker(of: copy(living, in: folder), plan: plan(10), aspect: 1.5, look: LookConfig(), speeds: [:], folder: folder, name: "Film", device: gpu!) {
                try FilmFile(in: folder, named: "Film", size: $0, device: gpu!, freeSpace: { _ in room })
            }
            let outcome = run(maker) { if $0.done == 40 { room = 0 } }
            #expect(outcome.frames == 60 && outcome.problem?.contains("disk") == true && abs((outcome.url.flatMap(FilmFile.length) ?? 0) - 2) < 0.02)
        }
    }

    /// Frames of a recording stand where they stood in time, and one that is left out leaves the one before it in its place.
    @Test(.enabled(if: gpu != nil)) func aRecordingKeepsTheTimeWhateverIsLeftOut() throws {
        try withFolder { folder in
            let renderer = try Renderer(device: gpu!), presenter = try renderer.presenter()
            let live = LiveFilm(try FilmFile(in: folder, named: "Live", size: SIMD2(320, 180), isLive: true, device: gpu!)) { Issue.record("\($0)") }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: 320, height: 180, mipmapped: false)
            descriptor.usage = [.shaderRead, .renderTarget]
            let picture = try #require(gpu!.makeTexture(descriptor: descriptor)), start = 1000.0
            for index in 0..<60 where !(20..<40).contains(index) {
                guard let commands = renderer.queue.makeCommandBuffer() else { continue }
                live.draw(picture, with: presenter, shade: 1, at: start + Double(index) / 30, into: commands)
                commands.commit()
                usleep(25_000)
            }
            let done = DispatchSemaphore(value: 0)
            var url: URL?
            live.finish { url = $0; done.signal() }
            done.wait()
            let state = live.state
            #expect(state.frames + state.missed == 40 && state.frames > 20 && abs(state.seconds - 59.0 / 30) < 1e-6)
            #expect(abs((url.flatMap(FilmFile.length) ?? 0) - (59.0 / 30 + 1.0 / 60)) < 0.02)
        }
    }

    /// It says so once, and what there was until then can be played.
    @Test(.enabled(if: gpu != nil)) func aRecordingOnAFullDiskEndsWell() throws {
        try withFolder { folder in
            let renderer = try Renderer(device: gpu!), presenter = try renderer.presenter()
            var room: Int64 = 100 << 30
            let told = DispatchSemaphore(value: 0), lock = NSLock()
            var problems: [String] = []
            let live = LiveFilm(try FilmFile(in: folder, named: "Live", size: SIMD2(320, 180), isLive: true, device: gpu!, freeSpace: { _ in room })) { problem in
                lock.withLock { problems.append(problem) }
                told.signal()
            }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: 320, height: 180, mipmapped: false)
            descriptor.usage = [.shaderRead, .renderTarget]
            let picture = try #require(gpu!.makeTexture(descriptor: descriptor))
            for index in 0..<90 {
                if index == 45 { room = 0 }
                guard let commands = renderer.queue.makeCommandBuffer() else { continue }
                live.draw(picture, with: presenter, shade: 1, at: 5 + Double(index) / 30, into: commands)
                commands.commit()
                usleep(25_000)
            }
            #expect(told.wait(timeout: .now() + 5) == .success)
            let done = DispatchSemaphore(value: 0)
            var url: URL?
            live.finish { url = $0; done.signal() }
            done.wait()
            #expect(lock.withLock { problems.count } == 1 && problems.first?.contains("disk") == true)
            #expect((url.flatMap(FilmFile.length) ?? 0) > 1.4 && live.state.frames >= 40)
        }
    }
}
