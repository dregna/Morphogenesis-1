import Foundation
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

@Suite struct BodyTests {
    /// The copy of the tissue says what the organism itself says, as nearly as a coarse outline can.
    @Test func distancesAgreeWithTheOrganism() {
        let organism = Organism(seed: 4, config: .standard)
        organism.advance(ticks: 3000)
        let world = WorldView(of: organism)
        var random = RandomStream(seed: 1, label: "test"), compared = 0
        for _ in 0..<3000 {
            let point = world.center + world.radius * SIMD3(random.range(-0.7, 0.7), random.range(-0.7, 0.7), random.range(-0.7, 0.7))
            guard let near = organism.nearestSurface(to: point, within: 3), near.distance > 0 else { continue }
            compared += 1
            // Without sheets, of which the organism's own query knows nothing.
            let known = world.tree.nearest(to: point, within: 6)
            #expect((known?.distance ?? 6) <= near.distance + 1e-3, "keeps clear of less than there is")
            if known?.kind == .limb, let bare = world.tree.nearest(to: point, within: 6, padded: false), bare.kind == .limb {
                #expect(abs(bare.distance - near.distance) < 0.12)
            }
        }
        #expect(compared > 300)
    }

    /// Beside the thin end of a limb that tapers much there is open water, whatever its girth is on average.
    @Test func whatTapersEndsWhereItIsThin() throws {
        let tree = SolidTree([.init(a: SIMD4(0, 0, 0, 2), b: SIMD4(6, 0, 0, 0.1), c: .zero, owner: 7, kind: .limb)])
        let beside = SIMD3(5.6, 0.9, 0)
        #expect(try #require(tree.nearest(to: beside, within: 2, padded: false)).distance > 0.6)
        #expect(tree.cast(from: beside, along: SIMD3(0, 1, 0), within: 1).limb == nil && tree.cast(from: beside, along: SIMD3(0, -1, 0), within: 0.3).limb == nil)
        let ahead = try #require(tree.cast(from: beside, along: SIMD3(0, -1, 0), within: 3).limb)
        #expect(abs(ahead.distance - 0.673) < 0.02, "\(ahead.distance)")
        #expect(tree.cast(from: SIMD3(1, 0.5, 0), along: SIMD3(0, 1, 0), within: 1).limb?.distance == 0)
    }

    /// Against trying every solid in turn.
    @Test func theTreeFindsWhatIsNearestAndFirst() {
        var random = RandomStream(seed: 2, label: "test")
        func point(_ size: Double) -> SIMD3<Double> { SIMD3(random.range(-size, size), random.range(-size, size), random.range(-size, size)) }
        for count in [0, 1, 3, 4, 5, 70, 400] {
            let solids = (0..<count).map { index -> SolidTree.Solid in
                let a = point(10), b = a + point(2), c = a + point(2)
                return index % 3 == 0 ? .init(a: SIMD4(SIMD3<Float>(a), 0), b: SIMD4(SIMD3<Float>(b), 0), c: SIMD4(SIMD3<Float>(c), 0), owner: Int32(index), kind: .sheet)
                    : .init(a: SIMD4(SIMD3<Float>(a), 0.3), b: SIMD4(SIMD3<Float>(b), 0.3), c: .zero, owner: Int32(index), kind: .limb)
            }
            let tree = SolidTree(solids), alone = solids.map { SolidTree([$0]) }
            for _ in 0..<60 {
                let place = point(12), way = simd_normalize(point(1))
                let nearest = alone.compactMap { $0.nearest(to: place, within: 50)?.distance }.min()
                #expect(tree.nearest(to: place, within: 50)?.distance == nearest)
                #expect(tree.cast(from: place, along: way, within: 50).limb?.distance == alone.compactMap { $0.cast(from: place, along: way, within: 50).limb?.distance }.min())
            }
        }
        #expect(SolidTree([]).nearest(to: SIMD3(.nan, 0, 0), within: 1) == nil)
    }

