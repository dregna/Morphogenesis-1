import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import MorphoCore
import MorphoRender
import simd

/// `journey`: lets the autonomous camera watch a living organism, and shows what it saw.
struct JourneyCommand {
    private var config = SimConfig.standard, seed: UInt64 = 1, cameraSeed: UInt64?
    private var age = 600.0
    private var file: URL?
    private var profile = RenderProfile.interactive
    private var seconds = 600.0, skipped = 0.0, framesPerSecond = 30
    private var mode = TemporalDirector.Mode.cinematic, speed = 1.0, cameraSpeed = 1.0
    private var sheet: URL?, film: URL?, stills: URL?
    private var every = 10.0, columns = 6
    private var codec = FilmFile.Codec.hevc
    /// Nil for that of the life, and for one that has none the usual one.
    private var palette: Palette?
    private var isTold = true

    static let usage = """
        morpho-tool journey [--seed N] [--life standard|endless] [--age SECONDS] [--load FILE] [--camera N] [--seconds N] [--skip N] [--fps N]
                            [--time cinematic|realTime] [--speed FACTOR] [--camera-speed FACTOR] [--log yes|no]
                            [--profile development|interactive|exhibition] [--size WxH] [--palette NAME]
                            [--sheet FILE.jpg] [--stills FOLDER] [--every SECONDS] [--columns N] [--film FILE.mov] [--codec hevc|h264]
        Without --sheet, --stills and --film nothing is drawn, and only statistics are printed. --camera is the
        seed of the camera, that of the organism if it is not given. --skip lets time pass before anything is drawn.
        --palette is one of \(Palette.names). Without it a loaded life is shown in its own.
        A film never takes the place of another: if there is one of that name, the new one is given a number.
        """

