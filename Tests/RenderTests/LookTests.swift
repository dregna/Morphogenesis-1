import Foundation
import Metal
import MorphoCamera
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// Material, light and air.
extension RenderTests {
    @Test func looksSurviveBeingSaved() throws {
        var look = LookConfig()
        let same = try JSONDecoder().decode(LookConfig.self, from: JSONEncoder().encode(look))
        #expect(same == look)
        look.skin.strandCount = 31
        look.tissue.ivory = LookConfig.color(0x102030)
        look.light.rimDirection = SIMD3(1, 2, 3)
        look.glow.pulse = 0.25
        look.atmosphere.haze = SIMD3(0.5, 0.25, 0.125)
        look.film.vignette = 0
        look.hairs.length = 9
        let decoded = try JSONDecoder().decode(LookConfig.self, from: JSONEncoder().encode(look))
        #expect(decoded == look)
        #expect(decoded != LookConfig())
    }

    /// Old looks go on working when there are new values, and a slip of the pen is not passed over.
    @Test func looksNeedNotBeComplete() throws {
        func look(_ text: String) throws -> LookConfig { try JSONDecoder().decode(LookConfig.self, from: Data(text.utf8)) }
        #expect(try look("{}") == LookConfig())
        var wanted = LookConfig()
        wanted.film.bloom = 1
        wanted.glow.ember = SIMD3(1, 0.5, 0.25)
        #expect(try look(#"{"film":{"bloom":1},"glow":{"ember":[1,0.5,0.25]}}"#) == wanted)
        // Files from before there were sheets have none of their parts.
        var parts = try JSONSerialization.jsonObject(with: JSONEncoder().encode(LookConfig())) as! [String: Any]
        #expect(parts.removeValue(forKey: "sheets") != nil && parts.removeValue(forKey: "filaments") != nil)
        #expect(try JSONDecoder().decode(LookConfig.self, from: JSONSerialization.data(withJSONObject: parts)) == LookConfig())
        for wrong in [#"{"film":{"blom":1}}"#, #"{"flim":{"bloom":1}}"#, #"{"flim":{}}"#, #"{"film":{"bloom":[1,2,3]}}"#, #"{"film":{"bloom":"much"}}"#] {
            #expect(throws: DecodingError.self) { try look(wrong) }
        }
    }

    /// Values that make no sense do not turn everything black, nor into something that is no number.
    @Test func looksCannotSpoilThePicture() {
        func numbers(_ look: LookConfig) -> [Float] {
            var uniforms = LookUniforms(look)
            return withUnsafeBytes(of: &uniforms) { Array($0.bindMemory(to: Float.self)) }
        }
        var look = LookConfig()
        (look.film.bloom, look.skin.strandCount, look.light.key.y, look.light.lampSize) = (.nan, .infinity, .nan, .nan)
        #expect(numbers(look) == numbers(LookConfig()))
        #expect(look.sound(\.light.lampSize) == LookConfig().light.lampSize)
        look = LookConfig()
        (look.glow.crestSpacing, look.glow.crestLength, look.tissue.matureAge, look.skin.poreCount) = (0, 0, 0, -3)
        let uniforms = LookUniforms(look)
        #expect(uniforms.crestSpacing > 0 && uniforms.crestLength > 0 && uniforms.matureAge > 0 && uniforms.poreCount == 1)
    }

    /// By default it is ivory in dark teal, and amber inside.
    @Test func defaultColorsAreThoseOfTheOrganism() {
        let look = LookConfig()
        #expect(look.tissue.ivory == LookConfig.color(0xF2E6CA))
        #expect(look.tissue.amber == LookConfig.color(0xD98725))
        #expect(look.tissue.bronze == LookConfig.color(0x81502E))
        #expect(LookConfig.color(0xFF0000) == SIMD3(1, 0, 0))
        #expect(look.atmosphere.deep.max() < 0.03)
        #expect(look.atmosphere.haze.x < look.atmosphere.haze.y && look.glow.ember.z < look.glow.ember.x)
    }

