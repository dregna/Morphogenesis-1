import Foundation
import Metal
import MorphoCamera
import MorphoCore
import MorphoLive
import MorphoRender

/// `soak`: SPEC §32, test 05, and §30. One organism lives for as long as is wished, as fast as the machine can, with all that lasts as long as it does in
/// the application: its saves by the same rules in a store of its own, the log of what has retired, and, if wished, the scene on the GPU.
///
/// There is no display, and no camera beyond one that shows the whole body. Steps are measured by the time that their thread was at work, all else by the
/// clock on the wall, so that the times of saves are only worth what the machine was quiet.
struct SoakCommand {
    private var seed: UInt64 = 1, duration = 60_000.0, every = 1000.0, config = SimConfig.standard, load: URL?
    private var folder: URL?, output: URL?, hasScene = false, archive = SaveStore.Limits().archive

    static let usage = """
        morpho-tool soak --store FOLDER [--seed N] [--duration SECONDS] [--every SECONDS] [--config FILE] [--load FILE]
                         [--scene yes|no] [--log-limit BYTES] [--out FILE]
        """

    init(arguments: [String]) throws {
        var rest = arguments[...]
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw UsageError(description: "\(option) needs a value") }
            func fail() -> UsageError { UsageError(description: "invalid value \(value) for \(option)") }
            func positive() throws -> Double {
                guard let number = Double(value), number > 0, number.isFinite else { throw fail() }
                return number
            }
            switch option {
            case "--seed":
                guard let number = UInt64(value) else { throw fail() }
                seed = number
            case "--duration": duration = try positive()
            case "--every": every = try positive()
            case "--config": config = try SimConfig.load(from: URL(fileURLWithPath: value))
            case "--load": load = URL(fileURLWithPath: value)
            case "--store": folder = URL(fileURLWithPath: value, isDirectory: true)
            case "--out": output = URL(fileURLWithPath: value)
            case "--log-limit": archive = Int(try positive())
            case "--scene":
                guard value == "yes" || value == "no" else { throw fail() }
                hasScene = value == "yes"
            default: throw UsageError(description: "unknown option \(option)")
            }
        }
        // It writes there for hours, so never into a place that nobody has named.
        guard folder != nil else { throw UsageError(description: "--store is needed: a folder for the saves of this run") }
    }

    struct Row: Codable {
        var age = 0.0
        var living = 0, active = 0, dormant = 0, buds = 0, dead = 0, present = 0, ever = 0, webs = 0, fans = 0, generation = 0
        /// The most since the row before, looked at once for every second of life.
        var mostLiving = 0, mostPresent = 0
        /// Since the row before.
        var births = 0, regenerations = 0, deaths = 0, collapses = 0, retired = 0
        var vigour = 0.0, income = 0.0
        /// Of the processor.
        var stepMs = 0.0, slowestStepMs = 0.0
        /// Of the state, and of freezing it on the organism's own thread.
        var saveMB = 0.0, freezeMs = 0.0, saveMs = 0.0, loadMs = 0.0
        var files = 0, storeMB = 0.0, logMB = 0.0
        var processMB = 0.0
        /// Only with a scene.
        var updateMs: Double?, geometryMB: Double?, gpuMB: Double?
    }

    struct Report: Codable {
        var seed: UInt64, isUsualLife: Bool
        /// Only of a life that is not usual.
        var settings: SimConfig?
        /// What was wished, and the age at the last row. The two differ if the run was broken off.
        var duration: Double, reached = 0.0, isFinished = false
        var machine: Machine, rows: [Row] = [], digest = ""
    }

    func run() throws {
        let organism = try load.map { try SaveFile.decode(Data(contentsOf: $0)).organism } ?? Organism(seed: seed, config: config), life = UUID()
        var usual = SimConfig.standard
        usual.seed = organism.config.seed
        var limits = SaveStore.Limits()
        limits.archive = archive
        let store = SaveStore(directory: folder!, limits: limits), step = organism.config.timeStep
        _ = try store.beginSession()
        defer { try? store.endSession() }

        let scene = hasScene ? try Scene() : nil, machine = Machine(scene?.renderer.device)
        // One look, and one update of the scene, for each simulated second, one autosave for every 200, and snapshots as in the application.
        let perUpdate = max(Int((1 / step).rounded()), 1), perSave = Int((200 / step).rounded()), perSnapshot = Int((1200 / step).rounded()), perRow = max(Int((every / step).rounded()), 1)
        let begin = organism.tick, last = begin + Int((duration / step).rounded())
        var report = Report(seed: organism.config.seed, isUsualLife: organism.config == usual, settings: organism.config == usual ? nil : organism.config, duration: duration, machine: machine)
        var row = Row(), before = organism.stats, stepping = 0.0, updating = 0.0, updates = 0, retired = 0
        print("     age  living  active    buds present  births  deaths   ms/step  slowest  save MB  save ms  load ms  files  store MB  log MB  process MB  geometry MB")
        while organism.tick < last {
            // A step has one thread. Its own time does not count what else the machine had to do.
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            organism.step()
            let took = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
            stepping += took
            row.slowestStepMs = max(row.slowestStepMs, took)
            let tick = organism.tick
            if tick % perUpdate == 0 {
                let now = organism.stats
                (row.mostLiving, row.mostPresent) = (max(row.mostLiving, now.living), max(row.mostPresent, now.retained))
            }
            if let scene, tick % perUpdate == 0 {
                updating += try scene.follow(organism)
                updates += 1
            }
            if tick % perSnapshot == 0 || tick % perSave == 0 {
                var frozen: FrozenSave!, url: URL!
                row.freezeMs = Self.milliseconds { frozen = SaveFile(organism: organism, life: life).frozen() }
                row.saveMs = try Self.milliseconds { url = tick % perSnapshot == 0 ? try store.snapshot(frozen) : try store.autosave(frozen) }
                row.loadMs = try Self.milliseconds { _ = try SaveStore.load(url) }
                row.saveMB = Self.megabytes(of: url)
                let gone = organism.drainArchive()
                retired += gone.count
                try store.appendArchive(gone, life: life)
            }
            guard (tick - begin) % perRow == 0 || tick == last else { continue }
            let now = organism.stats, files = try Self.files(in: folder!)
            row.age = now.age
            (row.living, row.active, row.dormant, row.buds, row.dead, row.present, row.ever) = (now.living, now.active, now.dormant, now.buds, now.dead, now.retained, now.historical)
            (row.webs, row.fans, row.generation) = (now.membranes, now.fans, now.deepestLivingGeneration)
            (row.births, row.regenerations, row.deaths, row.collapses) = (now.births - before.births, now.regenerations - before.regenerations, now.deaths - before.deaths, now.collapses - before.collapses)
            (row.retired, row.vigour, row.income) = (retired, now.meanVigor, now.income)
            row.stepMs = stepping / Double((tick - begin - 1) % perRow + 1)
            (row.files, row.storeMB) = (files.count, files.reduce(0) { $0 + Self.megabytes(of: $1) })
            row.logMB = files.filter { $0.pathExtension == "log" }.reduce(0) { $0 + Self.megabytes(of: $1) }
            row.processMB = Double(Machine.footprint()) / 1_048_576
            if let scene, updates > 0 {
                let stats = scene.renderer.stats
                (row.updateMs, row.geometryMB, row.gpuMB) = (updating / Double(updates), Double(stats.geometryBytes) / 1_048_576, Double(scene.renderer.device.currentAllocatedSize) / 1_048_576)
            }
            print(String(format: "%8.0f%8d%8d%8d%8d%8d%8d%10.2f%9.1f%9.2f%9.0f%9.0f%7d%10.1f%8.1f%12.0f%13.0f", row.age, row.living, row.active, row.buds, row.present, row.births, row.deaths, row.stepMs, row.slowestStepMs,
                         row.saveMB, row.saveMs, row.loadMs, row.files, row.storeMB, row.logMB, row.processMB, row.geometryMB ?? 0))
            fflush(stdout)
            report.rows.append(row)
            (report.reached, report.isFinished) = (now.age, tick == last)
            report.digest = String(organism.stateDigest(), radix: 16)
            // With every row, so that a run that is broken off has not been for nothing.
            if let output { try writeMeasurements(report, to: output) }
            (row, before, stepping, updating, updates, retired) = (Row(), now, 0, 0, 0, 0)
        }
        print("digest \(report.digest)")
        // For test 05 of `bench`.
        try SaveFile(organism: organism, life: life).encode().write(to: folder!.appendingPathComponent("end.\(SaveStore.fileExtension)"))
    }

    /// What the application keeps of an organism on the GPU, drawn small.
    private final class Scene {
        let renderer: Renderer
        private let builder = SceneBuilder(), picture: MTLTexture

        init() throws {
            guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
            renderer = try Renderer(device: device)
            renderer.profile = .development
            (renderer.profile.width, renderer.profile.height) = (320, 180)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: 320, height: 180, mipmapped: false)
            (descriptor.storageMode, descriptor.usage) = (.private, .renderTarget)
            guard let picture = device.makeTexture(descriptor: descriptor) else { throw RenderError.outOfMemory("a picture") }
            self.picture = picture
        }

        /// Milliseconds for finding out what is new.
        func follow(_ organism: Organism) throws -> Double {
            try autoreleasepool {
                var delta: SceneDelta!
                let took = SoakCommand.milliseconds { delta = builder.delta(from: organism) }
                try renderer.apply(delta)
                guard let commands = renderer.queue.makeCommandBuffer() else { throw RenderError.outOfMemory("a frame") }
                let pose = CameraPose(position: SIMD3(0, 40, 160), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.7, focusDistance: 160, aperture: 0)
                try renderer.encode(pose: pose, light: SIMD3(0.4, 0.8, 0.45), simTime: organism.time, into: FrameTarget(commands: commands, texture: picture))
                commands.commit()
                commands.waitUntilCompleted()
                if let error = commands.error { throw error }
                return took
            }
        }
    }

    fileprivate static func milliseconds(_ body: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    private static func files(in folder: URL) throws -> [URL] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? []
        return try all.filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
    }

    private static func megabytes(of url: URL) -> Double {
        // Asked anew each time: a URL remembers what it was told before.
        Double((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) / 1_048_576
    }
}
