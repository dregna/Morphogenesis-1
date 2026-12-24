import Dispatch
import Foundation
import Metal
import MorphoCamera
import MorphoCore
import MorphoLive
import MorphoRender

/// `bench`: SPEC §32, tests 01 to 04, and what `soak` leaves for 05. An organism grows until so many structures are there, and is then watched by the autonomous camera while it
/// lives on, with the very parts that the application is made of: `Stage`, `SimulationRunner` and `Renderer`.
///
/// Every frame is a thirtieth of a second for the organism and the camera, however long it takes, and the next is begun at once. So if there are more than
/// 30 in a second the organism and the GPU have more to do than in the application. The organism lives beside the frames on threads of its own, as it does
/// there. The size of the picture is fixed, though the application would lower it if the GPU were too slow.
///
/// With `--steady yes` every frame waits for the organism. Then two runs show exactly the same pictures and what they cost can be compared, but the times
/// from frame to frame have that wait in them.
struct BenchmarkCommand {
    /// Structures that have to be there: limbs, dead or alive, as long as something is left of them.
    private static let populations = ["01": 100, "02": 1000, "03": 5000, "04": 10_000]
    /// A usual life of 1000 s and more has some 1000 to 4700 of them, so more take a richer world.
    private static func config(_ test: String) -> SimConfig {
        var config = SimConfig.standard
        guard test == "03" || test == "04" else { return config }
        let share = test == "03" ? 1.6 : 3.2
        config.environmentSupply *= share
        config.maxLiving = Int(Double(config.maxLiving) * share)
        config.maxActiveTips = Int(Double(config.maxActiveTips) * share)
        config.maxRetained = Int(Double(config.maxRetained) * share)
        return config
    }

    private var tests = ["01", "02", "03", "04"], profiles: [RenderProfile.Kind] = [.development, .interactive]
    private var seed: UInt64 = 1, frames = 900, file: URL?, folder: URL?, timesPasses = false, isSteady = false

    static let usage = """
        morpho-tool bench [--test 01|02|03|04|05] [--profile development|interactive|exhibition] [--frames N] [--seed N]
                          [--load FILE] [--passes yes|no] [--steady yes|no] [--out FOLDER]
        """

