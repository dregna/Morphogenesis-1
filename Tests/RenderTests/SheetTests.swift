import Metal
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// Lets the GPU work out sheets and strands just as for a picture, and reads them back.
final class SheetReader {
    /// `spot` is across and out, and in z the index of the sheet. Tells where the tissue is at rest, and how far above the skin.
    static let kernel = """

        kernel void readRest(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                             const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                             const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                             const device float4 *spots [[buffer(5)]], const device SheetRecord *sheets [[buffer(7)]], device float4 *result [[buffer(9)]]) {
            Limbs limbs = { records, shapes, girths, origins, frame };
            float4 spot = spots[id];
            RestPoint p = restAt(limbs, sheetAt(sheets[uint(spot.z)], frame), spot.x, spot.y);
            result[id] = float4(p.place, p.skin);
        }

        /// The axis of a limb and its girth as drawn. `spot` has the index of the limb and how far that is behind its tip.
        kernel void readLimb(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                             const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                             const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                             const device float4 *spots [[buffer(5)]], device float4 *result [[buffer(9)]]) {
            Limbs limbs = { records, shapes, girths, origins, frame };
            Limb limb = limbAt(limbs, uint(spots[id].x));
            Station here = station(limbs, limb, limb.tip - spots[id].y / limb.record.spacing);
            result[id] = float4(here.place, here.radius);
        }

        /// The hue there, and in y and z those of its two limbs at that height.
        kernel void readHue(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                            const device float4 *spots [[buffer(5)]], const device SheetRecord *sheets [[buffer(7)]], device float4 *result [[buffer(9)]],
                            constant LookUniforms &look [[buffer(10)]], const device LimbFlow *flows [[buffer(11)]]) {
            float4 spot = spots[id];
            Sheet sheet = sheetAt(sheets[uint(spot.z)], frame);
            LimbFlow a = flows[sheet.record.limbA], b = flows[sheet.record.limbB];
            float onA = sheet.record.startA + spot.y, onB = sheet.record.startB + spot.y;
            RestPoint rest = {};
            // Which limb a corner counts to, as where the sheet is worked out.
            rest.isB = spot.x > 0.5f;
            rest.arc = rest.isB ? onB : onA;
            result[id] = float4(sheetHue(sheet, rest, spot.x, spot.y, flows, look), hueAt(a, onA, flowAt(a, onA).path, look), hueAt(b, onB, flowAt(b, onB).path, look), 0);
        }

        /// How far out the margin is there, and in y how far apart the ribs of the fan are on average.
        kernel void readEdge(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                             const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                             const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                             const device float4 *spots [[buffer(5)]], const device SheetRecord *sheets [[buffer(7)]], device float4 *result [[buffer(9)]],
                             constant LookUniforms &look [[buffer(10)]], const device SheetPosts *posts [[buffer(12)]]) {
            Limbs limbs = { records, shapes, girths, origins, frame };
            float4 spot = spots[id];
            uint index = uint(spot.z);
            float gap = 0;
            for (int k = 0; k < ribCount - 1; k++) gap += posts[index].widths[k] / (ribCount - 1);
            result[id] = float4(edgeAt(limbs, sheetAt(sheets[index], frame, posts + index), spot.x, look), gap, 0, 0);
        }
        """

    let renderer: Renderer
    private let rest: MTLComputePipelineState, limb: MTLComputePipelineState, hue: MTLComputePipelineState, edge: MTLComputePipelineState, pipelines: SheetPipelines

    init(device: MTLDevice) throws {
        renderer = try Renderer(device: device)
        let library = try ShaderLibrary.make(device: device, appending: Self.kernel)
        rest = try device.makeComputePipelineState(function: library.makeFunction(name: "readRest")!)
        limb = try device.makeComputePipelineState(function: library.makeFunction(name: "readLimb")!)
        hue = try device.makeComputePipelineState(function: library.makeFunction(name: "readHue")!)
        edge = try device.makeComputePipelineState(function: library.makeFunction(name: "readEdge")!)
        pipelines = try SheetPipelines(device: device, library: library)
    }

    /// Seen from the middle of the world, long after all changes are over.
    var frame: FrameUniforms {
        var frame = FrameUniforms()
        frame.forward = SIMD4(0, 0, -1, 0)
        frame.right = SIMD4(1, 0, 0, 0)
        frame.up = SIMD4(0, 1, 0, 0)
        frame.focusDistance = 1
        frame.timeStep = 0.1
        frame.tick = Int32(tick + 1000)
        return frame
    }
    var tick = 0

    func take(_ organism: Organism) throws {
        tick = organism.tick
        try renderer.apply(SceneBuilder().delta(from: organism))
    }

    private func work<Result>(_ count: Int, _ type: Result.Type, _ encode: (MTLComputeCommandEncoder, MTLBuffer) -> Void) throws -> [Result] {
        let commands = renderer.queue.makeCommandBuffer()!, stride = MemoryLayout<Result>.stride
        renderer.store.staging.flush(into: commands)
        let output = renderer.device.makeBuffer(length: max(count, 1) * stride, options: .storageModeShared)!
        let encoder = commands.makeComputeCommandEncoder()!
        var frame = frame
        encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in renderer.limbBuffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
        encoder.setBuffer(renderer.sheetStore.records.buffer, offset: 0, index: 7)
        encoder.setBuffer(output, offset: 0, index: 9)
        encode(encoder, output)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return Array(UnsafeBufferPointer(start: output.contents().bindMemory(to: Result.self, capacity: count), count: count))
    }