    init(arguments: [String]) throws {
        (profile.width, profile.height) = (1280, 720)
        var rest = arguments[...]
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw UsageError(description: "\(option) needs a value") }
            func fail() -> UsageError { UsageError(description: "invalid value \(value) for \(option)") }
            func number(_ range: ClosedRange<Double>) throws -> Double {
                guard let number = Double(value), range.contains(number) else { throw fail() }
                return number
            }
            switch option {
            case "--seed":
                guard let number = UInt64(value) else { throw fail() }
                seed = number
            case "--camera":
                guard let number = UInt64(value) else { throw fail() }
                cameraSeed = number
            case "--age": age = try number(0...1e7)
            case "--life":
                guard let rules = ["endless": SimConfig.endless, "standard": .standard][value] else { throw fail() }
                config = rules
            case "--load": file = URL(fileURLWithPath: value)
            case "--seconds": seconds = try number(0.1...1e6)
            case "--skip": skipped = try number(0...1e6)
            case "--fps": framesPerSecond = Int(try number(1...240))
            case "--time":
                guard let named = TemporalDirector.Mode(rawValue: value) else { throw fail() }
                mode = named
            case "--speed": speed = try number(0...100)
            case "--camera-speed": cameraSpeed = try number(0.1...4)
            case "--log":
                guard value == "yes" || value == "no" else { throw fail() }
                isTold = value == "yes"
            case "--profile":
                guard let kind = RenderProfile.Kind(rawValue: value) else { throw fail() }
                let size = (profile.width, profile.height)
                profile = .named(kind)
                (profile.width, profile.height) = size
            case "--size":
                let numbers = value.split(separator: "x").compactMap { Int($0) }
                guard numbers.count == 2, numbers.allSatisfy({ 16...5120 ~= $0 && $0 % 2 == 0 }) else { throw fail() }
                (profile.width, profile.height) = (numbers[0], numbers[1])
            case "--palette":
                guard let found = Palette(named: value) else { throw fail() }
                palette = found
            case "--sheet": sheet = URL(fileURLWithPath: value)
            case "--film":
                film = URL(fileURLWithPath: value)
                guard film?.pathExtension.lowercased() == "mov" else { throw UsageError(description: "\(value): films are written as .mov only") }
            case "--stills": stills = URL(fileURLWithPath: value, isDirectory: true)
            case "--every": every = try number(0.01...1e5)
            case "--columns": columns = Int(try number(1...20))
            case "--codec":
                guard value == "hevc" || value == "h264" else { throw fail() }
                codec = value == "hevc" ? .hevc : .h264
            default:
                throw UsageError(description: "unknown option \(option)")
            }
        }
    }

    func run() throws {
        let organism: Organism
        var palette = palette ?? .usual
        if let file {
            let save = try SaveFile.decode(Data(contentsOf: file))
            organism = save.organism
            if self.palette == nil { palette = Palette(of: save) }
        } else {
            organism = Organism(seed: seed, config: config)
            organism.advance(ticks: Int((age / organism.config.timeStep).rounded()))
        }
        let director = Director(seed: cameraSeed ?? organism.config.seed), aspect = Double(profile.width) / Double(profile.height)
        director.aspect = aspect
        director.speed = cameraSpeed
        let journey = Journey(organism: organism, director: director, mode: mode, speed: speed)
        print(String(format: "seed %d at %.0f s, radius %.1f, %d limbs alive; watched for %.0f s at %d frames a second", organism.config.seed, organism.time,
                     journey.world.radius, journey.world.living, seconds, framesPerSecond))

        var renderer: Renderer?, writer: FilmFile?
        let builder = SceneBuilder(), draws = sheet != nil || film != nil || stills != nil
        if draws {
            guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
            renderer = try Renderer(device: device)
            renderer?.profile = profile
            renderer?.look = palette.look
            if let stills { try FileManager.default.createDirectory(at: stills, withIntermediateDirectories: true) }
            if let film {
                writer = try FilmFile(in: film.deletingLastPathComponent(), named: film.deletingPathExtension().lastPathComponent, size: SIMD2(profile.width, profile.height), framesPerSecond: framesPerSecond, only: codec)
            }
        }
        var waiting: [Int] = [], vanished: [Double] = []
        var images: [CGImage] = [], statistics = JourneyStatistics(), nextPicture = skipped, picture = 0
        var movement: (Behaviour, RegionKey?, Bool)?, gpu: [Double] = []
        let dt = 1 / Double(framesPerSecond), frames = Int((seconds * Double(framesPerSecond)).rounded())
        for frame in 0..<frames {
            journey.advance(by: dt)
            statistics.add(journey, dt: dt, sampled: frame % (framesPerSecond / 2 + 1) == 0, aspect: aspect)
            let now = (director.movement, director.target, director.isStaying)
            if movement == nil || movement! != now {
                if movement?.0 != now.0 || movement?.1 != now.1 { statistics.began(now.0) }
                movement = now
                if isTold {
                    print(String(format: "%7.1f  %@ %@  [%@]  %.2f R, %.1f units, rate %.2f", journey.elapsed, now.2 ? "   stays:" : director.movement.rawValue + ":", director.targetDescription, director.selectionReason, journey.pose.focusDistance / journey.world.radius, journey.pose.focusDistance, journey.time.rate))
                }
            }
            guard let renderer, journey.elapsed >= skipped else { continue }
            let isDue = (sheet != nil || stills != nil) && journey.elapsed >= nextPicture
            guard isDue || writer != nil else { continue }
            let delta = builder.delta(from: organism)
            if delta.base == nil || delta.revision != renderer.revision { try renderer.apply(delta) }
            let image = try Offscreen.render(renderer, pose: journey.pose, light: director.light, simTime: journey.simTime)
            gpu.append(renderer.stats.gpuTime)
            waiting.append(renderer.waitingLimbs)
            vanished.append(organism.branches.lazy.filter { $0.dusk > 0.92 && renderer.shows($0.id) }.map(\.length).reduce(0, +))
            try writer?.add(image, at: Double(frame) * dt)
            if isDue {
                nextPicture += every
                if let stills { try PictureFile.write(image, to: stills.appendingPathComponent(String(format: "%04d.jpg", picture))) }
                if sheet != nil { images.append(try contactSheet([image], columns: 1, width: 640)) }
                picture += 1
            }
        }
        if let writer {
            guard let url = writer.finish(at: Double(frames) * dt) else { throw RenderError.failed(writer.trouble ?? "the film cannot be played") }
            print("film: \(url.path)")
        }
        if let sheet { try PictureFile.write(contactSheet(images, columns: columns, width: 480), to: sheet) }
        let (costs, counts) = (journey.costs, journey.counts)
        print(statistics.text)
        print(String(format: "costs: step %.2f ms per simulated tick, look %.1f ms and world %.1f ms each of %d, director %.3f ms per frame, %.2f ms at most",
                     costs.steps * 1e3 / Double(max(counts.ticks, 1)), costs.looks * 1e3 / Double(max(counts.looks, 1)),
                     costs.worlds * 1e3 / Double(max(counts.looks, 1)), counts.looks, costs.updates * 1e3 / Double(max(counts.updates, 1)), costs.slowestUpdate * 1e3))
        if waiting.contains(where: { $0 > 0 }) {
            print("given way and still in the picture: \(waiting.max()!) limbs at most, \(waiting.reduce(0, +) / waiting.count) on average; that had to fade in it: \(Int(vanished.max()!)) units of limb at most, in \(vanished.filter { $0 > 0 }.count) of \(vanished.count) pictures")
        }
        if !gpu.isEmpty {
            let sorted = gpu.sorted()
            print(String(format: "GPU at %dx%d: middle %.1f ms, ninetieth %.1f ms, most %.1f ms of %d frames", profile.width, profile.height, sorted[sorted.count / 2] * 1e3,
                         sorted[sorted.count * 9 / 10] * 1e3, sorted.last! * 1e3, sorted.count))
        }
    }
}

private func != (a: (Behaviour, RegionKey?, Bool), b: (Behaviour, RegionKey?, Bool)) -> Bool { a.0 != b.0 || a.1 != b.1 || a.2 != b.2 }