    init(arguments: [String]) throws {
        var rest = arguments[...], chosen: [RenderProfile.Kind] = []
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw UsageError(description: "\(option) needs a value") }
            func fail() -> UsageError { UsageError(description: "invalid value \(value) for \(option)") }
            switch option {
            case "--test":
                guard Self.populations[value] != nil || value == "05" else { throw fail() }
                tests = [value]
            case "--profile":
                guard let kind = RenderProfile.Kind(rawValue: value) else { throw fail() }
                chosen.append(kind)
            case "--frames":
                guard let number = Int(value), number > 1 else { throw fail() }
                frames = number
            case "--seed":
                guard let number = UInt64(value) else { throw fail() }
                seed = number
            case "--load": file = URL(fileURLWithPath: value)
            case "--passes":
                guard value == "yes" || value == "no" else { throw fail() }
                timesPasses = value == "yes"
            case "--steady":
                guard value == "yes" || value == "no" else { throw fail() }
                isSteady = value == "yes"
            case "--out": folder = URL(fileURLWithPath: value, isDirectory: true)
            default: throw UsageError(description: "unknown option \(option)")
            }
        }
        if !chosen.isEmpty { profiles = chosen }
        if tests == ["05"] {
            guard file != nil else { throw UsageError(description: "test 05 needs --load: a save of the life that has gone on for so long, see soak") }
        } else if file != nil { tests = ["file"] }
    }

    /// One test in one profile.
    struct Result: Codable {
        var profile = "", width = 0, height = 0, frames = 0
        /// When it began and when it ended.
        var structuresTotal: [Int] = [], structuresPresent: [Int] = [], structuresLiving: [Int] = [], structuresActive: [Int] = [], age: [Double] = []
        /// Limbs, and webs and fans, of which something was in the picture.
        var limbsRendered = Spread(), sheetsRendered = Spread()
        /// In all passes together, shadows among them.
        var triangles = Spread(), drawCalls = Spread()
        /// From the end of one frame on the GPU to the end of the next, two being under way at a time and nothing waiting for a display.
        var frameMs = Spread()
        var averageFPS = 0.0, minimumFPS = 0.0
        /// The slowest of a hundred frames.
        var onePercentLowFPS = 0.0
        var renderGPUMs = Spread(), renderCPUMs = Spread(), cullingMs = Spread()
        /// Of the organism, for one of its steps, and for a second of the film.
        var simulationMsPerStep = 0.0, simulationMsPerSecond = 0.0, stepsPerSecond = 0.0
        /// Finding out what has changed, for each update and for a second of the film, and handing it to the renderer.
        var geometryUpdateMs = 0.0, geometryUpdateMsPerSecond = 0.0, geometryApplyMs = Spread()
        /// The director's part of a frame, and with `--steady` what the frames waited for the organism.
        var cameraMs = Spread(), waitedForOrganismMs = Spread()
        var processMB = 0.0, gpuMB = 0.0, gpuGeometryMB = 0.0, gpuTargetsMB = 0.0
        /// Only if asked for. Passes then wait for each other.
        var passesMs: [String: Double]?
    }

    struct Spread: Codable {
        var mean = 0.0, p95 = 0.0, p99 = 0.0, most = 0.0
        init() {}
        init(_ values: [Double]) {
            guard !values.isEmpty else { return }
            let sorted = values.sorted()
            func share(_ q: Double) -> Double { sorted[min(max(Int((q * Double(sorted.count)).rounded(.up)) - 1, 0), sorted.count - 1)] }
            (mean, p95, p99, most) = (values.reduce(0, +) / Double(values.count), share(0.95), share(0.99), sorted.last!)
        }
    }

    struct Report: Codable {
        var test: String, structuresWanted: Int?, seed: UInt64, isUsualLife: Bool, isSteady: Bool, machine: Machine, results: [Result]
    }

    func run() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
        for test in tests {
            let machine = Machine(device), life = try life(for: test)
            var report = Report(test: test, structuresWanted: Self.populations[test], seed: 0, isUsualLife: true, isSteady: isSteady, machine: machine, results: [])
            for kind in profiles {
                let organism = try SaveFile.decode(life).organism
                var usual = SimConfig.standard
                usual.seed = organism.config.seed
                (report.seed, report.isUsualLife) = (organism.config.seed, organism.config == usual)
                let result = try measure(test, organism, .named(kind), device)
                report.results.append(result)
                Self.tell(test, result)
            }
            if let folder { try writeMeasurements(report, to: folder.appendingPathComponent(test == "file" ? "file.json" : "test-\(test).json")) }
        }
    }

    private func life(for test: String) throws -> Data {
        if let file { return try Data(contentsOf: file) }
        let organism = Organism(seed: seed, config: Self.config(test)), wanted = Self.populations[test]!, start = Date()
        while organism.branches.count < wanted {
            guard organism.time < 6000 else { throw UsageError(description: "test \(test): there were never \(wanted) structures in 6000 s") }
            organism.advance(ticks: 1)
        }
        print(String(format: "test %@: %d structures at %.0f s, grown in %.1f s", test, organism.branches.count, organism.time, Date().timeIntervalSince(start)))
        return SaveFile(organism: organism, life: UUID()).encode()
    }

    /// Frames that are drawn before it is measured: memory is made, and the system prepares the shaders.
    private static let rehearsals = 30

    private func measure(_ test: String, _ organism: Organism, _ profile: RenderProfile, _ device: MTLDevice) throws -> Result {
        let dt = 1.0 / 30, renderer = try Renderer(device: device)
        renderer.profile = profile
        renderer.timesPasses = timesPasses
        let stage = Stage(SimulationRunner(organism: organism, life: UUID()).arrive())
        // A young body has ten times as many limbs half a minute later. It lives slowly, so that the test is still of what it says.
        if test == "01" || test == "02" { stage.speed = 0.1 }
        stage.aspect = Double(profile.width) / Double(profile.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: profile.width, height: profile.height, mipmapped: false)
        (descriptor.storageMode, descriptor.usage) = (.private, [.renderTarget, .shaderRead])
        guard let picture = device.makeTexture(descriptor: descriptor) else { throw RenderError.outOfMemory("a picture") }

        var result = Result()
        (result.profile, result.width, result.height, result.frames) = (profile.kind.rawValue, profile.width, profile.height, frames)
        // The runner has the organism to itself, except while it rests.
        func count() {
            let stats = organism.stats
            result.structuresTotal.append(stats.historical)
            result.structuresPresent.append(stats.retained)
            result.structuresLiving.append(stats.living)
            result.structuresActive.append(stats.active)
            result.age.append(stats.age)
        }
        let lock = NSLock(), inFlight = DispatchSemaphore(value: 2), all = DispatchGroup()
        var ends = [Double](repeating: 0, count: frames), gpu = ends, failure: Error?
        var limbs: [Double] = [], sheets: [Double] = [], triangles: [Double] = [], calls: [Double] = [], encoded: [Double] = [], culled: [Double] = []
        var applied: [Double] = [], directed: [Double] = [], waited: [Double] = [], passes: [String: Double] = [:], passFrames = 0
        var costs = stage.runner.costs, mostGPU = 0, start = 0.0

        for index in -Self.rehearsals..<frames {
            try autoreleasepool {
                if index == 0 {
                    all.wait()
                    while !stage.runner.isAtRest { usleep(100) }
                    count()
                    (costs, start) = (stage.runner.costs, ProcessInfo.processInfo.systemUptime)
                }
                var clock = DispatchTime.now()
                func lap() -> Double { defer { clock = .now() }; return Double(DispatchTime.now().uptimeNanoseconds - clock.uptimeNanoseconds) / 1e6 }
                let moment = stage.advance(by: dt), camera = lap()
                while isSteady, !stage.runner.isAtRest { usleep(20) }
                let wait = lap()
                for delta in stage.takeDue() { try renderer.apply(delta) }
                let apply = lap()
                inFlight.wait()
                _ = lap()
                guard let commands = renderer.queue.makeCommandBuffer() else { throw RenderError.outOfMemory("a frame") }
                try renderer.encode(pose: moment.pose, light: moment.light, simTime: moment.time, into: FrameTarget(commands: commands, texture: picture))
                all.enter()
                commands.addCompletedHandler { commands in
                    lock.withLock {
                        if let error = commands.error { failure = error }
                        if index >= 0 { (ends[index], gpu[index]) = (commands.gpuEndTime, (commands.gpuEndTime - commands.gpuStartTime) * 1e3) }
                    }
                    inFlight.signal()
                    all.leave()
                }
                commands.commit()
                let encode = lap()
                guard index >= 0 else { return }
                let stats = renderer.stats
                limbs.append(Double(stats.visibleLimbs))
                sheets.append(Double(stats.visibleSheets))
                triangles.append(Double(stats.allTriangles))
                calls.append(Double(stats.allDrawCalls))
                encoded.append(encode)
                culled.append(stats.cullTime * 1e3)
                applied.append(apply)
                directed.append(camera)
                waited.append(wait)
                mostGPU = max(mostGPU, device.currentAllocatedSize)
                if timesPasses, index > 2 {
                    for pass in stats.passTimes { passes[pass.name, default: 0] += pass.seconds * 1e3 }
                    passFrames += 1
                }
            }
        }
        all.wait()
        if let failure { throw failure }

        let intervals = zip(ends, [start] + ends).dropFirst().map { ($0 - $1) * 1e3 }, seconds = Double(frames) * dt, now = stage.runner.costs, stats = renderer.stats
        while !stage.runner.isAtRest { usleep(100) }
        count()
        result.frameMs = Spread(intervals)
        (result.averageFPS, result.minimumFPS, result.onePercentLowFPS) = (1e3 / result.frameMs.mean, 1e3 / result.frameMs.most, 1e3 / result.frameMs.p99)
        (result.limbsRendered, result.sheetsRendered, result.triangles, result.drawCalls) = (Spread(limbs), Spread(sheets), Spread(triangles), Spread(calls))
        (result.renderGPUMs, result.renderCPUMs, result.cullingMs) = (Spread(gpu), Spread(encoded), Spread(culled))
        (result.geometryApplyMs, result.cameraMs, result.waitedForOrganismMs) = (Spread(applied), Spread(directed), Spread(waited))
        let steps = Double(max(now.stepCount - costs.stepCount, 1)), updates = Double(max(now.updateCount - costs.updateCount, 1))
        (result.simulationMsPerStep, result.simulationMsPerSecond, result.stepsPerSecond) = ((now.steps - costs.steps) * 1e3 / steps, (now.steps - costs.steps) * 1e3 / seconds, steps / seconds)
        (result.geometryUpdateMs, result.geometryUpdateMsPerSecond) = ((now.updates - costs.updates) * 1e3 / updates, (now.updates - costs.updates) * 1e3 / seconds)
        let mb = 1_048_576.0
        (result.processMB, result.gpuMB) = (Double(Machine.footprint()) / mb, Double(mostGPU) / mb)
        (result.gpuGeometryMB, result.gpuTargetsMB) = (Double(stats.geometryBytes) / mb, Double(stats.targetBytes) / mb)
        if passFrames > 0 { result.passesMs = passes.mapValues { $0 / Double(passFrames) } }
        return result
    }

    private static func tell(_ test: String, _ r: Result) {
        print(String(format: "test %@, %@ %dx%d: %.1f FPS on average, %.1f at the least (1%% low %.1f); frame %.2f ms, p99 %.2f", test, r.profile, r.width, r.height, r.averageFPS, r.minimumFPS, r.onePercentLowFPS, r.frameMs.mean, r.frameMs.p99))
        print(String(format: "  structures %d ever, %d present (%d at first), %d living, %d active; in the picture %.0f limbs and %.0f sheets, %.0f triangles, %.0f draw calls",
                     r.structuresTotal.last!, r.structuresPresent.last!, r.structuresPresent.first!, r.structuresLiving.last!, r.structuresActive.last!, r.limbsRendered.mean, r.sheetsRendered.mean, r.triangles.mean, r.drawCalls.mean))
        print(String(format: "  GPU %.2f ms (p99 %.2f, most %.2f); processor for a frame %.2f (culling %.2f), camera %.2f (most %.2f), applying %.2f; organism %.2f ms a step, %.1f steps a second; update %.2f ms",
                     r.renderGPUMs.mean, r.renderGPUMs.p99, r.renderGPUMs.most, r.renderCPUMs.mean, r.cullingMs.mean, r.cameraMs.mean, r.cameraMs.most, r.geometryApplyMs.mean, r.simulationMsPerStep, r.stepsPerSecond, r.geometryUpdateMs))
        print(String(format: "  process %.0f MB; GPU %.0f MB, of which geometry %.0f and targets %.0f", r.processMB, r.gpuMB, r.gpuGeometryMB, r.gpuTargetsMB))
        if let passes = r.passesMs { print("  " + passes.sorted { $0.value > $1.value }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ") + " ms") }
        fflush(stdout)
    }
}