    @Test(.enabled(if: hasGPU, noGPU)) func everyProfileAndSwitchMakesAPicture() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 90)
        try renderer.apply(SceneBuilder().delta(from: organism))
        let base = organism.branches[0].sample(at: 0).position
        let view = CameraPose(position: base + SIMD3(0, 0, 30), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.8,
                              focusDistance: 30, aperture: 0.5)
        let switches: [(String, (inout RenderProfile) -> Void)] = [
            ("nothing", { _ in }), ("shadows", { $0.shadowSize = 0 }), ("occlusion", { $0.occlusionTaps = 0 }),
            ("lens", { $0.lensTaps = 0 }), ("bloom", { $0.hasBloom = false }), ("hairs", { $0.hasHairs = false }),
            ("anything", { ($0.shadowSize, $0.occlusionTaps, $0.lensTaps, $0.hasBloom, $0.hasHairs) = (0, 0, 0, false, false) }),
        ]
        for kind in RenderProfile.Kind.allCases {
            for (name, change) in switches {
                var profile = RenderProfile.named(kind)
                (profile.width, profile.height) = (160, 90)
                change(&profile)
                renderer.profile = profile
                let image = try Offscreen.render(renderer, pose: view, light: noon, simTime: organism.time)
                let bytes = [UInt8](image.dataProvider!.data! as Data)
                let bright = stride(from: 2, to: bytes.count, by: 4).filter { bytes[$0] > 60 }.count
                #expect(bright > 100, "\(kind) without \(name)")
            }
        }
    }

    // MARK: The weave

    /// What shader code that turns `float4 p` into `float2 found` makes of each of `inputs`. It may use
    /// `frame`, and `records` and `flows` if there is a renderer that has some limbs.
    func work(out code: String, for inputs: [SIMD4<Float>], frame: FrameUniforms = FrameUniforms(), of renderer: Renderer? = nil, look: LookConfig = LookConfig()) throws
        -> [SIMD2<Float>] {
        try work(out: code, for: inputs, frames: [frame], of: renderer, look: look)[0]
    }

    /// The same for each of `frames`.
    private func work(out code: String, for inputs: [SIMD4<Float>], frames: [FrameUniforms], of renderer: Renderer?, look: LookConfig = LookConfig()) throws -> [[SIMD2<Float>]] {
        let device = try renderer?.device ?? #require(MTLCreateSystemDefaultDevice())
        let library = try ShaderLibrary.make(device: device, appending: """

            kernel void workOut(uint id [[thread_position_in_grid]], const device float4 *inputs [[buffer(0)]],
                                constant LookUniforms &look [[buffer(1)]], device float2 *result [[buffer(2)]],
                                constant FrameUniforms &frame [[buffer(3)]], const device LimbRecord *records [[buffer(4)]],
                                const device LimbFlow *flows [[buffer(5)]]) {
                float4 p = inputs[id];
                float2 found;
                \(code)
                result[id] = found;
            }
            """)
        let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "workOut")!)
        var look = LookUniforms(look, path: renderer?.store.origin.path ?? 0)
        return try frames.map { frame in
            var frame = frame
            let output = device.makeBuffer(length: 8 * inputs.count, options: .storageModeShared)!
            let commands = (renderer?.queue ?? device.makeCommandQueue()!).makeCommandBuffer()!
            renderer?.store.staging.flush(into: commands)
            let encoder = commands.makeComputeCommandEncoder()!
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(device.makeBuffer(bytes: inputs, length: 16 * inputs.count), offset: 0, index: 0)
            encoder.setBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 1)
            encoder.setBuffer(output, offset: 0, index: 2)
            encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 3)
            encoder.setBuffer(renderer?.store.records.buffer ?? output, offset: 0, index: 4)
            let flows = renderer?.store.flows(at: frame, look: look) ?? [LimbFlow()]
            encoder.setBuffer(device.makeBuffer(bytes: flows, length: MemoryLayout<LimbFlow>.stride * max(flows.count, 1)), offset: 0, index: 5)
            encoder.dispatchThreads(MTLSize(width: inputs.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            if let error = commands.error { throw error }
            return Array(UnsafeBufferPointer(start: output.contents().bindMemory(to: SIMD2<Float>.self, capacity: inputs.count), count: inputs.count))
        }
    }

    /// Heights of the weave at places on limbs, as the shaders work them out from close by.
    private func heights(_ places: [SIMD4<Float>], aperture: Float) throws -> [Float] {
        try work(out: "found = weave({ p.xy, p.z, p.w }, { 1e-6f, 1e-6f }, float2(0), \(aperture), 12345, look).height;", for: places).map(\.x)
    }

    /// Strands make way for pores in smooth curves, without a kink where a pore begins or ends.
    @Test(.enabled(if: hasGPU, noGPU)) func strandsPassPoresSmoothly() throws {
        let lines = 200, steps = 6000, step: Float = 0.001
        let places = (0..<lines).flatMap { line in (0..<steps).map { SIMD4(Float(line) / Float(lines), Float($0) * step, 0, 0) } }
        let found = try work(out: "Pores pores = poresAt(p.x, p.y, 1, 16, 6, 0.9f, 12345, look); found = float2(pores.shift, pores.hollow);", for: places)
        var sharpest: Float = 0, open = 0
        for line in 0..<lines {
            for index in 1..<steps - 1 {
                let here = line * steps + index
                // Within a pore there are no strands to look at.
                guard found[here - 1].y == 0, found[here].y == 0, found[here + 1].y == 0 else { open += 1; continue }
                sharpest = max(sharpest, abs(found[here + 1].x - 2 * found[here].x + found[here - 1].x) / step)
            }
        }
        #expect(open > lines * steps / 100)
        // The change of direction from step to step. About 1 at the rims, which move aside; an angle at a pore's end makes 45.
        #expect(sharpest < 2, "\(sharpest)")
    }

    /// A strand that runs aslant crosses the middle of a pore somewhere, and from the one side to the other the
    /// pattern stands still. That may be only where the pore is clearly wider than a strand, or a strand would
    /// be seen to end and go on beside itself.
    @Test(.enabled(if: hasGPU, noGPU)) func strandsCrossShallowPoresWithoutALeap() throws {
        let lines = 1500, steps = 4000, strands: Float = 6, step = 1 / Float(steps)
        let places = (0..<lines).flatMap { line in (0..<steps).map { SIMD4(Float($0) * step / 4, Float(line) * 0.0137, 0, 0) } }
        let found = try work(out: "Pores pores = poresAt(p.x, p.y, 1, 16, \(strands), 0.9f, 12345, look); found = float2(pores.shift, pores.hollow);", for: places)
        var narrowest = Float.infinity
        for line in 0..<lines {
            // Stretches where the pattern stands still from left to right: all of it is one place of a strand.
            // Not of a pore that reaches in from beyond the first place.
            var width: Float = 0, isWhole = false
            for index in 1..<steps {
                let turn = 16 * step / 4, rate = 1 + (found[line * steps + index].x - found[line * steps + index - 1].x) / turn
                // It is over only when the pattern clearly moves on, or rounding would cut it into pieces.
                if rate < (width > 0 ? 0.1 : 0.05) {
                    width += turn * strands
                } else {
                    if width > 0, isWhole { narrowest = min(narrowest, width) }
                    (width, isWhole) = (0, true)
                }
            }
        }
        // In widths of a strand.
        #expect(narrowest > 1.2 && narrowest < .infinity, "\(narrowest)")
    }

    /// A pore narrower than a strand would be a cut in the skin.
    @Test(.enabled(if: hasGPU, noGPU)) func poresAreNoCuts() throws {
        let places = (0..<200_000).map { SIMD4(Float($0) * 0.61803399, Float($0) * 0.0137, 0, 0) }
        func most(_ strands: Float) throws -> Float {
            try work(out: "found.x = poresAt(fract(p.x), p.y, 1, 16, \(strands), 0.9f, 12345, look).hollow;", for: places).map(\.x).max()!
        }
        #expect(try most(0.8) == 0)
        #expect(try most(8) > 0.95)
    }

    private func place(_ angle: Float, _ along: Float, _ radius: Float) -> SIMD4<Float> { SIMD4(cos(angle), sin(angle), along, radius) }

    /// Steps across the line where the angle begins anew are no greater than such steps elsewhere.
    @Test(.enabled(if: hasGPU, noGPU)) func skinHasNoSeam() throws {
        let step: Float = 1e-4, radii: [Float] = [0.05, 0.3, 0.7, 1.4, 3, 6, 11]
        for aperture in [Float(0), 0.9] {
            for radius in radii {
                func steps(at angle: Float) throws -> Float {
                    let pairs = (0..<2000).flatMap { index -> [SIMD4<Float>] in
                        let along = Float(index) * 0.037 * radius
                        return [place(angle - step, along, radius), place(angle + step, along, radius)]
                    }
                    let found = try heights(pairs, aperture: aperture)
                    let isSound = found.allSatisfy { $0.isFinite }
                    #expect(isSound)
                    return stride(from: 0, to: found.count, by: 2).reduce(0) { $0 + abs(found[$1] - found[$1 + 1]) } / 2000
                }
                let seam = try steps(at: .pi), elsewhere = try steps(at: 1)
                #expect(seam < 2 * elsewhere + 0.01, "radius \(radius): \(seam), elsewhere \(elsewhere)")
            }
        }
    }

    /// As a limb thickens tenfold, in small steps, its strands part little by little: nothing leaps.
    @Test(.enabled(if: hasGPU, noGPU)) func strandsPartGradually() throws {
        let rounds = 60000, spots = 60
        let places = (0..<spots).flatMap { spot -> [SIMD4<Float>] in
            let angle = Float(spot) * 2.399963, along = 40 + Float(spot) * 0.31
            return (0..<rounds).map { place(angle, along, 0.4 * pow(10, Float($0) / Float(rounds))) }
        }
        for aperture in [Float(0), 0.9] {
            let found = try heights(places, aperture: aperture)
            var greatest: Float = 0, sum: Float = 0
            for spot in 0..<spots {
                for round in 1..<rounds {
                    let step = abs(found[spot * rounds + round] - found[spot * rounds + round - 1])
                    greatest = max(greatest, step)
                    sum += step
                }
            }
            // Heights range over about 3. A step is what a stout limb gains in a few frames. Only the nearest
            // strands are looked at, and one that is dropped was still worth 0.03 at most.
            #expect(greatest < 0.05, "\(greatest)")
            #expect(sum / Float(spots * rounds) < 0.0003, "\(sum / Float(spots * rounds))")
        }
    }

    /// Where the pattern lies on a limb does not change when the limb grows longer and thicker.
    @Test(.enabled(if: hasGPU, noGPU)) func skinStaysInPlaceAsLimbsGrow() throws {
        let reader = try SkinReader(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 60), builder = SceneBuilder()
        try reader.renderer.apply(builder.delta(from: organism))
        let trunk = organism.branches[0], length = trunk.length, radius = trunk.radius
        func skin() throws -> SkinReader.Skin {
            let limb = try #require(reader.renderer.store.limbs.first { $0.id == trunk.id })
            let frame = reader.renderer.view(nearPose, simTime: organism.time, x: 0, y: 0, width: 1920, height: 1080).0
            let piece = SurfacePiece(limb: UInt32(limb.index), kind: SurfacePiece.tube, from: 4, to: 12)
            return try reader.read([(limb, piece)], level: 5, rows: 8, frame: frame)[0]
        }
        let before = try skin()
        organism.advance(ticks: 1200)
        try reader.renderer.apply(builder.delta(from: organism))
        let after = try skin()
        let grownTrunk = try #require(organism.branch(id: trunk.id))
        #expect(grownTrunk.length > length && grownTrunk.radius > radius)
        for (a, b) in zip(before.vertices, after.vertices) {
            #expect(abs(a.skin.0 - b.skin.0) < 1e-4 && abs(a.skin.1 - b.skin.1) < 1e-4 && abs(a.skin.2 - b.skin.2) < 1e-3)
        }
    }

    /// Where a limb's own tube comes through its collar, both carry the same pattern.
    @Test(.enabled(if: hasGPU, noGPU)) func collarsContinueTheSkinOfTheirLimb() throws {
        let reader = try SkinReader(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 4, to: 200)
        try reader.renderer.apply(SceneBuilder().delta(from: organism))
        reader.renderer.profile = .exhibition()
        let frame = reader.renderer.view(nearPose, simTime: organism.time, x: 0, y: 0, width: 3840, height: 2160).0
        let collars = try reader.collars(level: 5, rows: 13, frame: frame).filter { $0[13, 0].skin.3 > 0.05 }
        let tubes = try reader.read(collars.map { ($0.limb, SurfacePiece(limb: $0.piece.limb, kind: SurfacePiece.tube, from: 0, to: $0.piece.to)) },
                                    level: 6, rows: 80, frame: frame)
        var close = 0, off = 0
        for (collar, tube) in zip(collars, tubes) {
            for row in 1..<13 {
                for column in 0..<collar.columns {
                    let vertex = collar[row, column], here = tube.vertices.min { simd_distance($0.place, vertex.place) < simd_distance($1.place, vertex.place) }!
                    let radius = here.skin.3
                    guard simd_distance(here.place, vertex.place) < 0.1 * radius else { continue }
                    close += 1
                    let isSame = abs(here.skin.2 - vertex.skin.2) < 0.25 * radius && here.skin.0 * vertex.skin.0 + here.skin.1 * vertex.skin.1 > 0.96
                    if !isSame { off += 1 }
                }
            }
        }
        #expect(close > 300)
        #expect(off < close / 100, "\(off) of \(close)")
    }

    // MARK: Living light

    /// A crest of energy runs from a host into the limbs that rise from it without a leap.
    @Test(.enabled(if: hasGPU, noGPU)) func energyPassesThroughJoints() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 200)
        try renderer.apply(SceneBuilder().delta(from: organism))
        let frame = renderer.view(nearPose, simTime: organism.time, x: 0, y: 0, width: 64, height: 64).0
        let limbs = renderer.store.limbs.filter { $0.record.host != LimbRecord.noLimb }, records = renderer.store.limbs.map(\.record)
        #expect(limbs.count > 50)
        func flows(_ places: [SIMD4<Float>]) throws -> [SIMD2<Float>] {
            try work(out: "Flow flow = flowAt(flows[uint(p.x)], p.y); found = float2(flow.path, flow.power);", for: places, frame: frame, of: renderer)
        }
        let begins = try flows(limbs.map { SIMD4(Float($0.index), $0.root(at: frame).exit * $0.record.spacing, 0, 0) })
        let hosts = try flows(limbs.map { limb in
            SIMD4(Float(limb.record.host), limb.root(at: frame).seat * records[Int(limb.record.host)].spacing, 0, 0)
        })
        var isAlike = true
        for (limb, host) in zip(begins, hosts) { isAlike = isAlike && abs(limb.x - host.x) < 0.02 && abs(limb.y - host.y) < 0.01 }
        #expect(isAlike)

        // And from there it goes on, always outward.
        let trunk = limbs.max { $0.record.length < $1.record.length }!, steps = 500
        let way = try flows((0...steps).map { SIMD4(Float(trunk.index), trunk.record.length * Float($0) / Float(steps), 0, 0) })
        #expect(zip(way, way.dropFirst()).allSatisfy { $0.x <= $1.x })
        // The processor does the same sum.
        let flow = renderer.store.flows(at: frame)[trunk.index]
        for index in [0, 100, 400] {
            let here = flow.at(trunk.record.length * Float(index) / Float(steps))
            #expect(abs(here.path - way[index].x) < 1e-3 && abs(here.power * flow.fade - way[index].y) < 1e-4)
        }
    }

    /// The colours of living light go over into those of the host where a limb begins, as its energy does.
    @Test(.enabled(if: hasGPU, noGPU)) func huesGoOnFromTheHost() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 200)
        try renderer.apply(SceneBuilder().delta(from: organism))
        let frame = renderer.view(nearPose, simTime: organism.time, x: 0, y: 0, width: 64, height: 64).0
        let limbs = renderer.store.limbs.filter { $0.record.host != LimbRecord.noLimb }, records = Dictionary(uniqueKeysWithValues: renderer.store.limbs.map { ($0.index, $0.record) })
        func hues(_ places: [SIMD4<Float>]) throws -> [Float] {
            try work(out: "uint i = uint(p.x); found.x = hueAt(flows[i], p.y, flowAt(flows[i], p.y).path, look);", for: places, frame: frame, of: renderer, look: Palette.livingOpal.look).map(\.x)
        }
        let begins = try hues(limbs.map { SIMD4(Float($0.index), $0.root(at: frame).exit * $0.record.spacing, 0, 0) })
        let hosts = try hues(limbs.map { SIMD4(Float($0.record.host), $0.root(at: frame).seat * records[Int($0.record.host)]!.spacing, 0, 0) })
        let steps = zip(begins, hosts).map { abs($0 - $1) }
        #expect(steps.max()! < 0.01, "\(steps.max()!), \(steps.filter { $0 > 0.05 }.count) of \(steps.count) by more than 0.05")
        // The processor and the shaders agree about who takes after whom.
        let characters = try work(out: "found.x = fractions(scatter(uint(p.x), 61)).x - 0.5f;", for: (0..<64).map { SIMD4(Float($0 * 977), 0, 0, 0) })
        #expect(zip(0..., characters).allSatisfy { abs(LimbFlow.character(of: UInt32($0 * 977)) - $1.x) < 1e-6 })
        // And yet each comes into its own.
        let ends = try hues(limbs.map { SIMD4(Float($0.index), $0.record.length, 0, 0) })
        #expect(zip(begins, ends).filter { abs($0 - $1) > 0.1 }.count > limbs.count / 4)
    }

    /// Limbs swell by up to a twentieth as they breathe, each place in its time. What is dormant is still, and so is a limb where it leaves its host and at its end.
    @Test(.enabled(if: hasGPU, noGPU)) func onlyWhatIsAwakeSwells() throws {
        let organism = grown(seed: 1, to: 600), renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        try renderer.apply(SceneBuilder().delta(from: organism))
        let steps = 16
        var frame = FrameUniforms()
        // From so near that all of it can be seen.
        frame.focalPixels = 1e6
        frame.tick = Int32(organism.tick + 1000)
        let flows = renderer.store.flows(at: frame), limbs = renderer.store.limbs.filter { $0.record.host != LimbRecord.noLimb && $0.record.length > flows[$0.index].exit }
        let places = limbs.flatMap { limb -> [SIMD4<Float>] in
            let exit = flows[limb.index].exit
            return (0...steps).map { SIMD4(Float(limb.index), (exit + (limb.record.length - exit) * Float($0) / Float(steps)), 0, 0) }
        }
        let code = "found.x = swellAt(frame, records[uint(p.x)], flows[uint(p.x)], p.y, look);"
        // Several beats, in steps in which a crest goes less than its own length.
        let frames = (0..<8).flatMap { beat in
            (0..<16).map { part -> FrameUniforms in
                (frame.beat, frame.beatPart) = (Int32(beat), Float(part) / 16)
                return frame
            }
        }
        var most = [Float](repeating: 1, count: places.count), least = most
        for swells in try work(out: code, for: places, frames: frames, of: renderer) {
            for (index, swell) in swells.enumerated() { (most[index], least[index]) = (max(most[index], swell.x), min(least[index], swell.x)) }
        }
        #expect(least.allSatisfy { $0 >= 1 } && most.max()! < 1.05 && most.max()! > 1.03)
        var awake = 0, dormant = 0
        for (index, limb) in limbs.enumerated() {
            let along = most[index * (steps + 1)...index * (steps + 1) + steps]
            #expect(along.first! < 1.0001 && along.last! < 1.0001)
            if flows[limb.index].own == 0 {
                dormant += 1
                #expect(along.allSatisfy { $0 == 1 })
            } else if flows[limb.index].own > 0.5, limb.record.length - flows[limb.index].exit > 8 * limb.record.scale {
                awake += 1
                #expect(along.max()! > 1.01)
            }
        }
        #expect(awake > 4 && dormant > 100)
    }

    /// The girths a frame is drawn with are those at rest times how much each place swells, and those of all other limbs unchanged. So it is
    /// too when the body has outgrown the memory they were in.
    @Test(.enabled(if: hasGPU, noGPU)) func swollenGirthsAreThoseAtRestAndALittleMore() throws {
        let organism = grown(seed: 1, to: 600), device = try #require(MTLCreateSystemDefaultDevice()), renderer = try Renderer(device: device), store = renderer.store
        try renderer.apply(SceneBuilder().delta(from: organism))
        let breathing = try BreathingPass(device: device, library: ShaderLibrary.make(device: device))
        var frame = FrameUniforms()
        // From far off, where a breath has all the room it wants, with an eye for the smallest.
        frame.eyeCell.x = 10_000
        frame.focalPixels = 1e8
        frame.tick = Int32(organism.tick + 1000)
        let look = LookUniforms(LookConfig()), flows = store.flows(at: frame, look: look)
        let flowBuffer = device.makeBuffer(bytes: flows, length: flows.count * MemoryLayout<LimbFlow>.stride)!
        let awake = store.limbs.filter { flows[$0.index].stir > 0 }
        let nodes = awake.flatMap { limb in (0..<(Int(limb.record.nodeCount) + 3)).map { (limb: limb, node: $0) } }
        let places = nodes.map { SIMD4(Float($0.limb.index), (Float($0.node) - 1) * $0.limb.record.spacing, 0, 0) }
        // At the moment at which one of them swells most.
        let frames = (0..<128).map { part -> FrameUniforms in
            (frame.beat, frame.beatPart) = (Int32(part / 16), Float(part % 16) / 16)
            return frame
        }
        let all = try work(out: "found.x = swellAt(frame, records[uint(p.x)], flows[uint(p.x)], p.y, look);", for: places, frames: frames, of: renderer).map { $0.map(\.x) }
        let moment = all.indices.max { all[$0].max()! < all[$1].max()! }!, swells = all[moment]
        frame = frames[moment]
        #expect(awake.count > 4 && awake.count < store.limbs.count && swells.max()! > 1.004)

        for isLarger in [false, true] {
            if isLarger { try store.girths.reserve(store.girths.capacity + 1, staging: store.staging) }
            let bytes = breathing.bytes, commands = renderer.queue.makeCommandBuffer()!
            store.staging.flush(into: commands)
            try breathing.prepare(store, flows: flows)
            #expect(breathing.bytes > bytes && breathing.bytes >= store.girths.buffer.length)
            let swollen = breathing.encode(frame, store: store, flows: flows, flowBuffer: flowBuffer, look: look, into: commands, timer: nil)
            #expect(swollen !== store.girths.buffer)
            let length = store.girths.buffer.length, blit = commands.makeBlitCommandEncoder()!
            let results = [store.girths.buffer, swollen].map { source -> MTLBuffer in
                let copy = device.makeBuffer(length: length, options: .storageModeShared)!
                blit.copy(from: source, sourceOffset: 0, to: copy, destinationOffset: 0, size: min(length, source.length))
                return copy
            }
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            if let error = commands.error { throw error }
            let count = length / MemoryLayout<NodeGirth>.stride
            let girths = results.map { UnsafeBufferPointer(start: $0.contents().bindMemory(to: NodeGirth.self, capacity: count), count: count) }
            var isSwollen = [Bool](repeating: false, count: count), worst: Float = 0
            for (place, swell) in zip(nodes, swells) {
                let slot = Int(place.limb.record.firstNode) + place.node, rest = girths[0][slot], now = girths[1][slot]
                isSwollen[slot] = true
                worst = max(worst, abs(now.before - swell * rest.before) / max(rest.before, 1e-6), abs(now.now - swell * rest.now) / max(rest.now, 1e-6))
            }
            #expect(worst < 1e-5, "\(worst) off")
            let changed = store.limbs.filter { flows[$0.index].stir <= 0 }.flatMap { limb in
                (0..<(Int(limb.record.nodeCount) + 3)).map { Int(limb.record.firstNode) + $0 }
            }.filter { isSwollen[$0] || girths[0][$0].before != girths[1][$0].before || girths[0][$0].now != girths[1][$0].now }
            #expect(changed.isEmpty, "\(changed.count) of limbs that are still")
        }
    }

    /// However deep the breath, it leaves an eye close by three quarters of its room, and one far off notices nothing of that.
    @Test(.enabled(if: hasGPU, noGPU)) func breathsLeaveRoomForTheEye() throws {
        let gaps: [Float] = [-1, 0, 0.01, 0.056, 0.2, 1, 3, 10, 100]
        let more = try work(out: "found.x = roomFor(p.x, p.y);", for: gaps.flatMap { gap in [Float(0), 0.01, 0.3].map { SIMD4($0, gap, 0, 0) } }).map(\.x)
        for (index, gap) in gaps.enumerated() {
            for (place, wanted) in [Float(0), 0.01, 0.3].enumerated() {
                let got = more[3 * index + place]
                #expect(got >= 0 && got <= wanted && got <= 0.2501 * max(gap, 0))
                if gap >= 3 { #expect(got >= 0.95 * wanted) }
            }
        }
    }

    /// When a limb changes to another host its energy goes over from the one to the other, and so does that
    /// of all that grows on it. After that nothing is left of the change, as if the organism had just been loaded.
    @Test(.enabled(if: hasGPU, noGPU)) func energyDoesNotLeapToAnotherHost() throws {
        let store = try NodeStore(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 200), builder = SceneBuilder()
        try store.apply(builder.delta(from: organism))
        func shown(_ store: NodeStore, at tick: Int) -> [BranchID: (path: Float, power: Float, kin: Float, vigor: Float)] {
            var frame = FrameUniforms()
            frame.tick = Int32(tick)
            let flows = store.flows(at: frame)
            return Dictionary(uniqueKeysWithValues: store.limbs.map {
                let flow = flows[$0.index], here = flow.at(flow.exit + 0.5 * $0.record.scale)
                let family = flow.family(flow.exit + 0.5 * $0.record.scale)
                return ($0.id, (here.path, here.power * flow.fade, family.kin, family.vigor))
            })
        }
        func hosts() -> [BranchID: BranchID?] {
            let ids = Dictionary(uniqueKeysWithValues: store.limbs.map { (UInt32($0.index), $0.id) })
            return Dictionary(uniqueKeysWithValues: store.limbs.map { ($0.id, ids[$0.record.host]) })
        }
        var changes = 0
        for _ in 0..<1500 {
            let tick = organism.tick, before = shown(store, at: tick), old = hosts()
            organism.advance(ticks: 1)
            try store.apply(builder.delta(from: organism))
            let now = shown(store, at: tick)
            for (id, host) in hosts() where old[id].map({ $0 != host }) ?? false {
                changes += 1
                #expect(abs(now[id]!.path - before[id]!.path) < 1e-2 && abs(now[id]!.power - before[id]!.power) < 1e-3)
                #expect(abs(now[id]!.kin - before[id]!.kin) < 1e-3 && abs(now[id]!.vigor - before[id]!.vigor) < 1e-3)
            }
        }
        #expect(changes > 10)

        let later = organism.tick + 40, fresh = try NodeStore(device: #require(MTLCreateSystemDefaultDevice()))
        try fresh.apply(SceneBuilder().delta(from: organism))
        let settled = shown(store, at: later), loaded = shown(fresh, at: later)
        // Life is told in steps, so power is only nearly the same, see `NodeStore.Settled.agrees`.
        #expect(settled.allSatisfy { abs($0.value.path - loaded[$0.key]!.path) < 0.01 && abs($0.value.power - loaded[$0.key]!.power) < 0.25 && abs($0.value.kin - loaded[$0.key]!.kin) < 1e-3 })
    }

    /// From too far off for single strands skin is as dark, and shows as much of its inside, as its strands and gaps do on average from close by.
    /// Or it would turn pale as one leaves it.
    @Test(.enabled(if: hasGPU, noGPU)) func skinIsTheSameMatterFromAfar() throws {
        for radius in [Float(0.1), 0.3, 1, 3] {
            let places = (0..<20_000).map { SIMD4(2 * Float.pi * (Float($0) * 0.618_034).truncatingRemainder(dividingBy: 1), 0.003 * radius * Float($0), radius, 0) }
            for aperture in [Float(0), 0.5, 1] {
                func mean(_ reach: String) throws -> SIMD2<Float> {
                    let code = """
                        Weave w = weave({ float2(cos(p.x), sin(p.x)), p.y, p.z }, { \(reach), \(reach) }, float2(0), \(aperture), 12345, look);
                        found = { mix(look.gapOpenness, 1.0f, smoothstep(-0.25f, 0.5f, w.height + w.lift)) * mix(0.55f, 1.0f, w.round), w.inside };
                        """
                    return try work(out: code, for: places).reduce(.zero, +) / Float(places.count)
                }
                let near = try mean("1e-6f"), far = try mean("100.0f")
                #expect(abs(near.x - far.x) < 0.08 && abs(near.y - far.y) < 0.1, "\(radius) at \(aperture): \(near) from near, \(far) from afar")
            }
        }
    }

    /// However near one comes, there is something to be made out: on limbs of any girth, from where strands can just be told apart to where a
    /// single one is wider than the picture, neighbouring places differ in light.
    @Test(.enabled(if: hasGPU, noGPU)) func detailNeverRunsOutOnApproach() throws {
        var random = SeededNumbers(7)
        // Windows of 16 × 16 places, each 4 pixels from the next, all over limbs of several girths.
        let windows = (0..<96).map { index in SIMD4(Float.random(in: 0..<2 * .pi, using: &random), Float.random(in: 5..<60, using: &random), [Float(0.4), 1.5, 5][index % 3], 0) }
        var found: [Float] = []
        for step in 0..<9 {
            // Pixels to the width of a strand: 8, and then twice as many each time.
            let pixels = 8 * exp2(Float(step)), code = """
                float width = 2 * M_PI_F * p.z / (2 * weaveLevel(p.z, look).strands), pixel = width / \(pixels)f;
                float sum = 0, squares = 0;
                for (int y = 0; y < 16; y++) for (int x = 0; x < 16; x++) {
                    float angle = p.x + 4 * x * pixel / p.z;
                    Weave w = weave({ float2(cos(angle), sin(angle)), p.y + 4 * y * pixel, p.z }, { pixel / p.z, pixel }, float2(0), 0.3f, 12345, look);
                    float open = mix(look.gapOpenness, 1.0f, smoothstep(-0.25f, 0.5f, w.height + w.lift)) * mix(0.55f, 1.0f, w.round);
                    // With the light from one side, as it is for the most part.
                    float light = open * saturate(0.6f - 0.25f * w.slope - 0.15f * w.climb) + 0.3f * w.glint;
                    (sum += light, squares += light * light);
                }
                float mean = sum / 256;
                found = { sqrt(max(squares / 256 - mean * mean, 0.0f)) / mean, 0 };
                """
            let contrasts = try work(out: code, for: windows).map(\.x).sorted()
            // Of ten windows nine have more than this.
            found.append(contrasts[contrasts.count / 10])
        }
        #expect(found.allSatisfy { $0 > 0.06 }, "\(found)")
    }

    /// Nets between strands close around the limb: just before and just behind the line where the angle begins anew they are the same.
    @Test(.enabled(if: hasGPU, noGPU)) func netsCloseAroundTheLimb() throws {
        let lines = 1024
        // How fine a pixel is decides how many of the nets there are.
        var kinds: [(strands: Float, print: Float)] = [], places: [SIMD4<Float>] = []
        for strands in [Float(5), 8, 13, 21, 32, 64, 128, 208] {
            for print in [Float(0.05), 0.01, 0.001] {
                kinds.append((strands, print))
                for line in 0..<lines {
                    for side in [Float(-0.5), 0.5] { places.append(SIMD4(side, Float(line) * 0.037, strands, print)) }
                }
            }
        }
        for wanted in ["float2(net.firm, net.open)", "net.rise", "float2(net.shade, net.down)"] {
            let found = try work(out: "Depths net = depthsAt(p.x * p.z, p.y, float2(0.2f, 0.1f), p.z, p.w, 77); found = \(wanted);", for: places)
            for (index, kind) in kinds.enumerated() {
                var torn = 0
                for line in 0..<lines {
                    let at = 2 * (index * lines + line), step = simd_abs(found[at] - found[at + 1])
                    if step.max() > 0.05 { torn += 1 }
                }
                #expect(torn <= lines / 100, "\(kind), \(wanted): \(torn) of \(lines) places on the line are torn")
            }
        }
    }

    /// Where a strand ends the next thing begins: from however near one looks, no strip lies beside it that has nothing on it.
    @Test(.enabled(if: hasGPU, noGPU)) func nothingIsBlankBesideStrands() throws {
        var random = SeededNumbers(10)
        let across = 1024, lines = 48
        for pixels in [Float(120), 300, 600, 1200, 2400] {
            var widest: [Int] = []
            for radius in [Float(0.4), 1.5, 5] {
                let starts = (0..<lines).map { _ in (Float.random(in: 0..<6, using: &random), Float.random(in: 5..<60, using: &random)) }
                let places = starts.flatMap { start in (0..<across).map { SIMD4(start.0, start.1, radius, Float($0)) } }
                // The light there, and 1 where what is higher than all else is no strand's back: there it is the edge of one, or what lies below.
                let seen = try work(out: """
                    float width = 2 * M_PI_F * p.z / (2 * weaveLevel(p.z, look).strands), pixel = width / \(pixels)f, angle = p.x + p.w * pixel / p.z;
                    Weave w = weave({ float2(cos(angle), sin(angle)), p.y, p.z }, { pixel / p.z, pixel }, float2(0), 0.0f, 12345, look);
                    float open = mix(look.gapOpenness, 1.0f, smoothstep(-0.25f, 0.5f, w.height + w.lift)) * mix(0.55f, 1.0f, w.round);
                    found = float2(open * saturate(0.6f - 0.25f * w.slope - 0.15f * w.climb) + 0.3f * w.glint + 0.2f * w.inside + 0.1f * w.floor, w.lift < -0.35f);
                    """, for: places)
                for line in 0..<lines {
                    // How many pixels in a row there lie within a hundredth of the first of them.
                    var run = 0, longest = 0, first: Float = 0
                    for place in seen[line * across..<(line + 1) * across] {
                        if place.y > 0, run > 0, abs(place.x - first) < 0.01 { run += 1 } else { (run, first) = (place.y > 0 ? 1 : 0, place.x) }
                        longest = max(longest, run)
                    }
                    widest.append(longest)
                }
            }
            // The finest net has 51 cells to a strand, and some are a little wider than others. From farther off a line of 12 pixels is no strip.
            #expect(widest.max()! <= max(12, Int(pixels / 45)), "\(pixels) pixels to a strand: \(widest.max()!) of them blank side by side")
        }
    }

    /// What is finer comes in gradually on the way: as a pixel grows smaller by a hundredth at a time, hardly any place leaps (less than one in a hundred),
    /// wherever a level begins, until the finest net is there as a whole.
    @Test(.enabled(if: hasGPU, noGPU)) func detailComesInGradually() throws {
        var random = SeededNumbers(8)
        let places = (0..<4096).map { index in SIMD4(Float.random(in: 0..<2 * .pi, using: &random), Float.random(in: 5..<60, using: &random), [Float(0.4), 1.5, 5][index % 3], 0) }
        let steps = 600, group = 60
        // Pixels to the width of a strand: from 5 to nearly 2000.
        var last: [Float] = [], greatest: Float = 0, at = 0
        for first in stride(from: 0, to: steps, by: group) {
            let all = try work(out: """
                float width = 2 * M_PI_F * p.z / (2 * weaveLevel(p.z, look).strands), pixel = width / (5 * pow(1.01f, p.w));
                Weave w = weave({ float2(cos(p.x), sin(p.x)), p.y, p.z }, { pixel / p.z, pixel }, float2(0), 0.3f, 12345, look);
                float open = mix(look.gapOpenness, 1.0f, smoothstep(-0.25f, 0.5f, w.height + w.lift)) * mix(0.55f, 1.0f, w.round);
                found.x = open * saturate(0.6f - 0.25f * w.slope - 0.15f * w.climb) + 0.3f * w.glint;
                """, for: (0..<group).flatMap { step in places.map { SIMD4($0.x, $0.y, $0.z, Float(first + step)) } }).map(\.x)
            for step in 0..<group {
                let now = Array(all[step * places.count..<(step + 1) * places.count])
                if !last.isEmpty {
                    let change = Float(zip(last, now).filter { abs($0 - $1) > 0.05 }.count) / Float(places.count)
                    if change > greatest { (greatest, at) = (change, first + step) }
                }
                last = now
            }
        }
        #expect(greatest < 0.01, "\(greatest) of all places leap at step \(at)")
    }

    /// However far crests have to go to be where another host has them, no light races along the limb or flashes, and none goes out either.
    @Test(.enabled(if: hasGPU, noGPU)) func crestsDoNotRaceToAnotherHost() throws {
        let steps = 600, beats = 40
        for distance in [Float(0.3), 1, 2, 5, 34] {
            let old = LimbFlow(start: 60, exit: 1, ahead: 2, power: 1, own: 0.8, reach: 6, settling: 8)
            var new = old
            (new.ahead, new.power, new.settling) = (old.ahead - distance, 0.3, 4 * abs(old.ahead - distance))
            #expect(new.following(old, 1) == new)
            #expect(new.following(old, 0).at(2) == old.at(2))
            let places = (0..<beats).flatMap { beat in
                (0...steps).map { step -> SIMD4<Float> in
                    let t = Float(step) / Float(steps)
                    // Crests go on meanwhile, at their usual pace: 3 seconds of the 28 between two of them.
                    return SIMD4(new.following(old, t).past, Float(beat) / Float(beats) * 8 + t * 3 / 28, new.following(old, t).at(2).power, 0)
                }
            }
            func light(_ past: String) throws -> [Float] {
                try work(out: """
                    LimbFlow limb = {};
                    (limb.start = 60, limb.exit = 1, limb.ahead = \(new.ahead)f, limb.aheadBefore = 2, limb.settling = mix(\(new.settling)f, 8.0f, p.x), limb.past = \(past));
                    {
                        struct { int beat; float beatPart; } frame = { int(p.y), fract(p.y) };
                        found.x = onBothWays(crestAt, limb, 2, 0) * p.z;
                    }
                    """, for: places).map(\.x)
            }
            let shown = try light("p.x"), now = try light("0"), before = try light("1")
            // Two seconds' worth of change is what a crest makes that passes by at its usual pace.
            var fastest: Float = 0
            for beat in 0..<beats {
                for step in 1...steps { fastest = max(fastest, abs(shown[beat * (steps + 1) + step] - shown[beat * (steps + 1) + step - 1])) }
            }
            #expect(fastest * Float(steps) / 3 < 1.5, "\(distance): \(fastest * Float(steps) / 3) per second")
            #expect(shown.indices.allSatisfy { shown[$0] > min(now[$0], before[$0]) - 1e-4 })
        }
    }

    /// Crests glide along the body and through time, also from one beat to the next.
    @Test(.enabled(if: hasGPU, noGPU)) func crestsDoNotLeap() throws {
        let code = "found.x = crestAt(p.x, as_type<int>(0x7ffffff0u + uint(p.y)), fract(p.y), look);"
        let steps = 20_000
        let along = try work(out: code, for: (0..<steps).map { SIMD4(Float($0) * 0.02, 17.3, 0, 0) }).map(\.x)
        let later = try work(out: code, for: (0..<steps).map { SIMD4(83, Float($0) * 0.001, 0, 0) }).map(\.x)
        for crests in [along, later] {
            #expect(zip(crests, crests.dropFirst()).allSatisfy { abs($0 - $1) < 0.05 })
            // Most of the body is dark at any time, and yet some light goes by.
            #expect(crests.max()! > 0.3)
            #expect(crests.filter { $0 > 0.15 }.count < steps / 8)
        }
    }

    /// All of the body breathes, so slowly that at first one is not sure of it: a limb takes ten seconds and more to swell, never leaps, and comes to
    /// rest between two breaths. A wave of light wells up as each begins.
    @Test(.enabled(if: hasGPU, noGPU)) func breathsAreSlowAndWhole() throws {
        let steps = 20_000, look = LookConfig(), perSecond = Float(look.glow.crestSpeed / look.glow.crestSpacing)
        // In beats, 40 of them.
        let step: Float = 0.002
        let places = (0..<steps).map { SIMD4(83, Float($0) * step, 0, 0) }
        let found = try work(out: "found = float2(breathAt(p.x, int(p.y), fract(p.y), look), lightAt(p.x, int(p.y), fract(p.y), look).y);", for: places)
        let breaths = found.map(\.x), waves = found.map(\.y)
        #expect(breaths.allSatisfy { (0...1).contains($0) } && waves.allSatisfy { (0...1).contains($0) })
        let fastest = zip(breaths, breaths.dropFirst()).map { abs($0 - $1) }.max()! / step * perSecond
        #expect(fastest < 0.15, "\(fastest) of a full breath per second")
        #expect(zip(waves, waves.dropFirst()).allSatisfy { abs($0 - $1) / step * perSecond < 0.16 })
        // Each beat has its whole breath and its light, none weaker than half and two fifths.
        for beat in 0..<39 {
            let some = beat * 500..<(beat + 1) * 500
            #expect(breaths[some].min()! < 0.02 && breaths[some].max()! > 0.45 && waves[some].min()! < 0.02 && waves[some].max()! > 0.3)
        }
    }

    /// Crests run outward everywhere, however far apart a look wants them, and whatever speed it asks for.
    @Test(.enabled(if: hasGPU, noGPU)) func crestsAlwaysRunOutward() throws {
        for spacing in [Float(1), 42, 200, 2000] {
            var look = LookConfig()
            look.glow.crestSpacing = spacing
            let phase = try work(out: "found.x = crestPhase(p.x, 0, look);", for: (0..<20_000).map { SIMD4(Float($0) * 0.02, 0, 0, 0) }, look: look).map(\.x)
            #expect(zip(phase, phase.dropFirst()).allSatisfy { $0 >= $1 })
        }
        var look = LookConfig()
        for (speed, spacing) in [(Float(1e20), Float(0)), (.greatestFiniteMagnitude, -1), (-5, 42), (.nan, .infinity), (1.5, 42)] {
            (look.glow.crestSpeed, look.glow.crestSpacing) = (speed, spacing)
            for time in [0, 12.3, 1e9] {
                let (beat, part) = Renderer.beat(at: time, look)
                #expect((0...1).contains(part) && (time > 0 || beat == 0))
            }
        }
    }

    /// A light that comes from nowhere is no light.
    @Test func thereIsAlwaysAKeyLight() {
        let usual = SIMD3<Float>(Renderer.usualLight)
        for wrong in [SIMD3<Double>.zero, SIMD3(.nan, 1, 0), SIMD3(0, .infinity, 0)] { #expect(Renderer.direction(wrong) == usual) }
        for right in [SIMD3(0, 5, 0), SIMD3(0, 1e200, 0), SIMD3(0, 1e-200, 0)] { #expect(Renderer.direction(right) == SIMD3(0, 1, 0)) }
    }

    /// One looks through the leaves of a sheet at once, and as the eye moves aside they pass by each other, each by as much as it lies deep.
    @Test(.enabled(if: hasGPU, noGPU)) func leavesPassByEachOther() throws {
        // An eye 10 above the sheet, which moves aside: where on each leaf the place 0 of the sheet is seen.
        let steps = (0..<40).map { Float($0) * 0.1 }, heights: [Float] = [1, -1.618]
        let seen = try heights.map { height in
            try work(out: "found.x = toLeaf(normalize(float3(-p.x, 0, -10)), float3(0, 0, 1), p.y).x;", for: steps.map { SIMD4($0, height, 0, 0) }).map(\.x)
        }
        for (height, places) in zip(heights, seen) {
            #expect(zip(steps, places).allSatisfy { abs($1 - $0 / 10 * height) < 1e-4 })
        }
        // The sides of a sheet stay what they are when one goes around it, and along it nothing is endlessly far.
        let turned = try work(out: "float3 to = toLeaf(normalize(float3(-p.x, 0, 10)), float3(0, 0, 1), 1); found = float2(to.z, isBefore(to, normalize(float3(-p.x, 0, 10))));", for: steps.map { SIMD4($0, 0, 0, 0) })
        #expect(turned.allSatisfy { abs($0.x - 1) < 1e-4 && $0.y == 0 })
        // The leaf above the sheet comes before it for an eye above, and that below comes after it.
        let order = try work(out: "float3 forward = normalize(float3(-p.x, 0, -10)); found = float2(isBefore(toLeaf(forward, float3(0, 0, 1), 1), forward), isBefore(toLeaf(forward, float3(0, 0, 1), -1), forward));", for: steps.map { SIMD4($0, 0, 0, 0) })
        #expect(order.allSatisfy { $0 == SIMD2(1, 0) })
        let grazing = try work(out: "found.x = length(toLeaf(normalize(float3(1, 0, p.x)), float3(0, 0, 1), 1));", for: [-0.1, -1e-6, 0, 1e-6, 0.1].map { SIMD4($0, 0, 0, 0) })
        #expect(grazing.allSatisfy { $0.x < 3.1 })
    }

    /// In a picture: through one side of a fan as through the other one sees leaves that are not there without depth, and nothing breaks.
    @Test(.enabled(if: hasGPU, noGPU)) func leavesAreSeenFromBothSides() throws {
        let organism = grown(seed: 1, to: 500), renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        try renderer.apply(SceneBuilder().delta(from: organism))
        (renderer.profile.width, renderer.profile.height) = (320, 180)
        var clear = 0
        for fan in organism.fans.filter({ $0.place == .side }).sorted(by: { $0.reach(at: 0.5) > $1.reach(at: 0.5) }).prefix(8) {
            let limb = organism.branch(id: fan.branch)!, middle = fan.point(along: 0.5, out: 0.6, on: limb), size = fan.reach(at: 0.5)
            let normal = simd_normalize(simd_cross(fan.point(along: 0.6, out: 0.6, on: limb) - middle, fan.point(along: 0.5, out: 0.8, on: limb) - middle))
            let up = simd_normalize(fan.point(along: 0.5, out: 0.9, on: limb) - middle)
            let changed = try [1.0, -1].map { side -> Double in
                let pose = CameraPose(position: middle + side * 1.2 * size * normal, forward: -side * normal, up: up, fovY: 0.6, focusDistance: 1.2 * size, aperture: 0)
                let depths: [Float] = [0, 1]
                let pictures = try depths.map { depth -> [UInt8] in
                    renderer.look.sheets.leafDepth = depth
                    let image = try Offscreen.render(renderer, pose: pose, light: noon, simTime: organism.time)
                    return [UInt8](image.dataProvider!.data! as Data)
                }
                return Double(zip(pictures[0], pictures[1]).filter { abs(Int($0) - Int($1)) > 6 }.count) / Double(pictures[0].count)
            }
            // Of some fans one side is hidden by other tissue.
            if changed.min()! > 0.05 { clear += 1 }
        }
        #expect(clear >= 4, "only \(clear) of 8 fans have leaves on both sides")
    }

    /// What is near hides what is far, and not the other way round; and together they let through what is left by the one of what the other leaves.
    @Test(.enabled(if: hasGPU, noGPU)) func nearVeilsHideFarOnes() throws {
        let code = "Veil a = { float3(p.x), float3(p.y) }, b = { float3(p.z), float3(p.w) }; Veil both = over(a, b); found = float2(both.light.x, both.kept.x);"
        let found = try work(out: code, for: [SIMD4(0.7, 1, 5, 0.5), SIMD4(0, 0, 0.3, 0.4), SIMD4(0.2, 0.5, 0.4, 0.5)])
        for (sum, should) in zip(found, [SIMD2<Float>(0.7, 1), SIMD2(0.3, 0.4), SIMD2(0.4, 0.75)]) { #expect(simd_distance(sum, should) < 1e-5) }
    }

    /// Pores come in groups: in some regions of an old limb stand many together, and in others few.
    @Test(.enabled(if: hasGPU, noGPU)) func poresComeInGroups() throws {
        // Regions of four pores by four, and in each the share of its places that lie in an open pore.
        func regions(_ look: LookConfig) throws -> [Float] {
            var spots: [SIMD4<Float>] = []
            for region in 0..<64 {
                for place in 0..<256 { spots.append(SIMD4((Float(region % 4) + (Float(place % 16) + 0.5) / 16) / 4, 4 * (Float(region / 4) + (Float(place / 16) + 0.5) / 16), 0, 0)) }
            }
            let found = try work(out: "Pores pores = poresAt(p.x, p.y, 1, look.poreCount, 8, 0.9f, 7, look); found = float2(pores.hollow > 0.5f && pores.ember == 0, 0);", for: spots, look: look)
            return (0..<64).map { region in found[(256 * region)..<(256 * region + 256)].reduce(0) { $0 + $1.x } / 256 }
        }
        let shares = try regions(LookConfig()).sorted()
        #expect(shares[6] < 0.4 * shares[57] && shares[57] > 0.15, "\(shares)")
    }

    /// The light of a growing tip belongs to the tip: a fifth of the way down its limb next to nothing is left of it, however short the limb is.
    @Test(.enabled(if: hasGPU, noGPU)) func tipsDoNotLightTheirWholeLimb() throws {
        let tips: [Float] = [0.3, 1, 3, 12, 40]
        let found = try work(out: "found = float2(tipLight(p.x, p.x, 1, look), tipLight(p.x, 0.8f * p.x, 1, look));", for: tips.map { SIMD4($0, 0, 0, 0) })
        for (tip, light) in zip(tips, found) { #expect(light.x > 0.9 && light.y < 0.12 * light.x, "a limb of \(tip): \(light)") }
    }

    /// The organism takes stock in steps. What is shown goes over from one to the next without a leap.
    @Test func livingLightDoesNotLeap() throws {
        let organism = grown(seed: 1, to: 200), builder = SceneBuilder()
        var known: [BranchID: LimbRecord] = [:]
        for limb in builder.delta(from: organism).limbs { known[limb.id] = limb.record }
        func glow(_ record: LimbRecord, at tick: Int32) -> Float {
            record.lifeBefore.mixed(with: record.life, min(Float(tick - record.lifeTick) / record.lifeTicks, 1)).glow
        }
        var changes = 0
        for _ in 0..<40 {
            organism.advance(ticks: 5)
            for limb in builder.delta(from: organism).limbs {
                if let old = known[limb.id] {
                    #expect(abs(glow(old, at: limb.record.lifeTick) - glow(limb.record, at: limb.record.lifeTick)) < 1e-3)
                    if old.life != limb.record.life { changes += 1 }
                }
                known[limb.id] = limb.record
            }
        }
        #expect(changes > 100)
    }
}