    /// `girths` are those that `Renderer.swollen` gives, or else those at rest.
    func places(_ spots: [SIMD4<Float>], girths: MTLBuffer? = nil) throws -> [SIMD4<Float>] {
        let input = renderer.device.makeBuffer(bytes: spots, length: spots.count * 16)!
        return try work(spots.count, SIMD4<Float>.self) { encoder, _ in
            encoder.setBuffer(input, offset: 0, index: 5)
            if let girths { encoder.setBuffer(girths, offset: 0, index: 3) }
            encoder.setComputePipelineState(rest)
            encoder.dispatchThreads(MTLSize(width: spots.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        }
    }

    /// As the kernel `readLimb` tells them.
    func limbs(_ spots: [SIMD4<Float>]) throws -> [SIMD4<Float>] {
        let input = renderer.device.makeBuffer(bytes: spots, length: spots.count * 16)!
        return try work(spots.count, SIMD4<Float>.self) { encoder, _ in
            encoder.setBuffer(input, offset: 0, index: 5)
            encoder.setComputePipelineState(limb)
            encoder.dispatchThreads(MTLSize(width: spots.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        }
    }

    /// As the kernel `readHue` tells them, in the colours of Living Opal.
    func hues(_ spots: [SIMD4<Float>]) throws -> [SIMD4<Float>] {
        let device = renderer.device, input = device.makeBuffer(bytes: spots, length: spots.count * 16)!, flows = renderer.store.flows(at: frame)
        let flowBuffer = device.makeBuffer(bytes: flows, length: flows.count * MemoryLayout<LimbFlow>.stride)!
        return try work(spots.count, SIMD4<Float>.self) { encoder, _ in
            var look = LookUniforms(Palette.livingOpal.look)
            encoder.setBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 10)
            encoder.setBuffer(input, offset: 0, index: 5)
            encoder.setBuffer(flowBuffer, offset: 0, index: 11)
            encoder.setComputePipelineState(hue)
            encoder.dispatchThreads(MTLSize(width: spots.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        }
    }

    /// As the kernel `readEdge` tells them, in a body without energy.
    func edges(_ spots: [SIMD4<Float>]) throws -> [SIMD4<Float>] {
        let store = renderer.sheetStore, device = renderer.device
        let all = store.sheets.map { SheetItem(sheet: UInt32($0.index)) }, flows = [LimbFlow](repeating: LimbFlow(), count: renderer.store.indexCount)
        let sheets = device.makeBuffer(bytes: all, length: all.count * MemoryLayout<SheetItem>.stride)!
        let posts = device.makeBuffer(length: store.usedIndices * MemoryLayout<SheetPosts>.stride)!
        let flowBuffer = device.makeBuffer(bytes: flows, length: flows.count * MemoryLayout<LimbFlow>.stride)!
        let input = device.makeBuffer(bytes: spots, length: spots.count * 16)!
        return try work(spots.count, SIMD4<Float>.self) { encoder, _ in
            var look = LookUniforms(LookConfig())
            encoder.setBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 10)
            encoder.setBuffer(flowBuffer, offset: 0, index: 11)
            encoder.setBuffer(posts, offset: 0, index: 12)
            let group = MTLSize(width: 32, height: 1, depth: 1)
            encoder.setBuffer(sheets, offset: 0, index: 5)
            encoder.setComputePipelineState(pipelines.posts)
            encoder.dispatchThreads(MTLSize(width: all.count, height: 1, depth: 1), threadsPerThreadgroup: group)
            encoder.setBuffer(input, offset: 0, index: 5)
            encoder.setComputePipelineState(edge)
            encoder.dispatchThreads(MTLSize(width: spots.count, height: 1, depth: 1), threadsPerThreadgroup: group)
        }
    }

    /// For each item the places on its axis. With `ownFlows` the energy is that of the organism, or else the same everywhere.
    /// `records` are sheets to take in place of those of the organism, by their indices.
    func strands(_ items: [StrandItem], points: Int = 32, power: Float = 0, beatPart: Float = 0, look config: LookConfig = LookConfig(), ownFlows: Bool = false,
                 records: [SheetRecord]? = nil) throws -> [ArraySlice<StrandPoint>] {
        let store = renderer.sheetStore, device = renderer.device
        let all = store.sheets.map { SheetItem(sheet: UInt32($0.index)) }
        let sheets = device.makeBuffer(bytes: all, length: all.count * MemoryLayout<SheetItem>.stride)!
        let input = device.makeBuffer(bytes: items, length: items.count * MemoryLayout<StrandItem>.stride)!
        let posts = device.makeBuffer(length: store.usedIndices * MemoryLayout<SheetPosts>.stride)!
        let flows = ownFlows ? renderer.store.flows(at: frame) : [LimbFlow](repeating: LimbFlow(start: 0, exit: 0, ahead: 0, power: power, own: power, reach: 1, fade: 1), count: renderer.store.indexCount)
        let flowBuffer = device.makeBuffer(bytes: flows, length: flows.count * MemoryLayout<LimbFlow>.stride)!
        let others = records.map { device.makeBuffer(bytes: $0, length: $0.count * MemoryLayout<SheetRecord>.stride)! }
        let found = try work(items.count * (points + 1), StrandPoint.self) { encoder, _ in
            if let others { encoder.setBuffer(others, offset: 0, index: 7) }
            var frame = frame
            frame.beatPart = beatPart
            encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            var grid = StrandGrid(points: UInt32(points), sides: 4, knots: 24), look = LookUniforms(config)
            encoder.setBytes(&grid, length: MemoryLayout<StrandGrid>.stride, index: 6)
            encoder.setBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 10)
            encoder.setBuffer(flowBuffer, offset: 0, index: 11)
            encoder.setBuffer(posts, offset: 0, index: 12)
            let group = MTLSize(width: 32, height: 1, depth: 1)
            encoder.setBuffer(sheets, offset: 0, index: 5)
            encoder.setComputePipelineState(pipelines.posts)
            encoder.dispatchThreads(MTLSize(width: all.count, height: 1, depth: 1), threadsPerThreadgroup: group)
            encoder.setBuffer(input, offset: 0, index: 5)
            encoder.setComputePipelineState(pipelines.strands)
            encoder.dispatchThreads(MTLSize(width: items.count, height: 1, depth: 1), threadsPerThreadgroup: group)
        }
        return items.indices.map { found[($0 * (points + 1))..<(($0 + 1) * (points + 1))] }
    }
}

extension PackedVector {
    var vector: SIMD3<Double> { SIMD3(Double(x), Double(y), Double(z)) }
}

extension RenderTests {
    /// Also while a limb breathes a sheet comes out of its skin without a gap, and by no more farther out than the limb has grown stouter.
    @Test(.enabled(if: hasGPU, noGPU)) func sheetsHoldToLimbsThatBreathe() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 900)
        try reader.take(organism)
        var frame = reader.frame
        (frame.beatPart, frame.eyeCell.x, frame.focalPixels) = (0.45, 10_000, 1e9)
        let girths = try reader.renderer.swollen(frame), steps = 160
        var spots: [SIMD4<Float>] = [], isFan: [Bool] = []
        for sheet in reader.renderer.sheetStore.sheets {
            let index = Float(sheet.index)
            if sheet.key.isFan {
                let fan = try #require(organism.fan(id: sheet.key.id))
                for u in [0.3, 0.5, 0.7] where fan.reach(at: u) > 0 {
                    isFan.append(true)
                    spots += (0..<steps).map { SIMD4(Float(u), Float(fan.reach(at: u) * Double($0) / Double(steps - 1)), index, 0) }
                }
            } else {
                let web = try #require(organism.membrane(id: sheet.key.id))
                isFan.append(false)
                // From the one limb to the middle.
                spots += (0..<steps).map { SIMD4(0.5 * Float($0) / Float(steps - 1), Float(0.7 * web.rangeA.length), index, 0) }
            }
        }
        let rest = try reader.places(spots), awake = try reader.places(spots, girths: girths)
        var moved = 0, all = 0
        for row in isFan.indices {
            let range = row * steps..<(row + 1) * steps, still = rest[range], now = awake[range]
            #expect(still.first!.w < 0 && now.first!.w < 0, "a gap at \(spots[range.lowerBound])")
            // Where it leaves the skin.
            guard let before = still.firstIndex(where: { $0.w >= 0 }) else { continue }
            guard let after = now.firstIndex(where: { $0.w >= 0 }) else {
                Issue.record("swallowed at \(spots[range.lowerBound])")
                continue
            }
            all += 1
            func way(_ place: SIMD4<Float>, _ from: SIMD4<Float>) -> Float { simd_distance(SIMD3(place.x, place.y, place.z), SIMD3(from.x, from.y, from.z)) }
            let root = still.first!, size = way(rest[before], root), step = way(rest[before], rest[before - 1])
            // The tissue of a fan does not move at all: the limb only covers a little more of it.
            if isFan[row] { #expect(zip(still, now).allSatisfy { way($0, $1) < 1e-4 }) }
            // Some rise at a slant.
            let further = way(awake[after], rest[before])
            #expect(further <= 0.10 * size + 2 * step, "\(further) further out, where it was \(size), at \(spots[range.lowerBound])")
            // Of a web the tissue itself moves, of a fan the place where it comes out of the limb. Else nothing has been put to the test there.
            if after != before || zip(still, now).contains(where: { way($0, $1) > 0.01 * size }) { moved += 1 }
        }
        #expect(all > 50 && moved > 5, "\(moved) of \(all) moved")
    }

    /// The tissue of a fan lies where the organism says, and begins within its limb. That of a web lies between its two, and begins in both.
    @Test(.enabled(if: hasGPU, noGPU)) func sheetsLieWhereTheyGrow() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 500)
        try reader.take(organism)
        var spots: [SIMD4<Float>] = [], wanted: [(place: SIMD3<Double>, size: Double)] = [], isRoot: [Bool] = []
        var webSpots: [SIMD4<Float>] = [], chords: [(SIMD3<Double>, SIMD3<Double>)] = []
        #expect(organism.fans.count > 20 && organism.membranes.count > 20)
        #expect(reader.renderer.sheetStore.sheets.count == organism.fans.count + organism.membranes.count)
        for sheet in reader.renderer.sheetStore.sheets {
            let index = Float(sheet.index)
            if sheet.key.isFan {
                let fan = try #require(organism.fan(id: sheet.key.id)), limb = organism.branch(id: fan.branch)!
                for u in stride(from: 0.0, through: 1, by: 0.125) {
                    for v in [0, 0.3, 0.7, 1] {
                        spots.append(SIMD4(Float(u), Float(v * fan.reach(at: u)), index, 0))
                        wanted.append((fan.point(along: u, out: v, on: limb), max(fan.gauge, fan.reach)))
                        isRoot.append(v == 0)
                    }
                }
            } else {
                let web = try #require(organism.membrane(id: sheet.key.id))
                for part in [0, 0.5, 1] {
                    let places = web.places(at: part)
                    for across: Float in [0, 0.4, 1] {
                        webSpots.append(SIMD4(across, Float(part * web.rangeA.length), index, 0))
                        chords.append((organism.branch(id: web.branchA)!.sample(at: places.a).position, organism.branch(id: web.branchB)!.sample(at: places.b).position))
                    }
                }
            }
        }
        for (index, found) in try reader.places(spots).enumerated() {
            let off = simd_distance(SIMD3<Double>(SIMD3(found.x, found.y, found.z)), wanted[index].place)
            #expect(off < 0.003 * wanted[index].size + 2e-4, "\(off) off at \(spots[index]), of \(wanted[index].size)")
            if isRoot[index] { #expect(found.w < 0) }
        }
        for (index, found) in try reader.places(webSpots).enumerated() {
            let (from, to) = chords[index], place = SIMD3<Double>(SIMD3(found.x, found.y, found.z)), chord = to - from
            // In a fork both begin at the same place, and the web with them.
            guard simd_length(chord) > 1e-6 else {
                #expect(simd_distance(place, from) < 2e-4 && found.w < 0)
                continue
            }
            let part = simd_dot(place - from, chord) / simd_length_squared(chord), off = simd_distance(place, from + part * chord)
            #expect(off < 0.002 * simd_length(chord) + 2e-4 && part > 0 && part < 1, "\(off) off, \(part) between, \(found), chord \(simd_length(chord)) at \(webSpots[index])")
            if webSpots[index].x != 0.4 { #expect(found.w < 0) }
        }
    }

    /// A web grows along its limbs, and what is there stays between the same places of theirs. Only as they thicken does it draw in.
    @Test(.enabled(if: hasGPU, noGPU)) func websStayWhereTheyWereLaid() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 400), builder = SceneBuilder()
        var before: [SheetKey: (record: SheetRecord, places: [SIMD4<Float>])] = [:], first: [SheetKey: Float] = [:], grownWebs = Set<SheetKey>()
        for _ in 0..<10 {
            try reader.renderer.apply(builder.delta(from: organism))
            reader.tick = organism.tick
            let webs = reader.renderer.sheetStore.sheets.filter { !$0.key.isFan }
            let parts: [Float] = [0.25, 0.5, 1], spots = webs.flatMap { web in parts.map { SIMD4(0.5, $0 * (before[web.key]?.record.length ?? web.record.length), Float(web.index), 0) } }
            let now = webs.flatMap { web in parts.map { SIMD4(0.5, $0 * web.record.length, Float(web.index), 0) } }
            let same = try reader.places(spots), next = try reader.places(now)
            for (index, web) in webs.enumerated() {
                if let old = before[web.key] {
                    #expect(old.record.anchor == web.record.anchor && web.record.length >= old.record.length)
                    if web.record.length > 1.2 * first[web.key]! { grownWebs.insert(web.key) }
                    for part in 0..<3 {
                        let a = old.places[part], b = same[3 * index + part]
                        #expect(simd_distance(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z)) < 1e-3 + 0.1 * web.record.now.size, "part \(part) of \(web.key)")
                    }
                }
                if first[web.key] == nil { first[web.key] = web.record.length }
                before[web.key] = (web.record, Array(next[(3 * index)..<(3 * index + 3)]))
            }
            organism.advance(ticks: 100)
        }
        #expect(grownWebs.count > 5, "\(grownWebs.count) of \(first.count) have grown")
    }

