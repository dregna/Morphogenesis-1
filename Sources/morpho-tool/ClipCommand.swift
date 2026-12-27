import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import MorphoCore
import MorphoRender
import simd

/// `clip`: a film of a living organism along a way that is given, for looking at what is drawn. The camera is on rails: it does not heed what is there.
struct ClipCommand {
    private var seed: UInt64 = 1, age = 600.0
    private var file: URL?
    private var profile = RenderProfile.interactive
    private var from: StillPose?, to: StillPose?
    private var seconds = 20.0, framesPerSecond = 30, rate = 1.0, slide = 0.0, follows = false, near: Double?
    private var film: URL?, stills: URL?, sheet: URL?
    private var every = 1.0, columns = 5
    private var palette: Palette?, look: Data?, light: SIMD3<Double>?

    static let usage = """
        morpho-tool clip [--seed N] [--age SECONDS] [--load FILE] [--profile development|interactive|exhibition] [--size WxH]
                         [--palette NAME] [--look FILE.json] [--light X,Y,Z] --from POSE [--to POSE] [--slide SHARE] [--seconds N] [--fps N] [--rate FACTOR] [--follow yes|no|DISTANCE]
                         [--film FILE.mov] [--stills FOLDER] [--sheet FILE.jpg] [--every SECONDS] [--columns N]
        From one pose to the other, evenly in the logarithm of the distance; and sideways by a share of the distance in focus. With neither it holds
        still. The organism lives on at --rate, 0 is a standstill. With --follow the camera goes along with the body and keeps it in the
        frame, for lives in the time lapse; or with the growing front of a life that has no centre, always at the same distance.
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
            func pose() throws -> StillPose {
                guard let found = StillPose(value) else { throw fail() }
                return found
            }
            switch option {
            case "--seed":
                guard let number = UInt64(value) else { throw fail() }
                seed = number
            case "--age": age = try number(0...1e7)
            case "--load": file = URL(fileURLWithPath: value)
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
            case "--look":
                look = try Data(contentsOf: URL(fileURLWithPath: value))
                _ = try LookConfig().changed(by: look!)
            case "--light":
                let numbers = value.split(separator: ",").compactMap { Double($0) }
                guard numbers.count == 3, numbers.allSatisfy(\.isFinite), numbers != [0, 0, 0] else { throw fail() }
                light = SIMD3(numbers[0], numbers[1], numbers[2])
            case "--from": from = try pose()
            case "--to": to = try pose()
            case "--slide": slide = try number(-10...10)
            case "--seconds": seconds = try number(0.1...3600)
            case "--fps": framesPerSecond = Int(try number(1...120))
            case "--follow":
                follows = value != "no"
                if follows, value != "yes" { near = try number(1...10000) }
            case "--rate": rate = try number(0...100)
            case "--film":
                film = URL(fileURLWithPath: value)
                guard film?.pathExtension.lowercased() == "mov" else { throw UsageError(description: "\(value): films are written as .mov only") }
            case "--stills": stills = URL(fileURLWithPath: value, isDirectory: true)
            case "--sheet": sheet = URL(fileURLWithPath: value)
            case "--every": every = try number(0.01...1e4)
            case "--columns": columns = Int(try number(1...20))
            default: throw UsageError(description: "unknown option \(option)")
            }
        }
        if from == nil { throw UsageError(description: "--from is missing") }
        if film == nil && stills == nil && sheet == nil { throw UsageError(description: "one of --film, --stills and --sheet is needed") }
    }

    /// The pose at `t` from 0 to 1.
    static func between(_ a: CameraPose, _ b: CameraPose, _ t: Double) -> CameraPose {
        let ahead = a.forward, turn = simd_slerp(simd_quatd(angle: 0, axis: a.up), simd_quatd(from: ahead, to: b.forward), t)
        let (near, far) = (log(a.focusDistance), log(b.focusDistance)), distance = exp(near + (far - near) * t)
        let from = a.position + a.focusDistance * a.forward, to = b.position + b.focusDistance * b.forward
        // The target goes as the distance does, so that on screen it moves evenly.
        let part = abs(far - near) < 1e-3 ? t : (a.focusDistance - distance) / (a.focusDistance - b.focusDistance)
        var pose = a
        pose.forward = simd_normalize(turn.act(ahead))
        pose.position = from + part * (to - from) - distance * pose.forward
        (pose.focusDistance, pose.aperture) = (distance, a.aperture / a.focusDistance * distance)
        pose.fovY = a.fovY + (b.fovY - a.fovY) * t
        return pose
    }

    /// Where the tips are in the mean, and how far from there nearly all of them lie.
    private static func middle(of organism: Organism) -> (place: SIMD3<Double>, size: Double) {
        let tips = organism.branches.filter { $0.length > 0 }.map { $0.sample(at: $0.length).position }
        let place = tips.reduce(.zero, +) / Double(max(tips.count, 1)), ways = tips.map { simd_distance($0, place) }.sorted()
        return (place, max(ways.isEmpty ? 1 : ways[ways.count * 97 / 100], 1))
    }

    /// Where a life grows on: the middle of where its leading limbs are at present, a little back from their tips.
    private static func front(of organism: Organism) -> SIMD3<Double> {
        let tips = organism.branches.filter { $0.isLeading && $0.isLiving && $0.velocity > 0 && $0.dusk == 0 }
        guard !tips.isEmpty else { return middle(of: organism).place }
        return tips.reduce(.zero) { $0 + $1.sample(at: 0.85 * $1.length).position } / Double(tips.count)
    }

    func run() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
        let organism: Organism
        var palette = palette ?? .usual
        if let file {
            let save = try SaveFile.decode(Data(contentsOf: file))
            organism = save.organism
            if self.palette == nil { palette = Palette(of: save) }
        } else {
            organism = Organism(seed: seed, config: .standard)
            organism.advance(ticks: Int((age / organism.config.timeStep).rounded()))
        }
        let renderer = try Renderer(device: device), builder = SceneBuilder(), aspect = Double(profile.width) / Double(profile.height)
        renderer.profile = profile
        renderer.look = try look.map { try palette.look.changed(by: $0) } ?? palette.look
        let start = from!.pose(in: organism, aspect: aspect), end = to?.pose(in: organism, aspect: aspect) ?? start
        let light = light ?? StillPose.light(for: start), right = simd_normalize(simd_cross(start.forward, start.up))
        let writer = try film.map {
            try FilmFile(in: $0.deletingLastPathComponent(), named: $0.deletingPathExtension().lastPathComponent, size: SIMD2(profile.width, profile.height), framesPerSecond: framesPerSecond, only: .h264)
        }
        if let stills { try FileManager.default.createDirectory(at: stills, withIntermediateDirectories: true) }
        let frames = max(Int((seconds * Double(framesPerSecond)).rounded()), 1), began = organism.time, step = organism.config.timeStep
        var images: [CGImage] = [], gpu: [Double] = [], due = 0.0, picture = 0
        var middle = Self.middle(of: organism)
        let outset = middle
        var ahead = Self.front(of: organism)
        for frame in 0..<frames {
            let time = Double(frame) / Double(framesPerSecond), x = frames > 1 ? Double(frame) / Double(frames - 1) : 0
            // It sets out and comes to rest softly, and goes evenly in between.
            let ease = 0.12, t = x < ease ? x * x / (2 * ease * (1 - ease)) : x > 1 - ease ? 1 - (1 - x) * (1 - x) / (2 * ease * (1 - ease)) : (x - ease / 2) / (1 - ease)
            var pose = Self.between(start, end, t)
            pose.position += slide * (t - 0.5) * pose.focusDistance * right
            // Between two steps of the organism, as in the application.
            let now = began + time * rate
            while organism.time < now - 1e-9 { organism.advance(ticks: 1) }
            if follows, let near {
                ahead += (1 - exp(-1 / (3 * Double(framesPerSecond)))) * (Self.front(of: organism) - ahead)
                (pose.focusDistance, pose.aperture) = (near, pose.aperture * near / pose.focusDistance)
                pose.position = ahead - near * pose.forward
            } else if follows {
                let present = Self.middle(of: organism), share = 1 - exp(-1 / (2 * Double(framesPerSecond)))
                middle = (middle.place + share * (present.place - middle.place), middle.size + share * (present.size - middle.size))
                let target = pose.position + pose.focusDistance * pose.forward + middle.place - outset.place, wider = middle.size / outset.size
                (pose.focusDistance, pose.aperture) = (pose.focusDistance * wider, pose.aperture * wider)
                pose.position = target - pose.focusDistance * pose.forward
            }
            let delta = builder.delta(from: organism)
            if delta.base == nil || delta.revision != renderer.revision { try renderer.apply(delta) }
            let isDue = (stills != nil || sheet != nil) && time >= due - 1e-9
            guard isDue || writer != nil else { continue }
            let image = try Offscreen.render(renderer, pose: pose, light: light, simTime: max(now, organism.time - step))
            gpu.append(renderer.stats.gpuTime)
            try writer?.add(image, at: time)
            guard isDue else { continue }
            due += every
            if let stills { try PictureFile.write(image, to: stills.appendingPathComponent(String(format: "%04d.png", picture))) }
            if sheet != nil { images.append(try contactSheet([image], columns: 1, width: 640)) }
            picture += 1
        }
        if let writer {
            guard let url = writer.finish(at: Double(frames) / Double(framesPerSecond)) else { throw RenderError.failed(writer.trouble ?? "the film cannot be played") }
            print("film: \(url.path)")
        }
        if let sheet { try PictureFile.write(contactSheet(images, columns: columns, width: 480), to: sheet) }
        let sorted = gpu.sorted()
        print(String(format: "seed %d from %.0f s; distance %.3f to %.3f; %d frames, GPU at %dx%d: middle %.1f ms, most %.1f ms", organism.config.seed, began, start.focusDistance, end.focusDistance, frames,
                     profile.width, profile.height, sorted[sorted.count / 2] * 1e3, sorted.last! * 1e3))
    }
}
