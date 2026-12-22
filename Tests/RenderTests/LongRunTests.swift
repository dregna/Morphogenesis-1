import Metal
import MorphoCamera
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// What months of running may bring: displays that sleep, frames that fail, and large times.
extension RenderTests {
    private func target(_ renderer: Renderer) throws -> FrameTarget {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = .renderTarget
        return FrameTarget(commands: try #require(renderer.queue.makeCommandBuffer()),
                           texture: try #require(renderer.device.makeTexture(descriptor: descriptor)))
    }

    /// Draws a frame and waits until the renderer knows how it went.
    private func draw(_ renderer: Renderer, at time: Double) throws {
        let target = try target(renderer)
        try renderer.encode(pose: nearPose, light: noon, simTime: time, into: target)
        target.commands.commit()
        target.commands.waitUntilCompleted()
    }

    private func expectWhole(_ renderer: Renderer, _ organism: Organism) throws {
        let fresh = try Renderer(device: renderer.device)
        try fresh.apply(SceneBuilder().delta(from: organism))
        let a = renderer.store.settled(on: renderer.queue), b = fresh.store.settled(on: fresh.queue)
        #expect(a.count == b.count)
        let different = b.keys.filter { id in a[id]?.agrees(with: b[id]!) != true }
        #expect(different.isEmpty, "\(different.count) limbs differ")
    }

    /// Passes can be timed while several frames are under way, each with passes of its own.
    @Test(.enabled(if: hasGPU, noGPU)) func passesAreTimedWithFramesInFlight() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 1, to: 60)
        try renderer.apply(SceneBuilder().delta(from: organism))
        renderer.timesPasses = true
        var last: MTLCommandBuffer?
        for index in 0..<300 {
            (renderer.profile.hasBloom, renderer.profile.shadowSize) = (index % 2 == 0, index % 3 == 0 ? 0 : 256)
            let target = try target(renderer)
            try renderer.encode(pose: nearPose, light: noon, simTime: organism.time, into: target)
            target.commands.commit()
            last = target.commands
        }
        last?.waitUntilCompleted()
        #expect(renderer.stats.passTimes.allSatisfy { $0.seconds >= 0 && $0.seconds < 1 })
        #expect(renderer.stats.passTimes.contains { $0.name == "surface" } || PassTimer(device: renderer.device) == nil)
    }

    /// While a display sleeps nothing is drawn, but the organism goes on. What the GPU has in the
    /// end is to the bit what it has if every change is drawn.
    @Test(.enabled(if: hasGPU, noGPU)) func updatesWithoutFramesNeedLittleMemory() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), asleep = try Renderer(device: device), awake = try Renderer(device: device)
        let organism = grown(seed: 1, to: 200), builder = SceneBuilder()
        asleep.mostPending = 1 << 20
        func apply() throws {
            let delta = builder.delta(from: organism)
            try asleep.apply(delta)
            try awake.apply(delta)
            try draw(awake, at: organism.time)
        }
        try apply()
        var most = 0
        for _ in 0..<100 {
            organism.step()
            try apply()
            most = max(most, asleep.stats.stagingBytes)
        }
        #expect(most < 16 << 20)
        #expect(asleep.store.settled(on: asleep.queue) == awake.store.settled(on: awake.queue))
    }

    /// Frames that cannot be prepared take nothing with them, however many there are.
    @Test(.enabled(if: hasGPU, noGPU), .timeLimit(.minutes(1))) func framesThatCannotBeMadeDoNoHarm() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 60)
        try renderer.apply(SceneBuilder().delta(from: organism))
        renderer.injected.preparation = RenderError.outOfMemory("a test")
        for _ in 0..<5 {
            #expect(throws: RenderError.self) { try draw(renderer, at: organism.time) }
        }
        renderer.injected.preparation = nil
        #expect(renderer.revision == organism.revision)
        for _ in 0..<5 { try draw(renderer, at: organism.time) }
        try expectWhole(renderer, organism)
    }

    /// An update that fails half way leaves nothing behind that the next whole scene would suffer from.
    @Test(.enabled(if: hasGPU, noGPU)) func updatesThatFailHalfWayAreMadeUpFor() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), fresh = try Renderer(device: renderer.device)
        let organism = grown(seed: 1, to: 150)
        renderer.store.staging.blocksLeft = 0
        #expect(throws: RenderError.self) { try renderer.apply(SceneBuilder().delta(from: organism)) }
        renderer.store.staging.blocksLeft = nil
        #expect(renderer.revision == nil)
        #expect(throws: RenderError.self) { try draw(renderer, at: organism.time) }
        for each in [renderer, fresh] { try each.apply(SceneBuilder().delta(from: organism)) }
        #expect(renderer.store.nodeSlots.used == fresh.store.nodeSlots.used)
        #expect(renderer.store.settled(on: renderer.queue) == fresh.store.settled(on: fresh.queue))
    }

    /// However often whole scenes fail for want of memory, they do not use up what there is.
    @Test(.enabled(if: hasGPU, noGPU)) func failedScenesLeaveNoMemoryBehind() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), fresh = try Renderer(device: renderer.device)
        let organism = grown(seed: 1, to: 300), staging = renderer.store.staging
        for _ in 0..<12 {
            staging.blocksLeft = 1
            #expect(throws: RenderError.self) { try renderer.apply(SceneBuilder().delta(from: organism)) }
            #expect(staging.blocksLeft == 0)
            #expect(staging.isEmpty && staging.pendingBytes == 0)
            #expect(staging.allocatedBytes <= 16 << 20)
        }
        staging.blocksLeft = nil
        for each in [renderer, fresh] {
            try each.apply(SceneBuilder().delta(from: organism))
            try draw(each, at: organism.time)
        }
        #expect(renderer.revision == organism.revision)
        #expect(renderer.store.settled(on: renderer.queue) == fresh.store.settled(on: fresh.queue))
    }

    /// If the GPU gives up on a frame, what was to be uploaded with it is lost, and the caller is told.
    @Test(.enabled(if: hasGPU, noGPU), .timeLimit(.minutes(1))) func failedFramesCallForAWholeScene() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 60), builder = SceneBuilder()
        try renderer.apply(builder.delta(from: organism))
        renderer.injected.execution = RenderError.failed("a test")
        try draw(renderer, at: organism.time)
        renderer.injected.execution = nil
        #expect(renderer.revision == nil)
        #expect(throws: RenderError.self) { try draw(renderer, at: organism.time) }
        organism.step()
        #expect(throws: RenderError.self) { try renderer.apply(builder.delta(from: organism)) }

        try renderer.apply(SceneBuilder().delta(from: organism))
        #expect(renderer.revision == organism.revision)
        for _ in 0..<5 { try draw(renderer, at: organism.time) }
        try expectWhole(renderer, organism)
    }

    /// A caller that finds no use for a frame may drop it. Its place is free again, and if it had
    /// uploads the scene is lost.
    @Test(.enabled(if: hasGPU, noGPU), .timeLimit(.minutes(1))) func droppedFramesDoNotBlock() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 60)
        try renderer.apply(SceneBuilder().delta(from: organism))
        try draw(renderer, at: organism.time)
        // These have nothing to upload.
        for _ in 0..<5 { try renderer.encode(pose: nearPose, light: noon, simTime: organism.time, into: target(renderer)) }
        try draw(renderer, at: organism.time)
        #expect(renderer.revision == organism.revision)

        organism.step()
        let builder = SceneBuilder()
        try renderer.apply(builder.delta(from: organism))
        try renderer.encode(pose: nearPose, light: noon, simTime: organism.time, into: target(renderer))
        organism.step()
        #expect(throws: RenderError.self) { try renderer.apply(builder.delta(from: organism)) }
        #expect(renderer.revision == nil)
        try renderer.apply(SceneBuilder().delta(from: organism))
        try draw(renderer, at: organism.time)
        try expectWhole(renderer, organism)
        // And a renderer may go while the last frame was dropped.
        try renderer.encode(pose: nearPose, light: noon, simTime: organism.time, into: target(renderer))
    }

    /// The age of what has just grown is as exact after a hundred years as at the start, for the
    /// processor and for the shaders, also where the count of ticks outgrows 32 bits.
    @Test(.enabled(if: hasGPU, noGPU)) func agesStayExact() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), device = renderer.device
        let step = SimConfig.standard.timeStep, year = 365.25 * 86400
        let library = try ShaderLibrary.make(device: device, appending: """

            kernel void readAges(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                                 const device int *births [[buffer(1)]], device float *ages [[buffer(2)]]) {
                ages[id] = ticksSince(frame, births[id]);
            }
            """)
        let pipeline = try device.makeComputePipelineState(function: #require(library.makeFunction(name: "readAges")))
        let ages = [0, 1, 2, 5, 1000]
        let crossing = Double(Int32.max) * step + 2.5 * step
        for now in [200, year / 4, year, crossing, 10 * year, 100 * year] {
            let frame = renderer.view(nearPose, simTime: now, x: 0, y: 0, width: 64, height: 64).0
            let whole = (now / step + 1e-6).rounded(.down)
            let births = ages.map { SceneClock.tick(ofBirth: (whole - Double($0)) * step, timeStep: step, now: Int(whole)) }
            let expected = ages.map { Float($0) + frame.tickFraction }
            #expect(births.map { frame.ticks(since: $0) } == expected, "at \(now) s")

            var uniforms = frame
            let input = try #require(device.makeBuffer(bytes: births, length: 4 * births.count)), output = try #require(device.makeBuffer(length: 4 * births.count))
            let commands = try #require(renderer.queue.makeCommandBuffer()), encoder = try #require(commands.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            encoder.setBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            encoder.setBuffer(input, offset: 0, index: 1)
            encoder.setBuffer(output, offset: 0, index: 2)
            encoder.dispatchThreads(MTLSize(width: births.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            let read = Array(UnsafeBufferPointer(start: output.contents().bindMemory(to: Float.self, capacity: births.count), count: births.count))
            #expect(read == expected, "at \(now) s")
        }
    }

    /// What is old stays old, whatever moment of a century one looks at.
    @Test func ageNeverTurnsBack() {
        let step = SimConfig.standard.timeStep
        var frame = FrameUniforms(), looks = 0
        for renewed in stride(from: 0, through: Int(100 * 365.25 * 86400 / step), by: SceneClock.renewal) {
            let founder = SceneClock.tick(ofBirth: 0, timeStep: step, now: renewed)
            let recent = SceneClock.tick(ofBirth: Double(renewed - 5) * step, timeStep: step, now: renewed)
            for passed in [0, SceneClock.renewal / 2, SceneClock.renewal - 1] {
                frame.tick = SceneClock.tick(renewed + passed)
                #expect(frame.ticks(since: founder) >= Float(min(renewed + passed, SceneClock.oldest)))
                #expect(frame.ticks(since: recent) == Float(passed + 5))
                looks += 1
            }
        }
        #expect(looks > 150)
    }

    /// The builder sends everything anew when it is due, and only then.
    @Test func scenesAreRenewed() {
        let organism = grown(seed: 1, to: 60), builder = SceneBuilder()
        builder.renewal = 10
        let whole = (0..<30).map { _ in
            defer { organism.step() }
            return builder.delta(from: organism).base == nil
        }
        #expect(whole.indices.filter { whole[$0] } == [0, 10, 20])
    }

    /// Births reach the GPU as the ticks in which they were.
    @Test func birthsAreTicks() {
        let organism = grown(seed: 1, to: 100), builder = SceneBuilder(), step = organism.config.timeStep
        for update in builder.delta(from: organism).limbs {
            let branch = organism.branch(id: update.id)!
            #expect(update.record.bornTick == Int32((branch.bornAt / step).rounded()))
            #expect(zip(branch.nodes, update.shapes.dropFirst()).allSatisfy { abs(Double($1.birthTick) * step - $0.birth) <= 0.5001 * step })
        }
    }
}
