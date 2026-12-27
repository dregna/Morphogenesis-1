import Foundation
import Metal
import MorphoCamera
import MorphoCore
import MorphoRender
import simd

/// `still`: pictures of one organism, and what they cost.
struct StillCommand {
    private var config = SimConfig.standard, seed: UInt64 = 1
    private var age = 600.0
    private var file: URL?
    private var profile = RenderProfile.interactive
    /// Every `--out` belongs to the latest `--pose`.
    private var pictures: [(pose: StillPose, name: String, out: URL)] = []
    private var repeats = 0
    /// Nil for that of the life, and for one that has none the usual one.
    private var palette: Palette?
    /// A file with what is to be different from the palette.
    private var look: Data?
    /// Nil for what suits the pose.
    private var light: SIMD3<Double>?
    private var timesPasses = false
    /// For films: how many frames, and what changes from one to the next.
    private var frames = 1, turn = 0.0, step = 0

    static let usage = """
        morpho-tool still [--seed N] [--life standard|endless] [--age SECONDS] [--load FILE] [--profile development|interactive|exhibition]
                          [--size WxH] [--time FRAMES] [--passes yes|no]
                          [--palette NAME] [--look FILE.json] [--light X,Y,Z] [--without shadows|occlusion|lens|bloom|hairs|sheets|filaments]
                          [--frames N] [--turn DEGREES] [--step TICKS] --pose POSE --out FILE.png [--pose POSE --out FILE.png ...]
        --palette is one of \(Palette.names). Without it a loaded life is shown in its own.
        --look is a file such as {"film":{"bloom":1},"glow":{"ember":[1,0.3,0.03]}}, which acts on top of the palette.
        With --frames, each picture is a film: its files are numbered, and from frame to frame the eye turns about
        what it looks at, and the organism lives on by some ticks. --light is the direction toward the key light in the world.
        """