    /// While a fan grows, what is there stays where it is, and so do the holes in it, which are cut by place.
    @Test(.enabled(if: hasGPU, noGPU)) func tissueStaysWhereItWasLaid() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 220)
        let builder = SceneBuilder()
        try reader.renderer.apply(builder.delta(from: organism))
        reader.tick = organism.tick
        func look() throws -> [SheetKey: (anchor: SIMD4<Float>, places: [SIMD4<Float>])] {
            let fans = reader.renderer.sheetStore.sheets.filter(\.key.isFan)
            let spots = fans.flatMap { fan in [Float(0.1), 0.37, 0.5, 0.92].flatMap { u in [Float(0.2), 1, 2].map { SIMD4(u, $0 * fan.record.gauge, Float(fan.index), 0) } } }
            let places = try reader.places(spots)
            return Dictionary(uniqueKeysWithValues: fans.enumerated().map { ($1.key, ($1.record.anchor, Array(places[(12 * $0)..<(12 * $0 + 12)]))) })
        }
        var before = try look(), first = Dictionary(uniqueKeysWithValues: organism.fans.map { ($0.id, $0.reach) }), grownFans = Set<SheetKey>()
        for _ in 0..<12 {
            organism.advance(ticks: 100)
            try reader.renderer.apply(builder.delta(from: organism))
            reader.tick = organism.tick
            let after = try look()
            for (key, old) in before {
                guard let new = after[key], let fan = organism.fan(id: key.id) else { continue }
                if fan.reach > 1.2 * first[key.id]! { grownFans.insert(key) }
                #expect(old.anchor == new.anchor)
                for (a, b) in zip(old.places, new.places) { #expect(simd_distance(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z)) < 1e-4 + 1e-3 * Float(fan.gauge)) }
            }
            for fan in organism.fans where first[fan.id] == nil { first[fan.id] = fan.reach }
            before = after
        }
        #expect(grownFans.count > 3, "\(grownFans.count) have grown")
    }

    /// In a web living light goes over from the colour of the one limb to that of the other, without a step on the way.
    @Test(.enabled(if: hasGPU, noGPU), arguments: [1, 4]) func theHueOfAWebGoesFromLimbToLimb(seed: UInt64) throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: seed, to: 500)
        try reader.take(organism)
        let webs = reader.renderer.sheetStore.sheets.filter { !$0.key.isFan }, steps = 64
        var apart = 0
        for part: Float in [0, 0.5, 1] {
            let found = try reader.hues(webs.flatMap { web in (0...steps).map { SIMD4(Float($0) / Float(steps), part * web.record.length, Float(web.index), 0) } })
            for (index, web) in webs.enumerated() {
                let hues = found[(index * (steps + 1))..<((index + 1) * (steps + 1))].map { $0 }, a = hues[0].y, b = hues[0].z, between = abs(b - a)
                #expect(abs(hues[0].x - a) < 1e-4 && abs(hues[steps].x - b) < 1e-4, "web \(web.index): \(hues[0].x) to \(hues[steps].x), and its limbs \(a) and \(b)")
                #expect(abs(hues[steps / 2].x - (a + b) / 2) < 1e-3 + 0.01 * between, "web \(web.index)")
                let step = zip(hues, hues.dropFirst()).map { abs($0.x - $1.x) }.max()!
                #expect(step < 1e-4 + 2 * between / Float(steps), "web \(web.index): a step of \(step), its limbs are \(between) apart")
                if between > 0.1 { apart += 1 }
            }
        }
        #expect(apart > 10, "only \(apart) have limbs of different colours")
    }

    /// The arcs, the margin and the threads of a web have the hue that the web has where they are.
    @Test(.enabled(if: hasGPU, noGPU)) func theStrandsOfAWebHaveItsHue() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 500), opal = Palette.livingOpal.look
        try reader.take(organism)
        let webs = reader.renderer.sheetStore.sheets.filter { !$0.key.isFan }, scallops = 5
        func read(_ kind: UInt32, _ count: Int, _ look: LookConfig = opal) throws -> [[ArraySlice<StrandPoint>]] {
            let found = try reader.strands(webs.flatMap { web in (0..<count).map { StrandItem(owner: UInt32(web.index), kind: kind, index: UInt32($0), share: 1) } }, look: look, ownFlows: true)
            return webs.indices.map { Array(found[($0 * count)..<(($0 + 1) * count)]) }
        }
        let rims = try read(StrandItem.webRim, scallops), threads = try read(StrandItem.webThread, scallops - 1), arcs = try read(StrandItem.arc, 3)
        // What the two limbs have from the root of the web to where the last of these arcs may end, which run on along the limbs.
        let heights = 64, limbs = try reader.hues(webs.flatMap { web in
            (0...heights).map { SIMD4(0, Float($0) / Float(heights) * (web.record.length + 6 * web.record.gauge + 2 * web.record.now.size), Float(web.index), 0) }
        })
        var apart = 0
        for (index, web) in webs.enumerated() {
            let here = limbs[(index * (heights + 1))..<((index + 1) * (heights + 1))], a = here.map(\.y), b = here.map(\.z)
            func isOf(_ limb: [Float], _ hue: Float) -> Bool { hue > limb.min()! - 0.02 && hue < limb.max()! + 0.02 }
            for strand in [rims[index][0]] + arcs[index] { #expect(isOf(a, strand.first!.hue), "web \(web.index) at its first limb") }
            for strand in [rims[index][scallops - 1]] + arcs[index] { #expect(isOf(b, strand.last!.hue), "web \(web.index) at its second limb") }
            for post in 0..<(scallops - 1) {
                let hue = rims[index][post].last!.hue
                #expect(abs(hue - rims[index][post + 1].first!.hue) < 1e-4, "web \(web.index), post \(post)")
                #expect(threads[index][post].allSatisfy { abs($0.hue - hue) < 1e-4 }, "web \(web.index), thread \(post)")
            }
            if abs(rims[index][0].first!.hue - rims[index][scallops - 1].last!.hue) > 0.1 { apart += 1 }
        }
        #expect(apart > 5, "only \(apart) have limbs of different colours")
        // The usual palette knows no hues.
        #expect(try read(StrandItem.arc, 3, LookConfig()).allSatisfy { $0.allSatisfy { $0.allSatisfy { $0.hue == 0 } } })
    }

    /// No strand floats: ribs, their roots and arcs begin on a limb, forks on a rib, threads at the margin, and hairs at a tip.
    @Test(.enabled(if: hasGPU, noGPU), arguments: [(800.0, true), (500, false)]) func everyStrandBelongsToSomething(age: Double, isOfNow: Bool) throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: age, config: isOfNow ? .standard : SimConfig())
        try reader.take(organism)
        let store = reader.renderer.sheetStore, limbs = reader.renderer.store.limbs
        func read(_ sheets: [MembraneStore.Sheet], _ kind: UInt32, _ count: Int) throws -> [ArraySlice<StrandPoint>] {
            try reader.strands(sheets.flatMap { sheet in (0..<count).map { StrandItem(owner: UInt32(sheet.index), kind: kind, index: UInt32($0), share: 1) } })
        }
        /// The skin as it is drawn. A limb with a child stouter than itself is drawn with the child's girth there, as the trunk is near its
        /// narrow base, and what belongs to its skin lies on that.
        func skin(of limb: Branch) -> (Double) -> Double {
            let form = LimbForm(limb, timeStep: organism.config.timeStep)
            form.update(from: limb, tick: organism.tick, previousTick: nil) { organism.branch(id: $0)! }
            let radii = form.girths.dropFirst().map { Double($0.now) }, spacing = limb.nodeSpacing
            return { s in
                let node = min(Int(s / spacing), form.count - 1), t = min(s / spacing - Double(node), 1)
                return radii[node] + t * (radii[node + 1] - radii[node])
            }
        }
        /// From the skin of a limb of the sheet; less than 0 inside.
        func height(_ point: StrandPoint, _ sheet: MembraneStore.Sheet) -> Double {
            let ids = sheet.key.isFan ? [organism.fan(id: sheet.key.id)!.branch] : [organism.membrane(id: sheet.key.id)!.branchA, organism.membrane(id: sheet.key.id)!.branchB]
            return ids.map { id in
                let limb = organism.branch(id: id)!, radius = skin(of: limb)
                return (0...400).map { step in
                    let s = limb.length * Double(step) / 400
                    return simd_distance(limb.sample(at: s).position, point.place.vector) - radius(s)
                }.min()!
            }.min()!
        }
        let fans = Array(store.sheets.filter { $0.key.isFan && $0.record.now.vitality > 0.3 }.prefix(30)), webs = Array(store.sheets.filter { !$0.key.isFan }.prefix(30))
        let ribs = try read(fans, StrandItem.rib, 13), roots = try read(fans, StrandItem.root, 39), forks = try read(fans, StrandItem.fork, 12)
        let rims = try read(fans, StrandItem.rim, 12), threads = try read(fans, StrandItem.thread, 13), arcs = try read(webs, StrandItem.arc, 1)
        // On the skin they run as strands of it, not under it nor above, and give out before the limb widens into the one that bears it.
        var onSkin = 0
        for (index, fan) in fans.enumerated() {
            let limb = organism.branch(id: organism.fan(id: fan.key.id)!.branch)!, record = reader.renderer.store.limb(limb.id)!.record, collar = Double(record.root.end * record.spacing), girth = skin(of: limb)
            for strand in ribs[(13 * index)..<(13 * index + 13)] + roots[(39 * index)..<(39 * index + 39)] {
                let stoutest = Double(strand.map(\.radius).max()!)
                for point in strand where Double(point.radius) > 0.15 * stoutest && point.cool <= -1 {
                    // Where the limb is curled up it may lie against another stretch of it as well.
                    let (off, radius) = (0...400).map { step -> (Double, Double) in
                        let s = collar + max(limb.length - collar, 0) * Double(step) / 400, radius = girth(s)
                        return (abs(simd_distance(limb.sample(at: s).position, point.place.vector) - radius), radius)
                    }.min { $0.0 < $1.0 }!
                    onSkin += 1
                    // The end of a limb is drawn thinner where it runs out into a fan.
                    let slack = fan.record.kind == SheetRecord.end ? 0.6 : 0.06
                    #expect(off < 1.5 * Double(point.radius) + slack * radius, "\(off) off the skin beyond the collar, stout \(point.radius), the limb \(radius)")
                }
            }
        }
        #expect(onSkin > 1000)
        func gap(_ point: StrandPoint, _ lines: ArraySlice<ArraySlice<StrandPoint>>) -> Double {
            lines.flatMap { line in
                zip(line, line.dropFirst()).map { a, b in
                    let way = b.place.vector - a.place.vector, t = min(max(simd_dot(point.place.vector - a.place.vector, way) / max(simd_length_squared(way), 1e-20), 0), 1)
                    return simd_distance(point.place.vector, a.place.vector + t * way)
                }
            }.min()!
        }
        for (index, fan) in fans.enumerated() {
            let size = Double(fan.record.now.size)
            for rib in ribs[(13 * index)..<(13 * index + 13)] + roots[(39 * index)..<(39 * index + 39)] { #expect(height(rib.first!, fan) < 0.06 * size + 0.02, "fan at \(organism.fan(id: fan.key.id)!.root)") }
            for fork in forks[(12 * index)..<(12 * index + 12)] where fork.contains(where: { $0.radius > 0 }) {
                #expect(gap(fork[fork.startIndex + 1], ribs[(13 * index)..<(13 * index + 13)]) < 0.1 * size)
            }
            for thread in threads[(13 * index)..<(13 * index + 13)] where thread.contains(where: { $0.radius > 0 }) {
                #expect(gap(thread.first!, rims[(12 * index)..<(12 * index + 12)]) < 0.1 * size)
            }
        }
        for (web, arc) in zip(webs, arcs) where arc.contains(where: { $0.radius > 0 }) {
            let size = Double(web.record.now.size)
            for end in [arc.first!, arc.last!] { #expect(height(end, web) < 0.1 * size) }
        }
        let growing = Array(limbs.filter { $0.record.life.growing > 0 }.prefix(40))
        let hairs = try reader.strands(growing.flatMap { limb in [0, 40, 95].map { StrandItem(owner: UInt32(limb.index), kind: StrandItem.hair, index: $0, share: 1) } })
        for (index, hair) in hairs.enumerated() {
            let limb = organism.branch(id: growing[index / 3].id)!
            #expect(simd_distance(hair.first!.place.vector, limb.sample(at: limb.length).position) < 0.5 * limb.scale + limb.radius)
        }
        // The curl begins in the tip and winds itself up, and reaches no farther out than a hair may.
        let curls = try reader.strands(growing.map { StrandItem(owner: UInt32($0.index), kind: StrandItem.curl, index: 0, share: 1) }, points: 64), look = LookUniforms(LookConfig())
        for (limb, curl) in zip(growing, curls) {
            let branch = organism.branch(id: limb.id)!, tip = branch.sample(at: branch.length).position, line = curl.map { $0.place.vector }
            #expect(simd_distance(line[0], tip) < 0.25 * branch.scale)
            #expect(line.allSatisfy { simd_distance($0, tip) < 1.1 * Double(look.sprayLength) * branch.scale + branch.radius }, "a curl of a limb of scale \(branch.scale)")
            guard limb.record.life.growing > 0.9, limb.record.life.glow > 0.7 else { continue }
            #expect(simd_distance(line[48], line[64]) < 0.6 * zip(line[48...], line[49...]).reduce(0) { $0 + simd_distance($1.0, $1.1) })
        }
    }

    /// Nothing is chosen for drawing of a sheet without life, nor of its strands.
    @Test(.enabled(if: hasGPU, noGPU)) func lifelessSheetsAreNotDrawn() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 300)
        try reader.take(organism)
        var frame = reader.frame
        frame.focalPixels = 1000
        let everywhere = Frustum(eye: SIMD3(0, 0, 200), right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0), forward: SIMD3(0, 0, -1), low: SIMD2(-9, -9), high: SIMD2(9, 9))
        var sheets = reader.renderer.sheetStore.sheets, choice = SheetChoice()
        func choose() {
            choice.choose(from: sheets, limbs: [], frustum: everywhere, frame: frame, look: LookUniforms(LookConfig()), detail: 7, lamp: everywhere, hasFilaments: true)
        }
        choose()
        #expect(choice.sheets.contains { !$0.isEmpty } && choice.strands.contains { !$0.isEmpty })
        for index in sheets.indices { (sheets[index].record.before.vitality, sheets[index].record.now.vitality) = (0, 0) }
        choose()
        #expect(choice.sheets.allSatisfy(\.isEmpty) && choice.strands.allSatisfy(\.isEmpty) && choice.roots.allSatisfy(\.isEmpty) && choice.hairs.allSatisfy(\.isEmpty) && choice.buds.isEmpty)
    }

    /// How finely a sheet is drawn depends on itself and the eye alone, whatever else is there, and nearer is never coarser. The farthest comes first.
    @Test(.enabled(if: hasGPU, noGPU)) func sheetsAreChosenEachByItself() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 700)
        try reader.take(organism)
        var frame = reader.frame
        frame.focalPixels = 1700
        let sheets = reader.renderer.sheetStore.sheets, look = LookUniforms(LookConfig())
        func choice(_ sheets: [MembraneStore.Sheet], from distance: Float) -> SheetChoice {
            var choice = SheetChoice()
            let eye = Frustum(eye: SIMD3(0, 0, Double(distance)), right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0), forward: SIMD3(0, 0, -1), low: SIMD2(-9, -9), high: SIMD2(9, 9))
            choice.choose(from: sheets, limbs: [], frustum: eye, frame: frame, look: look, detail: 7, lamp: nil, hasFilaments: true)
            return choice
        }
        func levels(_ choice: SheetChoice) -> [UInt32: Int] { Dictionary(uniqueKeysWithValues: choice.sheets.enumerated().flatMap { level, items in items.map { ($0.sheet, level) } }) }
        let steps = stride(from: Float(150), to: 20, by: -4).map { ($0, choice(sheets, from: $0)) }
        var refined = 0
        for ((_, far), (_, near)) in zip(steps, steps.dropFirst()) {
            let before = levels(far)
            for (sheet, level) in levels(near) { if let old = before[sheet] { #expect(level >= old); refined += level - old } }
            #expect(near.triangleCount < far.triangleCount * 3 / 2, "from \(far.triangleCount) to \(near.triangleCount)")
        }
        #expect(refined > 50, "\(refined) refined")
        for (distance, all) in steps.prefix(3) + steps.suffix(3) {
            let crowded = levels(all)
            for sheet in sheets.prefix(40) { #expect(levels(choice([sheet], from: distance))[UInt32(sheet.index)] == crowded[UInt32(sheet.index)]) }
            #expect(all.order.count == all.sheets.reduce(0) { $0 + $1.count })
            #expect(zip(all.order, all.order.dropFirst()).allSatisfy { $0.distance >= $1.distance })
        }
    }

    /// However much the lens blurs a sheet, its outline keeps its shape: the pieces it is drawn in stay below 60 pixels.
    @Test(.enabled(if: hasGPU, noGPU)) func blurredSheetsKeepTheirShape() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 700)
        try reader.take(organism)
        var frame = reader.frame
        (frame.focalPixels, frame.focusDistance, frame.forward) = (1700, 1000, SIMD4(0, 0, -1, 0))
        let sheets = reader.renderer.sheetStore.sheets, look = LookUniforms(LookConfig())
        /// How many pieces across a sheet is drawn in from so near that it is 1700 pixels wide.
        func pieces(_ sheet: MembraneStore.Sheet, blur: Float) throws -> Float {
            let bounds = sheet.bounds, place = SIMD3<Double>(bounds.center) + SIMD3(0, 0, 2 * Double(bounds.reach))
            let eye = Frustum(eye: place, right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0), forward: SIMD3(0, 0, -1), low: SIMD2(-9, -9), high: SIMD2(9, 9))
            var choice = SheetChoice()
            frame.blur = blur
            choice.choose(from: [sheet], limbs: [], frustum: eye, frame: frame, look: look, detail: 7, lamp: nil, hasFilaments: true)
            return Float(SheetChoice.grids[try #require(choice.order.first).level].columns)
        }
        let living = sheets.filter { min($0.record.before.vitality, $0.record.now.vitality) > 0 }
        try #require(living.count > 10)
        for sheet in living.prefix(40) {
            let sharp = try pieces(sheet, blur: 0), blurred = try pieces(sheet, blur: 4)
            #expect(1700 / blurred < 60, "\(1700 / blurred) pixels")
            // Blur still saves work.
            #expect(blurred < sharp)
        }
    }

    /// What many small changes lead to is what a new start would show, while sheets are born, grow, tear and vanish.
    @Test(.enabled(if: hasGPU, noGPU)) func changesOfSheetsAddUp() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 150), builder = SceneBuilder()
        try renderer.apply(builder.delta(from: organism))
        var steps = [1, 7, 40, 3, 90], removed = 0, born = 0
        while organism.time < 500 {
            organism.advance(ticks: steps[0])
            steps.append(steps.removeFirst())
            let known = Set(renderer.sheetStore.sheets.map(\.key)), delta = builder.delta(from: organism)
            removed += delta.removedSheets.count
            for update in delta.sheets where !known.contains(update.key) {
                born += 1
                // It comes out of nothing.
                #expect(update.record.before.vitality == 0 && update.record.reaches.v6.x == 0)
                #expect(update.record.kind >= SheetRecord.side || update.record.lengthBefore == 0)
            }
            try renderer.apply(delta)
        }
        #expect(born > 50 && removed > 5, "\(born) born, \(removed) gone")
        let fresh = try Renderer(device: renderer.device)
        try fresh.apply(SceneBuilder().delta(from: organism))
        let a = renderer.sheetStore.sheets, b = fresh.sheetStore.sheets
        #expect(a.map(\.key) == b.map(\.key))
        #expect(b.contains { $0.record.now.growing > 0.9 } && b.contains { $0.record.now.growing < 0.1 })
        #expect(renderer.sheetStore.usedIndices < b.count + removed)
        func limbs(_ renderer: Renderer, _ record: SheetRecord) -> [BranchID?] {
            [record.limbA, record.limbB].map { index in renderer.store.limbs.first { $0.index == Int(index) }?.id }
        }
        for (one, other) in zip(a, b) {
            let (x, y) = (one.record, other.record)
            #expect(limbs(renderer, x) == limbs(fresh, y))
            #expect(x.courses == y.courses && x.anchor == y.anchor && x.seed == y.seed && x.kind == y.kind && x.gauge == y.gauge && x.length == y.length)
            #expect((0..<13).allSatisfy { x.reaches[$0].y == y.reaches[$0].y })
            // The organism reports smaller changes than these later.
            for member in [\SheetState.tension, \.perforation, \.ruffle, \.vitality, \.tear] { #expect(abs(x.now[keyPath: member] - y.now[keyPath: member]) <= 0.051) }
            #expect(abs(x.now.size - y.now.size) <= 0.031 * y.now.size && abs(x.now.thickness - y.now.thickness) <= max(0.031 * y.now.thickness, 0.0011 * y.now.size))
            // How it glows as it grows follows from what it is, not from what has been seen of it.
            #expect(x.now.growing == y.now.growing && abs(x.bornTick - y.bornTick) <= Int32(organism.config.economyInterval))
        }
        // And how limbs run out into fans.
        for (one, other) in zip(renderer.store.limbs, fresh.store.limbs) {
            #expect(one.id == other.id && abs(one.record.life.ending - other.record.life.ending) <= 0.05)
        }
    }

    /// As crests of energy pass, the folds of a sheet fill a little. Where it is held it does not move, nor does it where all is dormant.
    @Test(.enabled(if: hasGPU, noGPU)) func sheetsBreatheOnlyWhereTheyAreFree() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 500)
        try reader.take(organism)
        let fans = Array(reader.renderer.sheetStore.sheets.filter { $0.key.isFan && $0.record.now.vitality > 0.5 }.prefix(20))
        let items = fans.flatMap { fan in (0..<13).map { StrandItem(owner: UInt32(fan.index), kind: StrandItem.rib, index: UInt32($0), share: 1) } }
        let still = try reader.strands(items), dormant = try reader.strands(items, beatPart: 0.4)
        var most = 0.0
        for (a, b) in zip(still, dormant) { #expect(zip(a, b).allSatisfy { $0.place.vector == $1.place.vector }) }
        for part: Float in [0, 0.2, 0.4, 0.6, 0.8] {
            for (index, rib) in try reader.strands(items, power: 1, beatPart: part).enumerated() {
                let size = Double(fans[index / 13].record.now.size), moved = zip(rib, still[index]).map { simd_distance($0.place.vector, $1.place.vector) / size }
                #expect(moved[0] < 1e-5 && moved[1] < 1e-5)
                #expect(moved.max()! < 0.3)
                most = max(most, moved.max()!)
            }
        }
        #expect(most > 0.005, "\(most) of their size")
    }

    /// The curl at a tip rides along as this grows, and does not leap to another side from one tick to the next.
    @Test(.enabled(if: hasGPU, noGPU)) func curlsGoWithTheirTips() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 300)
        var before: [BranchID: [SIMD3<Double>]] = [:], compared = 0
        for _ in 0..<60 {
            organism.advance(ticks: 1)
            try reader.take(organism)
            let growing = reader.renderer.store.limbs.filter { min($0.record.life.growing, $0.record.life.glow) > 0.7 }
            let curls = try reader.strands(growing.map { StrandItem(owner: UInt32($0.index), kind: StrandItem.curl, index: 0, share: 1) }, points: 64)
            var now: [BranchID: [SIMD3<Double>]] = [:]
            for (limb, curl) in zip(growing, curls) {
                // By its own length, which follows how awake the limb is.
                let form = curl.map { ($0.place.vector - curl.first!.place.vector) / max(Double(curl.last!.along), 1e-6) }
                now[limb.id] = form
                guard let old = before[limb.id] else { continue }
                compared += 1
                let leap = zip(old, form).map { simd_distance($0, $1) }.max()!
                #expect(leap < 0.12, "\(limb.id), \(limb.record.nodeCount) nodes, awake \(limb.record.life)")
            }
            before = now
        }
        #expect(compared > 300)
    }

    /// Threads end in curls, not in corners: from one stretch to the next they turn a little, and at the end the more the shorter these are.
    @Test(.enabled(if: hasGPU, noGPU)) func threadsCurlWithoutCorners() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 700)
        try reader.take(organism)
        let fans = reader.renderer.sheetStore.sheets.filter { $0.key.isFan && $0.record.now.vitality > 0.5 }
        let threads = try reader.strands(fans.flatMap { fan in (0..<13).map { StrandItem(owner: UInt32(fan.index), kind: StrandItem.thread, index: $0, share: 1) } }, points: 16)
            .filter { $0.contains { $0.radius > 0 } }
        #expect(threads.count > 20)
        for thread in threads {
            let line = thread.map { $0.place.vector }, steps: [SIMD3<Double>] = zip(line, line.dropFirst()).map { $1 - $0 }
            let turns = zip(steps, steps.dropFirst()).map { a, b in acos(min(max(simd_dot(simd_normalize(a), simd_normalize(b)), -1), 1)) }
            #expect(turns.max()! < 0.9, "\(turns)")
        }
    }

    /// Threads grow with their sheets: none is there all at once, or gone, when a fan or a web passes a certain size.
    @Test(.enabled(if: hasGPU, noGPU)) func threadsGrowOutOfTheMargin() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 700)
        try reader.take(organism)
        let store = reader.renderer.sheetStore, sheets = store.sheets.filter { $0.record.now.vitality > 0.5 }
        let items = sheets.flatMap { sheet in
            (0..<(sheet.key.isFan ? 13 : 4)).map { StrandItem(owner: UInt32(sheet.index), kind: sheet.key.isFan ? StrandItem.thread : StrandItem.webThread, index: UInt32($0), share: 1) }
        }
        let owners = sheets.flatMap { sheet in Array(repeating: sheet, count: sheet.key.isFan ? 13 : 4) }
        var records = [SheetRecord](repeating: SheetRecord(), count: store.usedIndices), before: [Double]?
        var leaps = (fan: 0.0, web: 0.0), longest = [Double](repeating: 0, count: items.count)
        for step in 0...300 {
            // How far they reach, by the distance of their ribs.
            let size = 1 + 0.01 * Float(step)
            for sheet in sheets {
                var record = sheet.record
                record.reaches = PerRib { _ in SIMD2(repeating: size * record.gauge) }
                if !sheet.key.isFan { (record.lengthBefore, record.length) = (size * record.gauge, size * record.gauge) }
                records[sheet.index] = record
            }
            let lengths = zip(try reader.strands(items, points: 16, records: records), owners).map { thread, owner -> Double in
                let line = thread.map { $0.place.vector }
                return zip(line, line.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } / Double(owner.record.gauge)
            }
            for index in items.indices {
                longest[index] = max(longest[index], lengths[index])
                let leap = abs(lengths[index] - (before?[index] ?? lengths[index]))
                if owners[index].key.isFan { leaps.fan = max(leaps.fan, leap) } else { leaps.web = max(leaps.web, leap) }
            }
            before = lengths
        }
        // As many as there were, and at their full length.
        #expect(zip(owners, longest).filter { $0.key.isFan && $1 > 1 }.count > 20 && zip(owners, longest).filter { !$0.key.isFan && $1 > 1 }.count > 20)
        #expect(leaps.fan < 0.06 && leaps.web < 0.06, "\(leaps) of the distance of ribs at once")
    }

    /// The margin has no step where one gap between ribs ends and a wider or a narrower one begins.
    @Test(.enabled(if: hasGPU, noGPU)) func marginsHaveNoStepAtRibs() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 700)
        try reader.take(organism)
        let fans = reader.renderer.sheetStore.sheets.filter { $0.key.isFan && $0.record.now.vitality > 0.5 }
        // On both sides of each rib, a ten-thousandth of a gap away.
        let spots = fans.flatMap { fan in (1..<12).flatMap { rib in [-1e-4, 1e-4].map { SIMD4((Float(rib) + $0) / 12, 0, Float(fan.index), 0) } } }
        let edges = try reader.edges(spots)
        let steps = stride(from: 0, to: edges.count, by: 2).map { abs(edges[$0].x - edges[$0 + 1].x) / edges[$0].y }
        #expect(fans.count > 15 && steps.max()! < 0.01, "\(steps.sorted().suffix(5)) of a gap")
    }

    /// A margin is a row of soft uneven scallops: nowhere does it run on as straight as if it had been cut.
    @Test(.enabled(if: hasGPU, noGPU)) func marginsAreNowhereStraight() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 700)
        try reader.take(organism)
        let fans = reader.renderer.sheetStore.sheets.filter { sheet in
            let record = sheet.record, reach: Float = (0..<13).reduce(0) { max($0, record.reaches[$1].y) }
            return sheet.key.isFan && record.now.vitality > 0.5 && reach > 2.5 * record.gauge
        }
        #expect(fans.count > 15)
        let rims = try reader.strands(fans.flatMap { fan in (0..<12).map { StrandItem(owner: UInt32(fan.index), kind: StrandItem.rim, index: UInt32($0), share: 1) } })
        var longest: [Double] = []
        for index in fans.indices {
            let record = fans[index].record, isFree = (0..<13).map { record.reaches[$0].y > 1.2 * record.gauge }
            var line: [SIMD3<Double>] = [], pieces: [Int] = []
            // The first and the last place of each piece are its round ends.
            for piece in 0..<12 {
                line += rims[12 * index + piece].dropFirst().dropLast(2).map { $0.place.vector }
                pieces += Array(repeating: piece, count: line.count - pieces.count)
            }
            var along = [0.0]
            for (a, b) in zip(line, line.dropFirst()) { along.append(along.last! + simd_distance(a, b)) }
            // The longest stretch that keeps within a fiftieth of its length of the straight way. Where no film stands off, the margin
            // lies along the limb and has no form of its own.
            var best = 0.0
            for start in stride(from: 0, to: line.count, by: 4) {
                for end in stride(from: line.count - 1, to: start + 4, by: -4) where along[end] - along[start] > best {
                    guard isFree[pieces[start]...(pieces[end] + 1)].allSatisfy({ $0 }) else { continue }
                    let chord: SIMD3<Double> = line[end] - line[start], width = simd_length(chord)
                    let isStraight = (start...end).allSatisfy { (place: Int) -> Bool in
                        let off: SIMD3<Double> = line[place] - line[start]
                        return simd_length(simd_cross(off, chord)) < 0.02 * width * width
                    }
                    if isStraight { best = along[end] - along[start] }
                }
            }
            longest.append(best / along.last!)
        }
        longest.sort()
        #expect(longest.last! < 0.16, "\(longest.suffix(5)) of the whole margin")
    }

    /// When a builder starts over, the margins of sheets are where they were, on their way or not.
    @Test(.enabled(if: hasGPU, noGPU)) func sheetsGoOnWhenABuilderStartsOver() throws {
        let organism = grown(seed: 1, to: 200), one = SceneBuilder(), other = SceneBuilder(), device = try #require(MTLCreateSystemDefaultDevice())
        let renderers = try (0..<2).map { _ in try Renderer(device: device) }
        for _ in 0..<60 {
            for (renderer, builder) in zip(renderers, [one, other]) { try renderer.apply(builder.delta(from: organism)) }
            organism.advance(ticks: 3)
        }
        other.startOver()
        let deltas = [one, other].map { $0.delta(from: organism) }
        #expect(deltas[0].base != nil && deltas[1].base == nil && deltas[1].removedSheets.isEmpty)
        for (renderer, delta) in zip(renderers, deltas) { try renderer.apply(delta) }
        var frame = FrameUniforms(), moving = 0
        for later in [0, 200] {
            frame.tick = Int32(organism.tick + later)
            for (a, b) in zip(renderers[0].sheetStore.sheets, renderers[1].sheetStore.sheets) {
                #expect(a.key == b.key)
                func reach(_ record: SheetRecord, _ k: Int) -> Float { record.reaches[k].x + (record.reaches[k].y - record.reaches[k].x) * frame.progress(since: record.growthTick, over: record.growthTicks) }
                func length(_ record: SheetRecord) -> Float { record.lengthBefore + (record.length - record.lengthBefore) * frame.progress(since: record.growthTick, over: record.growthTicks) }
                // How long the rest of the way takes may differ.
                for k in [0, 6, 12] {
                    #expect(abs(reach(a.record, k) - reach(b.record, k)) < 0.05 * a.record.gauge)
                    if later == 0, abs(reach(a.record, k) - a.record.reaches[k].y) > 0.05 * a.record.gauge { moving += 1 }
                }
                #expect(abs(length(a.record) - length(b.record)) < 0.05 * a.record.gauge)
            }
        }
        #expect(moving > 5, "\(moving) on their way")
    }

    /// If a frame is lost with what was to be uploaded, a whole scene brings all sheets back as they should be.
    @Test(.enabled(if: hasGPU, noGPU), .timeLimit(.minutes(1))) func sheetsComeBackAfterALostFrame() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), reader = try SheetReader(device: device), fresh = try SheetReader(device: device)
        let organism = grown(seed: 1, to: 300), renderer = reader.renderer
        renderer.profile.width = 64
        renderer.profile.height = 64
        try reader.take(organism)
        renderer.injected.execution = RenderError.failed("a test")
        _ = try Offscreen.render(renderer, pose: nearPose, light: noon, simTime: organism.time)
        renderer.injected.execution = nil
        #expect(renderer.revision == nil)
        for each in [reader, fresh] { try each.take(organism) }
        func places(_ reader: SheetReader) throws -> [SIMD4<Float>] {
            try reader.places(reader.renderer.sheetStore.sheets.flatMap { sheet in [Float(0.2), 0.7].map { SIMD4($0, 0.5 * sheet.record.gauge, Float(sheet.index), 0) } })
        }
        #expect(renderer.sheetStore.sheets.map(\.key) == fresh.renderer.sheetStore.sheets.map(\.key))
        #expect(try places(reader) == places(fresh))
    }
}
