import Foundation
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

@Suite struct DirectorTests {
    /// An hour of watching at 30 frames a second, by an organism that lives on meanwhile.
    private typealias Hour = (worlds: [WorldView], frames: [Frame], light: [SIMD3<Double>], nearest: [Double])
    private static let hour = Task.detached { watch(await grown.value) }, hourNow = Task.detached { watch(await grownNow.value) }
    private static func hour(isOfNow: Bool) async -> Hour { await (isOfNow ? hourNow : hour).value }

    private static func watch(_ worlds: [WorldView]) -> Hour {
        let director = Director(seed: 11), dt = 1.0 / 30, count = 3600 * 30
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
        return (worlds, frames, light, nearest)
    }

    private func expectWithinLimits(_ motion: Motion, faster: Double = 1) {
        #expect(motion.speed <= 1.001 * faster * CameraBody.Limits.speed)
        #expect(motion.acceleration <= 1.001 * faster * faster * CameraBody.Limits.acceleration)
        #expect(motion.spin <= 1.001 * faster * CameraBody.Limits.spin)
        #expect(motion.spinUp <= 1.001 * faster * faster * CameraBody.Limits.spinUp)
        #expect(motion.roll <= 1.001 * faster * CameraBody.Limits.roll)
        #expect(motion.focus <= 1.001 * faster * CameraBody.Limits.focus)
    }

    @Test(arguments: [false, true]) func anHourKeepsWithinTheLimits(isOfNow: Bool) async {
        let hour = await Self.hour(isOfNow: isOfNow)
        expectWithinLimits(Motion(hour.frames.map { ($0.pose, $0.dt) }))
        let turned = zip(hour.light, hour.light.dropFirst()).map { atan2(simd_length(simd_cross($0, $1)), simd_dot($0, $1)) * 30 }
        #expect(turned.max()! <= CameraBody.Limits.light)
        // The horizon may lean, but comes back.
        let leans = hour.frames.filter { abs($0.pose.forward.y) < 0.8 }.map { abs(simd_cross($0.pose.forward, $0.pose.up).y) }
        #expect(leans.reduce(0, +) / Double(leans.count) < sin(8 * .pi / 180))
    }

    @Test(arguments: [false, true]) func anHourNeverTouchesTissue(isOfNow: Bool) async {
        let hour = await Self.hour(isOfNow: isOfNow)
        #expect(hour.nearest.min()! > 0)
        #expect(hour.frames.allSatisfy { simd_length($0.pose.position).isFinite && $0.pose.focusDistance > 0 })
    }

    /// Sheets have no inside. That none was pierced shows on the way from frame to frame.
    @Test(arguments: [false, true]) func anHourPiercesNoSheet(isOfNow: Bool) async {
        let hour = await Self.hour(isOfNow: isOfNow), worlds = hour.worlds
        for (index, (a, b)) in zip(hour.frames, hour.frames.dropFirst()).enumerated() {
            let way = b.pose.position - a.pose.position, length = simd_length(way)
            guard length > 0 else { continue }
            let world = worlds[index * worlds.count / hour.frames.count], hits = world.tree.cast(from: a.pose.position, along: way / length, within: length)
            #expect(hits.sheet == nil && hits.limb == nil)
        }
    }