    /// However far it may search, and with leaves that hold nothing; and ways that lead nowhere come to an end.
    @Test func limitsMayBeEndless() async {
        for count in [1, 3, 5, 9, 17] {
            let world = limbs((0..<count).map { (SIMD3(Double($0) * 3, 0, 0), SIMD3(Double($0) * 3, 5, 0)) }), point = SIMD3(1.0, 2, 30)
            for limit in [Double.infinity, 1e300, 1e30] {
                #expect(world.tree.nearest(to: point, within: limit)?.distance == world.tree.nearest(to: point, within: 1000)?.distance)
            }
            #expect(world.tree.nearest(to: point, within: .nan) == nil)
            for end in [SIMD3(Double.infinity, 0, 0), SIMD3(Double.nan, 0, 0)] { #expect(world.tree.clearance(from: point, to: end, enough: 0.1, within: 10) <= 0) }
            #expect(world.tree.clearance(from: point, to: SIMD3(1e12, 0, 0), enough: 0.1, within: 10) <= 10)
        }
    }

    /// Ways of the roadmap are as free as they say.
    @Test func waysAreFree() async {
        let world = await grown.value[40], map = world.roadmap
        #expect(map.places.count > 80)
        for (from, ways) in map.ways.enumerated() {
            for way in ways {
                for step in 0...20 {
                    let point = map.places[from].position + Double(step) / 20 * (map.places[way.to].position - map.places[from].position)
                    #expect(world.tree.nearest(to: point, within: map.least * 0.7) == nil)
                }
            }
        }
    }

    /// Tissue grows toward a camera that wants to stay: it gives way smoothly and is never reached.
    @Test func itYieldsToGrowth() {
        func world(_ tip: Double) -> WorldView { straightLimb(to: tip) }
        var body = CameraBody(position: SIMD3(6, 0.05, 0), forward: SIMD3(-1, 0, 0), focusDistance: 4), frames: [(pose: CameraPose, dt: Double)] = []
        var here = world(0)
        for index in 0..<3000 {
            // Three tenths of a unit in a second, known once in a second and a half.
            if index % 45 == 0 { here = world(Double(index) / 100) }
            body.follow(.init(position: SIMD3(6, 0.05, 0), forward: SIMD3(-1, 0, 0), fovY: 0.6, focus: 4, berth: 1), in: here, for: 1.0 / 30)
            frames.append((body.pose, 1.0 / 30))
            #expect(world(Double(index) / 100).distance(to: body.position, within: 9) ?? 9 > 0.1)
        }
        let motion = Motion(frames)
        #expect(motion.speed < CameraBody.Limits.speed)
        #expect(motion.acceleration < CameraBody.Limits.acceleration)
    }

    /// It hurries off from one limb toward another that lies ahead. While the first is the nearer one it already heeds the
    /// second, so that it need not brake hard when that has become the nearest.
    @Test(arguments: [2.0, 2.4, 2.8, 3.4]) func itSeesWhatLiesAhead(gap: Double) {
        let world = limbs([(SIMD3(0, -9, 0), SIMD3(0, 9, 0)), (SIMD3(gap, -9, 0), SIMD3(gap, 9, 0))]), goal = SIMD3(gap - 0.55, 0, 0)
        var body = CameraBody(position: SIMD3(0.65, 0, 0), forward: SIMD3(1, 0, 0), focusDistance: 3.45), frames: [(pose: CameraPose, dt: Double)] = []
        body.velocity = SIMD3(0.45, 0, 0)
        for _ in 0..<600 {
            body.follow(.init(position: goal, velocity: simd_length(goal - body.position) > 0.3 ? SIMD3(0.6, 0, 0) : .zero, forward: SIMD3(1, 0, 0), fovY: 0.6, focus: 3.45, berth: 0.27), in: world, for: 1.0 / 30)
            frames.append((body.pose, 1.0 / 30))
        }
        let motion = Motion(frames)
        #expect(motion.speed <= CameraBody.Limits.speed && motion.acceleration <= CameraBody.Limits.acceleration)
        // And it arrives all the same.
        #expect(abs(body.position.x - goal.x) < 0.15)
        #expect(frames.allSatisfy { world.distance(to: $0.pose.position, within: 9) ?? 9 > 0.1 })
    }

    /// From looking steeply down on one side to steeply down on the other: around, not over the top.
    @Test func turnsKeepTheHorizon() {
        let empty = straightLimb(to: 0), down = simd_normalize(SIMD3(0, -0.8, 0.6))
        for goal in [SIMD3(0.05, -0.8, -0.6), SIMD3(-0.4, -0.7, -0.5), SIMD3(0.02, 0.7, -0.7), SIMD3(0.01, 0, -1)] {
            var body = CameraBody(position: SIMD3(0, 40, 0), forward: down, focusDistance: 10), most = 0.0
            for _ in 0..<(60 * 60) {
                body.follow(.init(position: body.position, forward: simd_normalize(goal), fovY: 0.6, focus: 10, berth: 1), in: empty, for: 1.0 / 60)
                // How far the upright of the picture is from that of the world.
                let level = SIMD3(0, 1, 0) - body.forward.y * body.forward
                most = max(most, acos(min(simd_dot(simd_normalize(level), body.up), 1)))
            }
            #expect(simd_dot(body.forward, simd_normalize(goal)) > 0.9999)
            #expect(most < 0.6)
        }
    }

    /// Turning far aside while it looks up or down: the horizon hardly leans, and still it comes around.
    @Test(arguments: [0.45, 0.55, -0.55, 0.75]) func wideTurnsDoNotLean(height: Double) {
        let empty = straightLimb(to: 0), across = (1 - height * height).squareRoot()
        var body = CameraBody(position: SIMD3(0, 40, 0), forward: SIMD3(0, height, across), focusDistance: 10), frames: [(pose: CameraPose, dt: Double)] = [], most = 0.0
        for index in 0..<(100 * 60) {
            // The goal stays ahead, twice around, and then rests.
            let turn = min(Double(index) / 60 * 0.2, 4 * .pi)
            body.follow(.init(position: body.position, forward: SIMD3(across * sin(turn), height, across * cos(turn)), fovY: 0.6, focus: 10, berth: 1), in: empty, for: 1.0 / 60)
            frames.append((body.pose, 1.0 / 60))
            most = max(most, abs(asin(simd_normalize(simd_cross(body.forward, body.up)).y)))
        }
        #expect(longestLean(frames) < 4, "seconds")
        #expect(most < 0.4)
        let motion = Motion(frames)
        #expect(motion.spin < CameraBody.Limits.spin && motion.spinUp < CameraBody.Limits.spinUp && motion.roll < CameraBody.Limits.roll)
    }

    /// From the director to the user and back, in the middle of movements.
    @Test func handsChangeWithoutAJump() async {
        let world = await grown.value[25], director = Director(seed: 14), dt = 1.0 / 60
        var frames: [CameraPose] = []
        for round in 0..<6 {
            for _ in 0..<(1500 + 700 * round) { frames.append(director.update(world: world, dt: dt)) }
            var manual = ManualCamera(taking: director.body!)
            for index in 0..<900 {
                if index == 100 { manual.orbit(right: 0.6, up: -0.3) }
                if index == 250 { manual.zoom(by: 0.5) }
                if index == 400 { manual.look(right: 0.4, up: 0.2) }
                manual.fly(right: 0, up: 0, ahead: index > 500 && index < 700 ? 1 : 0)
                frames.append(manual.update(world: world, dt: dt))
                #expect(world.distance(to: manual.body.position, within: 1) ?? 1 > 0)
            }
            director.take(over: manual.body)
        }
        // A jump would show as a speed or a turn far beyond what the hand may do.
        let motion = Motion(frames.map { ($0, dt) })
        #expect(motion.speed < 6 * CameraBody.Limits.speed)
        #expect(motion.acceleration < 14 * CameraBody.Limits.speed)
        #expect(motion.spin < 6.5 * CameraBody.Limits.spin)
        #expect(motion.spinUp < 60 * CameraBody.Limits.spinUp)
    }

    @Test func theUserGoesWhereHeWants() async {
        let world = await grown.value[25]
        var manual = ManualCamera(taking: CameraBody(position: world.center + SIMD3(0, 0, 4 * world.radius), forward: SIMD3(0, 0, -1), focusDistance: 4 * world.radius))
        func run(_ seconds: Double) { for _ in 0..<Int(seconds * 60) { _ = manual.update(world: world, dt: 1.0 / 60) } }
        manual.orbit(right: .pi / 2, up: 0)
        run(20)
        let side = simd_normalize(manual.body.position - world.center)
        #expect(simd_dot(side, SIMD3(1, 0, 0)) > 0.99)
        #expect(simd_dot(manual.body.forward, side) < -0.99)
        manual.zoom(by: 0.6)
        run(20)
        #expect(abs(simd_distance(manual.body.position, world.center) - 2.4 * world.radius) < 0.1 * world.radius)
        manual.fly(right: 0, up: 0, ahead: -1)
        run(60)
        #expect(simd_distance(manual.body.position, world.center) <= 12.1 * world.radius)
        manual.fly(right: 0, up: 0, ahead: 0)
        manual.frameWholeBody(in: world)
        run(40)
        #expect(simd_distance(manual.body.position, world.center) < 6 * world.radius)
    }
}