    init(arguments: [String]) throws {
        var rest = arguments[...]
        var pose = (StillPose.whole, "whole")
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw UsageError(description: "\(option) needs a value") }
            func fail() -> UsageError { UsageError(description: "invalid value \(value) for \(option)") }
            switch option {
            case "--seed":
                guard let number = UInt64(value) else { throw fail() }
                seed = number
            case "--age":
                guard let number = Double(value), number >= 0, number.isFinite else { throw fail() }
                age = number
            case "--life":
                guard let rules = ["endless": SimConfig.endless, "standard": .standard][value] else { throw fail() }
                config = rules
            case "--load":
                file = URL(fileURLWithPath: value)
            case "--profile":
                guard let kind = RenderProfile.Kind(rawValue: value) else { throw fail() }
                profile = .named(kind)
            case "--size":
                let numbers = value.split(separator: "x").compactMap { Int($0) }
                guard numbers.count == 2, numbers.allSatisfy({ 1...5120 ~= $0 }) else { throw fail() }
                (profile.width, profile.height) = (numbers[0], numbers[1])
            case "--time":
                guard let number = Int(value), number > 0 else { throw fail() }
                repeats = number
            case "--passes":
                guard value == "yes" || value == "no" else { throw fail() }
                timesPasses = value == "yes"
            case "--frames":
                guard let number = Int(value), number > 0 else { throw fail() }
                frames = number
            case "--turn":
                guard let number = Double(value), number.isFinite else { throw fail() }
                turn = number * .pi / 180
            case "--step":
                guard let number = Int(value), number >= 0 else { throw fail() }
                step = number
            case "--look":
                look = try Data(contentsOf: URL(fileURLWithPath: value))
                _ = try LookConfig().changed(by: look!)
            case "--palette":
                guard let found = Palette(named: value) else { throw fail() }
                palette = found
            case "--light":
                let numbers = value.split(separator: ",").compactMap { Double($0) }
                guard numbers.count == 3, numbers.allSatisfy(\.isFinite), numbers != [0, 0, 0] else { throw fail() }
                light = SIMD3(numbers[0], numbers[1], numbers[2])
            case "--without":
                switch value {
                case "shadows": profile.shadowSize = 0
                case "occlusion": profile.occlusionTaps = 0
                case "lens": profile.lensTaps = 0
                case "bloom": profile.hasBloom = false
                case "hairs": profile.hasHairs = false
                case "sheets": profile.hasSheets = false
                case "filaments": profile.hasFilaments = false
                default: throw fail()
                }
            case "--pose":
                guard let found = StillPose(value) else { throw fail() }
                pose = (found, value)
            case "--out":
                pictures.append((pose.0, pose.1, URL(fileURLWithPath: value)))
            default:
                throw UsageError(description: "unknown option \(option)")
            }
        }
        if pictures.isEmpty { throw UsageError(description: "--out is missing") }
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
            organism = Organism(seed: seed, config: config)
            organism.advance(ticks: Int((age / organism.config.timeStep).rounded()))
        }
        let renderer = try Renderer(device: device)
        renderer.profile = profile
        renderer.look = try look.map { try palette.look.changed(by: $0) } ?? palette.look
        renderer.timesPasses = timesPasses
        let start = Date(), builder = SceneBuilder()
        let delta = builder.delta(from: organism)
        let built = Date()
        try renderer.apply(delta)
        print(String(format: "seed %d at %.0f s: %d limbs, %d nodes; scene built in %.0f ms, applied in %.0f ms",
                     organism.config.seed, organism.time, delta.changedLimbs, delta.changedNodes,
                     built.timeIntervalSince(start) * 1e3, Date().timeIntervalSince(built) * 1e3))

        for (pose, name, out) in pictures {
            let view = pose.pose(in: organism, aspect: Double(profile.width) / Double(profile.height)), light = light ?? StillPose.light(for: view)
            renderer.recall()
            let image = try Offscreen.render(renderer, pose: view, light: light, simTime: organism.time)
            if frames > 1 {
                try film(of: organism, from: view, light: light, with: renderer, builder: builder, to: out)
                continue
            }
            try PictureFile.write(image, to: out)
            var times = [renderer.stats.gpuTime], cullTimes = [renderer.stats.cullTime]
            for index in 0..<repeats {
                // In one piece, as in a window, since the times are those of one frame.
                _ = try Offscreen.render(renderer, pose: view, light: light, simTime: organism.time, largestTile: max(profile.width, profile.height))
                if index == 0 { (times, cullTimes) = ([], []) }
                times.append(renderer.stats.gpuTime)
                cullTimes.append(renderer.stats.cullTime)
            }
            let stats = renderer.stats
            func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] * 1e3 }
            print(String(format: "%@ %dx%d: GPU %.2f ms, culling %.2f ms, %d triangles, %d pieces, %d draw calls, %d of %d limbs, geometry %.1f MB, targets %.0f MB",
                         name, profile.width, profile.height, median(times), median(cullTimes), stats.triangles, stats.pieces,
                         stats.drawCalls, stats.visibleLimbs, stats.limbs, Double(stats.geometryBytes) / 1_048_576,
                         Double(stats.targetBytes) / 1_048_576))
            print(String(format: "  %d sheets, %d strands, %d triangles", stats.visibleSheets, stats.strands, stats.sheetTriangles))
            if timesPasses {
                print("  " + stats.passTimes.map { String(format: "%@ %.2f", $0.name, $0.seconds * 1e3) }.joined(separator: ", ") + " ms")
            }
            let eye = view.position, target = view.position + view.forward * view.focusDistance
            print(String(format: "  %.5f,%.5f,%.5f,%.5f,%.5f,%.5f", eye.x, eye.y, eye.z, target.x, target.y, target.z))
        }
    }

    private func film(of organism: Organism, from start: CameraPose, light: SIMD3<Double>, with renderer: Renderer, builder: SceneBuilder, to out: URL) throws {
        let target = start.position + start.focusDistance * simd_normalize(start.forward)
        for index in 0..<frames {
            if index > 0, step > 0 {
                organism.advance(ticks: step)
                try renderer.apply(builder.delta(from: organism))
            }
            let rotation = simd_quatd(angle: Double(index) * turn, axis: start.up)
            var pose = start
            pose.position = target + rotation.act(start.position - target)
            pose.forward = rotation.act(start.forward)
            let image = try Offscreen.render(renderer, pose: pose, light: light, simTime: organism.time)
            let name = out.deletingPathExtension().lastPathComponent + String(format: "-%03d.png", index)
            try PictureFile.write(image, to: out.deletingLastPathComponent().appendingPathComponent(name))
        }
    }
}
