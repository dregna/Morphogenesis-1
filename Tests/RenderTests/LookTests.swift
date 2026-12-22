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
        let organism = grown(seed: 1, to: 60)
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
    /// `frame`, and `records` if there is a renderer that has some.
    private func work(out code: String, for inputs: [SIMD4<Float>], frame: FrameUniforms = FrameUniforms(), of renderer: Renderer? = nil) throws
        -> [SIMD2<Float>] {
        let device = try renderer?.device ?? #require(MTLCreateSystemDefaultDevice())
        let library = try ShaderLibrary.make(device: device, appending: """

            kernel void workOut(uint id [[thread_position_in_grid]], const device float4 *inputs [[buffer(0)]],
                                constant LookUniforms &look [[buffer(1)]], device float2 *result [[buffer(2)]],
                                constant FrameUniforms &frame [[buffer(3)]], const device LimbRecord *records [[buffer(4)]]) {
                float4 p = inputs[id];
                float2 found;
                \(code)
                result[id] = found;
            }
            """)
        let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "workOut")!)
        var look = LookUniforms(LookConfig()), frame = frame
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
        encoder.dispatchThreads(MTLSize(width: inputs.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return Array(UnsafeBufferPointer(start: output.contents().bindMemory(to: SIMD2<Float>.self, capacity: inputs.count), count: inputs.count))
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
            // Heights range over about 3. A step is what a stout limb gains in a few frames. Even the edge of a
            // pore takes several to pass over a place, while what leaps does so at any step.
            #expect(greatest < 0.25, "\(greatest)")
            #expect(sum / Float(spots * rounds) < 0.0007, "\(sum / Float(spots * rounds))")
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
            try work(out: "Flow flow = flowAt(records, uint(p.x), p.y, frame); found = float2(flow.path, flow.power);", for: places, frame: frame, of: renderer)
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