    @Test(arguments: [false, true]) func anHourIsVaried(isOfNow: Bool) async {
        let hour = await Self.hour(isOfNow: isOfNow).frames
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
    @Test(arguments: [false, true]) func anHourHasNoRepeatingOrder(isOfNow: Bool) async {
        let hour = await Self.hour(isOfNow: isOfNow).frames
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
        var copies: [(Director, from: Int)] = [], poses: [CameraPose] = []
        for index in 0..<9000 {
            let world = worlds[index / 150]
            // While it thinks, at every one of its steps; otherwise now and then.
            if director.state.plan != nil && director.state.plan?.stage != .ready && copies.count < 220 || index % 1500 == 0 {
                copies.append((Director(seed: 99, restoring: director.saved()), index))
            }
            poses.append(director.update(world: world, dt: 1.0 / 30))
        }
        #expect(copies.count > 200)
        for (place, (copy, from)) in copies.enumerated() {
            #expect(copy.time > 0 || from == 0)
            // Some to the end, where all that they know must agree, and every one for some way, pose by pose.
            let isLong = place % 25 == 1 || place == copies.count - 1, end = isLong ? 9000 : min(from + 400, 9000)
            // A save before the first update holds nothing yet but the seed's stream.
            var strayed: Int?
            for index in from..<end {
                let pose = copy.update(world: worlds[index / 150], dt: 1.0 / 30), old = poses[index]
                let isSame = pose.position == old.position && pose.forward == old.forward && pose.up == old.up && pose.fovY == old.fovY && pose.focusDistance == old.focusDistance
                if !isSame, strayed == nil { strayed = index }
            }
            #expect(strayed == nil, "saved at \(from)")
            if end == 9000 { #expect(copy.state == director.state) }
        }
    }

    @Test func brokenStatesGiveAFreshDirector() async throws {
        let world = await grown.value[0], director = Director(seed: 5)
        for _ in 0..<2000 { _ = director.update(world: world, dt: 1.0 / 30) }
        let saved = director.saved(), text = try #require(String(data: saved, encoding: .utf8))
        #expect(saved.count < 200_000)
        #expect(Director(seed: 1, restoring: saved).state == director.state)
        var broken: [Data?] = [nil, Data(), Data("{}".utf8), saved.prefix(saved.count / 2), Data(text.replacingOccurrences(of: "\"version\":\(Director.stateVersion)", with: "\"version\":\(Director.stateVersion + 1)").utf8),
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

    /// Movement never quite stops, so that it can be seen, whether the organism lives on or is paused.
    @Test(arguments: [(2, false), (2, true), (6, true), (9, true), (14, true)]) func movementNeverStops(seed: Int, isLiving: Bool) async {
        let worlds = await grown.value, director = Director(seed: UInt64(seed))
        let frames = (0..<18_000).map { index in (pose: director.update(world: worlds[isLiving ? index * worlds.count / 18_000 : 20], dt: 1.0 / 30), dt: 1.0 / 30) }
        #expect(longestStandstill(frames) <= 2)
        expectWithinLimits(Motion(frames))
    }

    /// A web grows right across the way on which the camera already is.
    @Test func itGoesAroundWhatHasGrownAcrossItsWay() throws {
        let ends = [(SIMD3(-14.0, 0, -14), SIMD3(14.0, 0, -14)), (SIMD3(-14.0, -9, 0), SIMD3(-14.0, 9, 0)), (SIMD3(14.0, -9, 0), SIMD3(14.0, 9, 0)), (SIMD3(-9.0, 4, -20), SIMD3(9.0, 6, -20))]
        let before = limbs(ends), after = limbs(ends, webs: [(1, 2, [SIMD3(-13.7, -9, 0), SIMD3(-13.7, 9, 0), SIMD3(13.7, -9, 0), SIMD3(13.7, 9, 0)])], tick: 2)
        let region = try #require(before.region(RegionKey(kind: .limb, id: 0))), director = Director(seed: 1), eye = SIMD3(1.0, 1, -6), start = SIMD3(0.0, 1, 24)
        _ = director.update(world: before, dt: 0)
        var state = director.state, shot = try #require(state.shot)
        (shot.behaviour, shot.key, shot.limb, shot.gaze, shot.gazeEnd, shot.anchor, shot.bodyRadius) = (.approach, region.key, 0, region.center, region.center, region.center, before.radius)
        (shot.travel, shot.stay, shot.stayTime, shot.berth, shot.stayBerth) = (Route([start, eye]).resampled(44), Route([eye, eye + SIMD3(2, 0, 0)]), 40, 0.8, 0.8)
        (shot.isStaying, shot.place) = (false, .zero)
        (state.shot, state.plan, state.body) = (shot, nil, CameraBody(position: start, forward: region.center - start, focusDistance: 30))
        let copy = Director(seed: 1, restoring: try Self.encoded(state))
        #expect(copy.target == region.key)
        var frames: [(pose: CameraPose, dt: Double)] = [], isCrossed = false
        for index in 0..<4500 {
            let world = index < 60 ? before : after, pose = copy.update(world: world, dt: 1.0 / 30)
            if let last = frames.last?.pose.position, index > 60, last != pose.position {
                let way = pose.position - last, length = simd_length(way), hits = world.tree.cast(from: last, along: way / length, within: length)
                if hits.limb != nil || hits.sheet != nil { isCrossed = true }
            }
            frames.append((pose, 1.0 / 30))
        }
        #expect(!isCrossed)
        #expect(longestStandstill(frames) <= 2)
        expectWithinLimits(Motion(frames))
        // It has come to the other side or has gone to see something else, but is not held up here.
        #expect(copy.state.stuck < 1)
    }

    /// What it looks at dies: it goes on gently to something else.
    @Test func itLeavesTheDeadGently() {
        let ends = (0..<4).map { (SIMD3(-20, 6.0 * Double($0), 0), SIMD3(0, 6.0 * Double($0), Double($0))) }
        let living = limbs(ends), dead = limbs(ends, tick: 2, areLiving: false), director = Director(seed: 4)
        var frames: [(pose: CameraPose, dt: Double)] = [], isLeft = false
        while frames.count < 40_000, !(director.isStaying && director.target.map { $0.kind != .body } ?? false) { frames.append((director.update(world: living, dt: 1.0 / 30), 1.0 / 30)) }
        let target = director.target
        #expect(target != nil && target != .body)
        for _ in 0..<1800 {
            frames.append((director.update(world: dead, dt: 1.0 / 30), 1.0 / 30))
            if director.target != target { isLeft = true }
        }
        #expect(isLeft)
        #expect(longestStandstill(frames) <= 2)
        expectWithinLimits(Motion(frames))
    }

    /// It has thought of what comes next by the time that a stay ends, however fast it lives and however few its frames.
    @Test(arguments: [(1.0, 60.0), (1.0, 15.0), (4.0, 30.0)]) func itThinksInTime(speed: Double, rate: Double) async {
        let worlds = await grown.value, director = Director(seed: 3), count = Int(400 / speed * rate)
        director.speed = speed
        var late = 0.0
        for index in 0..<count {
            _ = director.update(world: worlds[index * worlds.count / count], dt: 1 / rate)
            if let shot = director.state.shot, shot.isStaying { late = max(late, shot.elapsed - shot.stayTime) }
        }
        #expect(late < 4)
    }

    /// A great web that has not been seen is as good as an event; a seam between two limbs, or one seen just now, is not.
    @Test func aGreatWebIsAnEvent() throws {
        let ends = [(SIMD3(-14.0, -14, 0), SIMD3(-14.0, 14, 0)), (SIMD3(14.0, -14, 0), SIMD3(14.0, 14, 0)), (SIMD3(-14.0, -20, 0), SIMD3(14.0, -20, 0))]
        let world = limbs(ends, webs: [(0, 1, [SIMD3(-13.7, -9, 0), SIMD3(-13.7, 9, 0), SIMD3(13.7, -9, 0), SIMD3(13.7, 9, 0)]),
                                       (0, 2, [SIMD3(-13.7, -14, 0), SIMD3(-13.7, -13, 0), SIMD3(-12.5, -14, 0), SIMD3(-12.5, -13, 0)])])
        let great = try #require(world.region(RegionKey(kind: .web, id: 0)))
        #expect(world.greatWebs == [0])
        var memory = CameraMemory()
        func worth(_ region: Region) -> Double { InterestModel(world: world, memory: memory, time: 10).interest(in: region, for: .observe, near: (SIMD3(0, 0, 60), 10)).value }
        let fresh = worth(great)
        if let small = world.region(RegionKey(kind: .web, id: 1)) { #expect(fresh > 5 * worth(small)) }
        #expect(fresh > 1.5)
        memory.begin(great, from: SIMD3(0, 0, 30), at: 5)
        #expect(worth(great) < 0.2 * fresh)
    }

    /// A great web that stands small in the body is not only seen from afar: the stay goes nearer. How much, depends on
    /// from how far it was planned, so of many stays.
    @Test func itGoesNearerToAGreatWeb() throws {
        let ends = [(SIMD3(-10.0, -60, 0), SIMD3(-10.0, 60, 0)), (SIMD3(10.0, -60, 0), SIMD3(10.0, 60, 0))]
        let world = limbs(ends, webs: [(0, 1, [SIMD3(-9.7, -2.5, 0), SIMD3(-9.7, 2.5, 0), SIMD3(9.7, -2.5, 0), SIMD3(9.7, 2.5, 0)])])
        let found = world.regions.first { $0.isGreatWeb }, great = try #require(found)
        var shares: [Double] = []
        for seed in 1...24 as ClosedRange<UInt64> {
            let director = Director(seed: seed)
            var arrival: Double?, nearest = Double.infinity
            for _ in 0..<(900 * 30) {
                let pose = director.update(world: world, dt: 1.0 / 30)
                guard director.target == great.key, director.isStaying else {
                    if arrival != nil { break }
                    continue
                }
                let distance = simd_distance(pose.position, great.center)
                arrival = arrival ?? distance
                nearest = min(nearest, distance)
            }
            if let arrival { shares.append(nearest / arrival) }
        }
        #expect(shares.count >= 22)
        #expect(shares.reduce(0, +) / Double(shares.count) < 0.78, "\(shares)")
        #expect(shares.filter { $0 < 0.7 }.count >= 8, "\(shares)")
    }

    /// The whole body is shown large, from wherever: past the edge if it is long, never small amid the water.
    @Test func theWholeIsMonumental() async {
        let world = await grown.value[40], scout = ViewScout(world: world, aspect: 16.0 / 9)
        for index in 0..<16 {
            var direction = evenDirection(index, of: 16)
            direction.y *= 0.6
            let view = scout.whole(from: simd_normalize(direction), fovY: 0.6, share: 1), way = simd_normalize(view.subject - view.eye)
            let extent = world.extent(in: CameraPose(position: view.eye, forward: way, up: simd_normalize(SIMD3(0, 1, 0) - way.y * way), fovY: 0.6, focusDistance: 1, aperture: 0), aspect: 16.0 / 9)
            #expect(max(extent.height, extent.width) > 0.9)
            // Of a body three times as long as wide, whose ends run past the edges, this much is left.
            #expect(extent.height * extent.width > 0.4, "\(index): \(extent)")
        }
    }

    /// Nothing blurred stands in the way for long, and it never looks long into the haze.
    @Test(arguments: [false, true]) func anHourShowsSomething(isOfNow: Bool) async {
        let (worlds, hour, _, _) = await Self.hour(isOfNow: isOfNow)
        var blocked = 0, murky = 0, longest = (blocked: 0, murky: 0)
        for index in stride(from: 0, to: hour.count, by: 30) {
            let picture = worlds[index * worlds.count / hour.count].composition(of: hour[index].pose, aspect: 16.0 / 9)
            (blocked, murky) = (picture.blocked > 0.4 ? blocked + 1 : 0, picture.clear < 0.08 ? murky + 1 : 0)
            longest = (max(longest.blocked, blocked), max(longest.murky, murky))
        }
        #expect(longest.blocked <= 12, "seconds")
        #expect(longest.murky <= 12, "seconds")
    }

    /// It does not look long into empty water, nor into the haze, with these ten, most of which once did. It is no promise for
    /// all: of the first sixty, 7, 14 and 37 still have a longer stretch, up to 34 s.
    @Test(arguments: [8, 11, 15, 19, 26, 27, 36, 45, 52, 57] as [UInt64]) func itNeverLooksLongIntoWater(seed: UInt64) async {
        let worlds = await grown.value, director = Director(seed: seed), count = 600 * 30
        var murky = 0, longest = 0, at = 0
        for index in 0..<count {
            let world = worlds[index * worlds.count / count], pose = director.update(world: world, dt: 1.0 / 30)
            guard index % 15 == 0 else { continue }
            murky = world.composition(of: pose, aspect: 16.0 / 9).clear < 0.08 ? murky + 1 : 0
            if murky > longest { (longest, at) = (murky, index / 30) }
        }
        #expect(longest <= 20, "\(Double(longest) / 2) s until \(at) s")
    }

    /// The horizon stays where it is, on whole journeys too.
    @Test(arguments: Array(1...24) as [UInt64], [false, true]) func theHorizonDoesNotLeanForLong(seed: UInt64, isOfNow: Bool) async {
        let worlds = await (isOfNow ? grownNow : grown).value, director = Director(seed: seed), count = 600 * 30
        let frames = (0..<count).map { (pose: director.update(world: worlds[$0 * worlds.count / count], dt: 1.0 / 30), dt: 1.0 / 30) }
        #expect(longestLean(frames) < 6, "seconds")
    }

    /// Where the planned look meets nothing but water, it soon turns to what there is.
    @Test func itTurnsFromWaterToWhatThereIs() throws {
        let world = limbs([(SIMD3(-40, 0, 0), SIMD3(40, 0, 0)), (SIMD3(-40, 1, -1), SIMD3(40, 1, -1))]), director = Director(seed: 2)
        _ = director.update(world: world, dt: 0)
        let start = SIMD3(-20.0, 0, 4), way = simd_normalize(SIMD3(1, 0, 0.45))
        var state = director.state, shot = try #require(state.shot)
        (shot.isStaying, shot.travel, shot.looks, shot.gazeFrom, shot.berth) = (false, Route([start, SIMD3(20, 0, 4)]), [], start + 100 * way, 0.5)
        (state.shot, state.body) = (shot, CameraBody(position: start, forward: way, focusDistance: 4))
        let copy = Director(seed: 2, restoring: try Self.encoded(state))
        var seconds = 0.0
        for index in 0..<450 {
            let pose = copy.update(world: world, dt: 1.0 / 30)
            if index == 0 { #expect(world.composition(of: pose, aspect: 16.0 / 9).clear < 0.02) }
            if world.composition(of: pose, aspect: 16.0 / 9).clear < 0.08 { seconds += 1.0 / 30 }
        }
        #expect(copy.time > 14 && seconds < 9, "\(seconds) s")
    }

    /// What it came to but did not look at, because it had to look elsewhere, it has not visited; and what it saw, it visited once.
    @Test func onlyWhatItSeesCountsAsVisited() async {
        let worlds = await grown.value, count = 600 * 30
        var unseen = 0, wrong = 0
        // Six journeys at least, and on until there has been a stay without a look, which is rare.
        for seed in 1...24 as ClosedRange<UInt64> where seed <= 6 || unseen == 0 {
            let director = Director(seed: seed)
            var arrival: (key: RegionKey, visits: Int, hasLooked: Bool)?, last: Director.State?
            for index in 0..<count {
                _ = director.update(world: worlds[index * worlds.count / count], dt: 1.0 / 30)
                let state = director.state
                defer { last = state }
                guard let shot = state.shot, let before = last?.shot, shot.isStaying, worlds[index * worlds.count / count].region(shot.key) != nil else {
                    arrival = nil
                    continue
                }
                if !before.isStaying { arrival = (shot.key, last?.memory.visit(shot.key)?.count ?? 0, false) }
                guard let now = arrival, now.key == shot.key else { continue }
                if state.refuge == nil { arrival?.hasLooked = true } else if !now.hasLooked { unseen += 1 }
                let expected = now.visits + (arrival!.hasLooked ? 1 : 0)
                if (state.memory.visit(shot.key)?.count ?? 0) != expected { wrong += 1 }
            }
        }
        #expect(unseen > 0 && wrong == 0, "\(unseen) frames of stays without a look, \(wrong) wrong")
    }

    /// Taken over at rest, it moves at once, though it has nothing in mind yet.
    @Test func itDriftsWithoutAnAim() async {
        let world = await grown.value[20], director = Director(seed: 12)
        var pose = director.update(world: world, dt: 0), frames: [(pose: CameraPose, dt: Double)] = []
        director.take(over: CameraBody(position: pose.position, forward: pose.forward, focusDistance: pose.focusDistance))
        for _ in 0..<600 {
            pose = director.update(world: world, dt: 1.0 / 30)
            frames.append((pose, 1.0 / 30))
        }
        #expect(longestStandstill(frames) <= 2)
        expectWithinLimits(Motion(frames))
    }

    /// A save that leads further away than it would ever go is not taken up; one that the hand has led far out is.
    @Test func savesFromTooFarAwayAreNotTakenUp() async throws {
        let world = await grown.value[20], director = Director(seed: 12)
        for _ in 0..<900 { _ = director.update(world: world, dt: 1.0 / 30) }
        func isTakenUp(_ change: (inout Director.State) -> Void) throws -> Bool {
            var state = director.state
            change(&state)
            let copy = Director(seed: 1, restoring: try Self.encoded(state))
            _ = copy.update(world: world, dt: 1.0 / 30)
            return copy.time > 1
        }
        let away = SIMD3(0, 0, world.radius)
        #expect(try isTakenUp { _ in })
        #expect(try isTakenUp { $0.body?.position = world.center + 11 * away })
        #expect(try !isTakenUp { $0.body?.position = world.center + 15 * away })
        // Out there, looking away from the body, far into the water.
        #expect(try isTakenUp {
            $0.body?.position = world.center + 11 * away
            $0.shot?.gazeFrom = world.center + 23 * away
        })
        #expect(try !isTakenUp { $0.shot?.gazeFrom = world.center + 40 * away })
        #expect(try !isTakenUp { $0.shot?.gaze = world.center + 8 * away })
    }

    /// A width over height that makes no sense changes nothing.
    @Test(arguments: [0, -1, Double.nan, .infinity, 1e-9, 1e9]) func oddAspectsAreIgnored(aspect: Double) async {
        let world = await grown.value[0], early = Director(seed: 3), late = Director(seed: 3), usual = Director(seed: 3)
        early.aspect = aspect
        for index in 0..<900 {
            if index == 300 { late.aspect = aspect }
            let pose = usual.update(world: world, dt: 1.0 / 30)
            #expect(early.update(world: world, dt: 1.0 / 30).position == pose.position)
            #expect(late.update(world: world, dt: 1.0 / 30).position == pose.position)
        }
        var manual = ManualCamera(taking: usual.body!)
        manual.frameWholeBody(in: world, aspect: aspect)
        #expect(manual.update(world: world, dt: 1.0 / 30).position.x.isFinite)
    }

    /// Any number of a save may be damaged. Then it begins afresh, or goes on with something that can be: near the body, and by its limits.
    @Test func damagedNumbersDoNoHarm() async throws {
        let world = await grown.value[0], director = Director(seed: 5)
        var saves: [String] = []
        for _ in 0..<12_000 where saves.count < 3 {
            _ = director.update(world: world, dt: 1.0 / 30)
            let stage = director.state.plan?.stage
            if saves.isEmpty ? stage == .scout : saves.count == 1 ? stage == .gaze && director.state.plan!.before.count > 3 : director.state.shot?.isStaying == false && director.state.shot!.elapsed > 9 {
                saves.append(String(decoding: director.saved(), as: UTF8.self))
            }
        }
        #expect(saves.count == 3)
        let number = try NSRegularExpression(pattern: "-?[0-9]+(\\.[0-9]+)?(e-?[0-9]+)?"), values = ["0", "-1", "1e300", "9223372036854775807", "9.2e18", "-1e11", "1e-300", "7"]
        var tried = 0
        for (index, save) in saves.enumerated() {
            let places = number.matches(in: save, range: NSRange(save.startIndex..., in: save))
            // Of the long lists of places seen only some.
            for (at, place) in places.enumerated() where at % max(places.count / 400, 1) == index {
                let text = (save as NSString).replacingCharacters(in: place.range, with: values[(at / 3 + index) % values.count])
                let restored = Director(seed: 1, restoring: Data(text.utf8))
                tried += 1
                for _ in 0..<60 {
                    let pose = restored.update(world: world, dt: 0.1)
                    #expect(pose.forward.x.isFinite && pose.focusDistance.isFinite && pose.fovY.isFinite)
                    #expect(simd_distance(pose.position, world.center) < 60 * world.radius)
                }
            }
        }
        #expect(tried > 600)
        // Those that have done harm.
        for (name, value) in [("focusRate", "9.2e18"), ("wanted", "1e300"), ("wideness", "1e300"), ("goalSpeed", "1e11"), ("stayTime", "0"), ("index", "9223372036854775807"), ("count", "9223372036854775807")] {
            for save in saves {
                let text = save.replacingOccurrences(of: "\"\(name)\":-?[0-9.e-]+", with: "\"\(name)\":\(value)", options: .regularExpression), restored = Director(seed: 1, restoring: Data(text.utf8))
                if text != save { #expect(restored.state == Director(seed: 1).state, "\(name)") }
                for _ in 0..<60 { #expect(restored.update(world: world, dt: 0.1).position.x.isFinite) }
            }
        }
    }

    /// How fast the body grows is remembered as well. Older saves do not have it.
    @Test func whatIsKnownOfGrowthMustBeSound() async throws {
        let worlds = await grown.value, director = Director(seed: 5), world = worlds[10]
        for index in 0..<400 { _ = director.update(world: worlds[index / 40], dt: 1.0 / 30) }
        let save = director.saved(), usual = String(decoding: save, as: UTF8.self)
        #expect(Director(seed: 1, restoring: save).state == director.state)
        for (name, value) in [("radiusRate", "1e300"), ("radiusRate", "-1e9"), ("radius", "0"), ("radius", "1e300"), ("age", "-5"), ("age", "1e300"), ("tick", "-7"),
                              ("center", "[1e300,0,0]"), ("centerRate", "[0,1e200,0]"), ("centerRate", "[0,1e9,0]")] {
            var all = try #require(try JSONSerialization.jsonObject(with: save) as? [String: Any]), state = try #require(all["state"] as? [String: Any])
            var growth = try #require(state["growth"] as? [String: Any])
            #expect(growth[name] != nil, "\(name)")
            growth[name] = try JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed)
            state["growth"] = growth
            all["state"] = state
            let restored = Director(seed: 1, restoring: try JSONSerialization.data(withJSONObject: all))
            #expect(restored.state == Director(seed: 1).state, "\(name) \(value)")
            for _ in 0..<60 { #expect(restored.update(world: world, dt: 0.1).position.x.isFinite) }
        }
        #expect(usual.contains("\"growth\""))
        var all = try #require(try JSONSerialization.jsonObject(with: save) as? [String: Any]), state = try #require(all["state"] as? [String: Any])
        state["growth"] = nil
        all["state"] = state
        let older = Director(seed: 1, restoring: try JSONSerialization.data(withJSONObject: all))
        #expect(older.state.growth == nil && older.state.body == director.state.body)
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
        let copy = Director(seed: 1, restoring: try Self.encoded(state))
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
        let copy = Director(seed: 1, restoring: try Self.encoded(state))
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

    private static func encoded(_ state: Director.State) throws -> Data {
        try JSONEncoder().encode(["version": Wrapped.version(Director.stateVersion), "state": .state(state)])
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
