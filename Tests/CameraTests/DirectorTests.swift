import Foundation
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

@Suite struct DirectorTests {
    /// An hour of watching at 30 frames a second, by an organism that lives on meanwhile.
    private static let hour: Task<(frames: [Frame], light: [SIMD3<Double>], nearest: [Double]), Never> = Task.detached {
        let worlds = await grown.value, director = Director(seed: 11), dt = 1.0 / 30, count = 3600 * 30
        var frames: [Frame] = [], light: [SIMD3<Double>] = [], nearest: [Double] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            let world = worlds[index * worlds.count / count], pose = director.update(world: world, dt: dt)
            let region = director.target.flatMap { world.region($0) }
            frames.append(Frame(pose: pose, behaviour: director.behaviour, movement: director.movement, target: director.target,
                                family: region?.key.kind == .body ? nil : region?.family, bodyRadius: world.radius, dt: dt))
            light.append(director.light)
            // Bare tissue, not what the director keeps clear of.
            nearest.append(world.distance(to: pose.position, within: 3) ?? 3)
        }
        return (frames, light, nearest)
    }

    private func expectWithinLimits(_ motion: Motion, faster: Double = 1) {
        #expect(motion.speed <= 1.001 * faster * CameraBody.Limits.speed)
        #expect(motion.acceleration <= 1.001 * faster * faster * CameraBody.Limits.acceleration)
        #expect(motion.spin <= 1.001 * faster * CameraBody.Limits.spin)
        #expect(motion.spinUp <= 1.001 * faster * faster * CameraBody.Limits.spinUp)
        #expect(motion.roll <= 1.001 * faster * CameraBody.Limits.roll)
        #expect(motion.focus <= 1.001 * faster * CameraBody.Limits.focus)
    }

    @Test func anHourKeepsWithinTheLimits() async {
        let hour = await Self.hour.value
        expectWithinLimits(Motion(hour.frames.map { ($0.pose, $0.dt) }))
        let turned = zip(hour.light, hour.light.dropFirst()).map { atan2(simd_length(simd_cross($0, $1)), simd_dot($0, $1)) * 30 }
        #expect(turned.max()! <= CameraBody.Limits.light)
        // The horizon may lean, but comes back.
        let leans = hour.frames.filter { abs($0.pose.forward.y) < 0.8 }.map { abs(simd_cross($0.pose.forward, $0.pose.up).y) }
        #expect(leans.reduce(0, +) / Double(leans.count) < sin(8 * .pi / 180))
    }

    @Test func anHourNeverTouchesTissue() async {
        let hour = await Self.hour.value
        #expect(hour.nearest.min()! > 0)
        #expect(hour.frames.allSatisfy { simd_length($0.pose.position).isFinite && $0.pose.focusDistance > 0 })
    }

    /// Sheets have no inside. That none was pierced shows on the way from frame to frame.
    @Test func anHourPiercesNoSheet() async {
        let hour = await Self.hour.value, worlds = await grown.value
        for (index, (a, b)) in zip(hour.frames, hour.frames.dropFirst()).enumerated() where index % 2 == 0 {
            let way = b.pose.position - a.pose.position, length = simd_length(way)
            guard length > 0 else { continue }
            let world = worlds[index * worlds.count / hour.frames.count], hits = world.tree.cast(from: a.pose.position, along: way / length, within: length)
            #expect(hits.sheet == nil && hits.limb == nil)
        }
    }

    @Test func anHourIsVaried() async {
        let hour = await Self.hour.value.frames
        for behaviour in Behaviour.allCases { #expect(hour.contains { $0.behaviour == behaviour }, "never \(behaviour)") }
        // From nearly the finest detail to the whole.
        let scales = hour.map { $0.pose.focusDistance / $0.bodyRadius }
        #expect(scales.min()! < 0.06)
        #expect(scales.max()! > 2)
        // No great limb gets most of the time.
        let families = Dictionary(grouping: hour.compactMap(\.family)) { $0 }.mapValues(\.count), all = families.values.reduce(0, +)
        #expect(families.count >= 8)
        #expect(Double(families.values.max()!) < 0.35 * Double(all))
        // Never long at one thing.
        var stays: [(RegionKey?, Int)] = []
        for frame in hour { if stays.last?.0 == frame.target, !stays.isEmpty { stays[stays.count - 1].1 += 1 } else { stays.append((frame.target, 1)) } }
        #expect(stays.map(\.1).max()! < 360 * 30)
    }

    /// No run of four movements comes again and again.
    @Test func anHourHasNoRepeatingOrder() async {
        let hour = await Self.hour.value.frames
        var order: [Behaviour] = [], last: RegionKey?
        for frame in hour where order.isEmpty || frame.target != last || frame.movement != order.last {
            order.append(frame.movement)
            last = frame.target
        }
        #expect(order.count > 25)
        let runs = (0..<order.count - 3).map { order[$0..<$0 + 4].map(\.rawValue).joined(separator: " ") }
        #expect(Dictionary(grouping: runs) { $0 }.values.map(\.count).max()! <= 4)
        #expect(Set(runs).count > runs.count * 2 / 3)
    }

    @Test func theSameSeedGivesTheSamePath() async {
        let worlds = await grown.value, a = Director(seed: 3), b = Director(seed: 3), c = Director(seed: 4)
        var isOther = false
        for index in 0..<6000 {
            let world = worlds[index / 100], pose = a.update(world: world, dt: 1.0 / 20)
            #expect(pose.position == b.update(world: world, dt: 1.0 / 20).position)
            if c.update(world: world, dt: 1.0 / 20).position != pose.position { isOther = true }
        }
        #expect(isOther)
        #expect(a.state == b.state)
    }

    /// A save at any moment, also in the middle of a thought, goes on to the bit.
    @Test func afterASaveThePathGoesOn() async {
        let worlds = await grown.value, director = Director(seed: 5)
        var copies: [(Director, from: Int)] = []
        for index in 0..<9000 {
            let world = worlds[index / 150]
            // While it thinks, at every one of its steps; otherwise now and then.
            if director.state.plan != nil && director.state.plan?.stage != .ready && copies.count < 220 || index % 1500 == 0 {
                copies.append((Director(seed: 99, restoring: director.saved()), index))
            }
            _ = director.update(world: world, dt: 1.0 / 30)
        }
        #expect(copies.count > 200)
        for (copy, from) in copies {
            #expect(copy.time > 0 || from == 0)
            for index in from..<min(from + 400, 9000) { _ = copy.update(world: worlds[index / 150], dt: 1.0 / 30) }
        }
        let (copy, from) = copies[1]
        for index in (from + 400)..<9000 where from + 400 < 9000 { _ = copy.update(world: worlds[index / 150], dt: 1.0 / 30) }
        #expect(copy.state == director.state)
        let last = copies.last!
        for index in (last.from + 400)..<max(last.from + 400, 9000) { _ = last.0.update(world: worlds[index / 150], dt: 1.0 / 30) }
        #expect(last.0.state == director.state)
    }

    @Test func brokenStatesGiveAFreshDirector() async throws {
        let world = await grown.value[0], director = Director(seed: 5)
        for _ in 0..<2000 { _ = director.update(world: world, dt: 1.0 / 30) }
        let saved = director.saved(), text = try #require(String(data: saved, encoding: .utf8))
        #expect(saved.count < 200_000)
        #expect(Director(seed: 1, restoring: saved).state == director.state)
        var broken: [Data?] = [nil, Data(), Data("{}".utf8), saved.prefix(saved.count / 2), Data(text.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8),
                               Data(text.replacingOccurrences(of: "\"focusDistance\":", with: "\"focusDistance\":-").utf8),
                               Data(text.replacingOccurrences(of: "\"elapsed\":", with: "\"elapsed\":1e400").utf8)]
        // Bytes that have been changed anywhere give either a fresh one or one that works.
        for at in stride(from: 7, to: saved.count, by: max(saved.count / 60, 1)) {
            var copy = saved
            copy[at] = UInt8(ascii: "7")
            broken.append(copy)
        }
        for (index, data) in broken.enumerated() {
            let restored = Director(seed: 1, restoring: data)
            if index < 7 { #expect(restored.state == Director(seed: 1).state) }
            for _ in 0..<40 { #expect(restored.update(world: world, dt: 1.0 / 30).position.x.isFinite) }
        }
    }

    /// Uneven frames, stalls, times that make no sense, and a change of pace.
    @Test func unevenFramesDoNotJerk() async {
        let worlds = await grown.value, director = Director(seed: 8)
        var frames: [(pose: CameraPose, dt: Double)] = []
        for index in 0..<30_000 {
            let world = worlds[index / 500]
            var dt = index % 7 < 4 ? 1.0 / 60 : 1.0 / 30
            if index % 997 == 500 { dt = 0.5 }
            if index % 3000 == 1500 {
                let before = director.update(world: world, dt: 0).position
                for odd in [-1, Double.nan, -Double.infinity, 0] { #expect(director.update(world: world, dt: odd).position == before) }
            }
            // After a stall it goes on as if a tenth of a second had passed: slower from outside, never faster.
            frames.append((director.update(world: world, dt: dt), min(dt, 0.1)))
        }
        expectWithinLimits(Motion(frames))
        for (a, b) in zip(frames, frames.dropFirst()) {
            #expect(simd_distance(a.pose.position, b.pose.position) <= 0.1 * CameraBody.Limits.speed * max(a.pose.focusDistance, b.pose.focusDistance))
        }
    }

    @Test func cameraSpeedScalesTheLimits() async {
        let worlds = await grown.value, director = Director(seed: 8)
        var frames: [(pose: CameraPose, dt: Double)] = []
        for index in 0..<20_000 {
            director.speed = index / 4000 % 2 == 0 ? 1 : 3
            frames.append((director.update(world: worlds[index / 400], dt: 1.0 / 60), 1.0 / 60))
        }
        expectWithinLimits(Motion(frames), faster: 3)
        #expect(director.time > 1.7 * 20_000 / 60)
    }

    /// While the organism is paused the camera goes on.
    @Test func itGoesOnWhileTheOrganismIsPaused() async {
        let world = await grown.value[20], director = Director(seed: 2)
        var last = director.update(world: world, dt: 1.0 / 30), least = Double.infinity
        for index in 1..<20_000 {
            let pose = director.update(world: world, dt: 1.0 / 30)
            if index % 90 == 0 {
                // Movement never quite stops.
                least = min(least, simd_distance(pose.position, last.position) / pose.focusDistance / 3)
                last = pose
            }
        }
        #expect(least > 0.0004)
    }

    @Test func theCameraDoesNotTouchTheOrganism() {
        func life(watched: Bool) -> UInt64 {
            let organism = Organism(seed: 9, config: .standard), observer = WorldObserver(), director = Director(seed: 1)
            for _ in 0..<150 {
                organism.advance(ticks: 10)
                guard watched else { continue }
                let world = WorldView(observer.look(at: organism))
                for _ in 0..<10 { _ = director.update(world: world, dt: 0.1) }
            }
            return organism.stateDigest()
        }
        #expect(life(watched: true) == life(watched: false))
    }

    /// From the first moment on, when the organism is a point, and while it outgrows every view of it.
    @Test func itWatchesFromBirth() {
        let organism = Organism(seed: 2, config: .standard), observer = WorldObserver(), director = Director(seed: 7)
        var world = WorldView(observer.look(at: organism)), frames: [(pose: CameraPose, dt: Double)] = []
        for index in 0..<12_000 {
            if index % 45 == 44 {
                organism.advance(ticks: 30)
                world = WorldView(observer.look(at: organism))
            }
            let pose = director.update(world: world, dt: 1.0 / 30)
            frames.append((pose, 1.0 / 30))
            #expect(world.distance(to: pose.position, within: 1) ?? 1 > 0)
        }
        expectWithinLimits(Motion(frames))
    }

    /// A tip that grows fast does not run out of the picture, though it is only seen now and then.
    @Test func itKeepsUpWithATip() throws {
        func world(_ tip: Double) -> WorldView { straightLimb(to: tip) }
        let first = world(0), region = try #require(first.region(RegionKey(kind: .tip, id: 0))), eye = region.center + SIMD3(0, 0.3, 2.6)
        let director = Director(seed: 1)
        _ = director.update(world: first, dt: 0)
        var state = director.state, shot = try #require(state.shot)
        (shot.behaviour, shot.key, shot.limb, shot.gaze, shot.gazeEnd, shot.anchor) = (.follow, region.key, 0, region.center, region.center, region.center)
        (shot.stay, shot.stayTime, shot.berth, shot.stayBerth, shot.tipOffset) = (Route([eye, eye + SIMD3(0.1, 0, 0)]), 60, 0.2, 0.2, region.center - SIMD3(0, 0, 0))
        (state.shot, state.anchor, state.body) = (shot, region.center, CameraBody(position: eye, forward: region.center - eye, focusDistance: 2.6))
        let copy = Director(seed: 1, restoring: try JSONEncoder().encode(["version": Wrapped.version(1), "state": .state(state)]))
        #expect(copy.target == region.key)
        var here = first, out = 0
        for index in 1...1200 {
            let tip = 0.4 * Double(index) / 30
            if index % 45 == 0 { here = world(tip) }
            let pose = copy.update(world: here, dt: 1.0 / 30), way = SIMD3(tip, 0, 0) - pose.position, ahead = simd_dot(way, pose.forward)
            // How fast it is shows only from the second look on; on a journey there is time for that.
            if index > 180, abs(simd_dot(way, simd_cross(pose.forward, pose.up))) > 0.8 * ahead * tan(pose.fovY / 2) * copy.aspect { out += 1 }
        }
        #expect(out == 0)
    }

    /// What has moved between the planning of a movement and its beginning is still what is looked at in the end.
    @Test func itFindsWhatHasMovedMeanwhile() throws {
        let planned = straightLimb(to: 0), now = straightLimb(to: 1.5), region = try #require(planned.region(RegionKey(kind: .tip, id: 0)))
        let director = Director(seed: 1), eye = region.center + SIMD3(0, 0.3, 2.6), start = eye + SIMD3(0, 0, 3)
        _ = director.update(world: planned, dt: 0)
        var state = director.state, shot = try #require(state.shot)
        (shot.behaviour, shot.key, shot.limb, shot.gaze, shot.gazeEnd, shot.anchor) = (.microscopic, region.key, 0, region.center, region.center, region.center)
        (shot.travel, shot.stay, shot.stayTime, shot.berth, shot.stayBerth) = (Route([start, eye]), Route([eye, eye + SIMD3(0.1, 0, 0)]), 200, 0.2, 0.2)
        (shot.tipOffset, shot.isStaying, shot.place) = (region.center, false, .zero)
        var plan = Plan()
        (plan.stage, plan.shot) = (.ready, shot)
        (state.shot, state.plan, state.body) = (nil, plan, CameraBody(position: start, forward: region.center - start, focusDistance: 5.6))
        let copy = Director(seed: 1, restoring: try JSONEncoder().encode(["version": Wrapped.version(1), "state": .state(state)]))
        for _ in 0..<3600 { _ = copy.update(world: now, dt: 1.0 / 30) }
        #expect(copy.isStaying && copy.target == region.key)
        let way = simd_normalize(SIMD3(1.5, 0, 0) - copy.body!.position)
        #expect(simd_dot(way, copy.body!.forward) > 0.97)
    }

    /// Tissue has closed in on both sides, nearer than any way may lead. It still gets out, and soon.
    @Test func itLeavesACrampedPlace() {
        let slot = 0.4, world = limbs([(SIMD3(-15, 0, -slot), SIMD3(15, 0, -slot)), (SIMD3(-15, 0, slot), SIMD3(15, 0, slot)), (SIMD3(0, -12, 6), SIMD3(3, 12, 8))])
        let director = Director(seed: 3)
        _ = director.update(world: world, dt: 0)
        director.take(over: CameraBody(position: .zero, forward: SIMD3(0.8, 0.6, 0), focusDistance: 0.3))
        #expect(world.tree.nearest(to: .zero, within: 1)!.distance < 0)
        var left = -1, frames: [(pose: CameraPose, dt: Double)] = []
        for index in 0..<2700 {
            let pose = director.update(world: world, dt: 1.0 / 30)
            frames.append((pose, 1.0 / 30))
            #expect(world.distance(to: pose.position, within: 1) ?? 1 > 0)
            if left < 0, simd_length(SIMD2(pose.position.y, pose.position.z)) > 2 { left = index / 30 }
        }
        #expect(left >= 0 && left < 45, "after \(left) seconds")
        expectWithinLimits(Motion(frames))
    }

    private enum Wrapped: Encodable {
        case version(Int), state(Director.State)
        func encode(to encoder: Encoder) throws {
            switch self {
            case .version(let version): try version.encode(to: encoder)
            case .state(let state): try state.encode(to: encoder)
            }
        }
    }

    /// Asked for the whole body, it comes there from anywhere, and stays if it is to.
    @Test func itFramesTheWholeBody() async {
        let worlds = await grown.value, world = worlds[30], director = Director(seed: 21)
        var frames: [(pose: CameraPose, dt: Double)] = []
        func run(_ seconds: Double) { for _ in 0..<Int(seconds * 30) { frames.append((director.update(world: world, dt: 1.0 / 30), 1.0 / 30)) } }
        run(400)
        director.frameWholeBody(holding: true)
        run(130)
        for _ in 0..<6 {
            #expect(director.target == .body)
            #expect(frames.last!.pose.focusDistance > 1.2 * world.radius)
            run(40)
        }
        director.release()
        run(150)
        #expect(director.target != .body)
        expectWithinLimits(Motion(frames))
    }
}
