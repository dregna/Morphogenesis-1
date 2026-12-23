import Testing
import simd
@testable import MorphoCamera

/// Asked for the whole body by the user, it shows all of it (SPEC §26).
@Suite struct WholeTests {
    private static let aspects = [0.3, 0.6, 1, 16.0 / 9, 3.5]

    /// A round body, a tall and slender one, a long one that lies, and one that comes toward the eye.
    private func bodies() async -> [WorldView] {
        let ball = (0..<24).map { index in (SIMD3<Double>.zero, 12 * evenDirection(index, of: 24)) }
        return [await grown.value[10], await grown.value[59], limbs(ball), limbs([(SIMD3(0, -30, 0), SIMD3(1, 30, 2))]), straightLimb(to: 25), limbs([(SIMD3(-3, 0, -20), SIMD3(2, 4, 25))])]
    }

    @Test func fromAnySideAndInAnyWindow() async {
        for (index, world) in await bodies().enumerated() {
            for aspect in Self.aspects {
                for side in 0..<24 {
                    let direction = evenDirection(side, of: 24), whole = WholeView(world: world, aspect: aspect, fovY: 0.6, share: 0.9), view = whole.view(from: direction)
                    let forward = simd_normalize(view.subject - view.eye), up = simd_normalize(SIMD3(0, 1, 0) - forward.y * forward)
                    let reach = world.reach(in: CameraPose(position: view.eye, forward: forward, up: up, fovY: 0.6, focusDistance: 1, aperture: 0), aspect: aspect)
                    #expect(reach < 0.901, "body \(index), \(aspect), \(side)")
                    // No farther off than it has to be, unless it would come too near to what reaches out toward it.
                    let gap = simd_distance(view.eye, view.subject) - world.hull.map { simd_dot($0 - view.subject, direction) }.max()!
                    #expect(reach > 0.899 || gap < 0.1 * world.radius + 1.001, "body \(index), \(aspect), \(side)")
                }
            }
        }
    }

    @Test func byHand() async {
        for (index, world) in await bodies().enumerated() {
            for aspect in Self.aspects {
                for way in [SIMD3(1.0, 0.2, 0.3), SIMD3(-0.2, 0.95, 0.1), SIMD3(0.1, -0.3, -1)] {
                    let forward = simd_normalize(-way)
                    var manual = ManualCamera(taking: CameraBody(position: world.center - 1.4 * world.radius * forward, forward: forward, focusDistance: world.radius))
                    manual.frameWholeBody(in: world, aspect: aspect)
                    for _ in 0..<1800 { _ = manual.update(world: world, dt: 1.0 / 30) }
                    let reach = world.reach(in: manual.body.pose, aspect: aspect)
                    #expect(reach < 0.97 && reach > 0.55, "body \(index), \(aspect), \(way): \(reach)")
                }
            }
        }
    }

    /// A young body soon grows out of a picture that stands still. It is followed until the user moves on.
    @Test(arguments: [0.6, 16.0 / 9])
    func byHandWhileItGrows(aspect: Double) async {
        let worlds = await grown.value
        var manual = ManualCamera(taking: CameraBody(position: worlds[5].center + SIMD3(0, 0, 3 * worlds[5].radius), forward: SIMD3(0, 0, -1), focusDistance: worlds[5].radius))
        manual.frameWholeBody(in: worlds[5], aspect: aspect)
        for frame in 0..<Int(80 * 30) {
            let world = worlds[min(5 + frame / 60, worlds.count - 1)], pose = manual.update(world: world, dt: 1.0 / 30)
            if frame > 150 { #expect(world.reach(in: pose, aspect: aspect) < 1, "\(frame)") }
        }
        // What the user does then is not undone.
        manual.zoom(by: 0.5)
        for _ in 0..<600 { _ = manual.update(world: worlds.last!, dt: 1.0 / 30) }
        #expect(worlds.last!.reach(in: manual.body.pose, aspect: aspect) > 1.2)
    }

    /// Also while it grows, and for as long as the camera stays.
    @Test(arguments: [0.4, 1, 16.0 / 9, 3])
    func byItself(aspect: Double) async {
        let worlds = await grown.value
        for (seed, bodies) in [(1, Array(worlds)), (2, Array(worlds)), (3, [limbs([(SIMD3(0, -30, 0), SIMD3(1, 30, 2))])]), (4, [straightLimb(to: 25)])] {
            let director = Director(seed: UInt64(seed))
            director.aspect = aspect
            var stayed = 0, worst = 0.0
            for frame in 0..<Int(300 * 30) {
                let world = bodies[min(frame / 150, bodies.count - 1)]
                if frame == 40 * 30 { director.frameWholeBody() }
                let pose = director.update(world: world, dt: 1.0 / 30)
                guard let shot = director.state.shot, shot.isOrdered == true, shot.isStaying else { continue }
                stayed += 1
                if shot.elapsed > 3 { worst = max(worst, world.reach(in: pose, aspect: aspect)) }
            }
            #expect(stayed > 8 * 30, "seed \(seed): \(stayed) frames")
            #expect(worst < 1, "seed \(seed): \(worst)")
        }
    }

    /// While a key for flying is held, W is the later wish: the flight ends, and only another key begins one again.
    @Test func aKeyThatIsHeldDoesNotPullAgainstTheWhole() async {
        let world = await grown.value[59], start = CameraBody(position: world.center + SIMD3(0, 0, 0.5 * world.radius), forward: SIMD3(0, 0, 1), focusDistance: 0.5 * world.radius)
        func whole(isFlying: Bool) -> CameraPose {
            var manual = ManualCamera(taking: start)
            if isFlying { manual.fly(right: 1, up: 0, ahead: 0) }
            for _ in 0..<30 { _ = manual.update(world: world, dt: 1.0 / 30) }
            manual.frameWholeBody(in: world)
            for _ in 0..<900 { _ = manual.update(world: world, dt: 1.0 / 30) }
            #expect(world.reach(in: manual.body.pose, aspect: 16.0 / 9) < 0.97)
            #expect(simd_length(manual.body.velocity) < 0.005 * manual.body.focusDistance)
            manual.fly(right: 0, up: 0, ahead: 1)
            for _ in 0..<60 { _ = manual.update(world: world, dt: 1.0 / 30) }
            #expect(world.reach(in: manual.body.pose, aspect: 16.0 / 9) > 1)
            return manual.body.pose
        }
        _ = whole(isFlying: false)
        _ = whole(isFlying: true)
    }

    /// Something grows across the way to the whole that the user asked for. What leads around it is still the user's wish.
    @Test(arguments: [UInt64(1), 2, 3, 4, 5, 6])
    func theWishOutlastsADetour(seed: UInt64) {
        let ball = (0..<24).map { index in (SIMD3<Double>.zero, 12 * evenDirection(index, of: 24)) }, world = limbs(ball), director = Director(seed: seed)
        var frame = 0
        func goOn(in world: WorldView, until isDone: () -> Bool) -> Bool {
            for _ in 0..<(400 * 30) {
                if isDone() { return true }
                frame += 1
                _ = director.update(world: world, dt: 1.0 / 30)
            }
            return false
        }
        // First something of its own, so that there is a way to go.
        #expect(goOn(in: world) { director.state.shot.map { $0.key.kind != .body && $0.isStaying } ?? false })
        director.frameWholeBody()
        #expect(goOn(in: world) { director.state.shot.map { $0.isOrdered == true && !$0.isStaying && $0.along > 0.15 * $0.travel.length } ?? false })
        guard let shot = director.state.shot, shot.isOrdered == true else { return }
        let ahead = shot.travel.place(at: 0.75 * shot.travel.length), side = perpendicular(to: ahead.tangent)
        let barred = limbs(ball + [(ahead.point - 3 * side, ahead.point + 3 * side)], tick: 2)
        _ = director.update(world: barred, dt: 1.0 / 30)
        guard director.state.shot?.barrier != nil else { return }
        var hasTurned = false, last = shot.travel
        #expect(goOn(in: barred) {
            if let now = director.state.shot, !now.isStaying, now.travel.points.last != last.points.last || now.elapsed < 0.1 { (hasTurned, last) = (true, now.travel) }
            return director.state.shot!.isStaying
        })
        #expect(hasTurned && director.isShowingWhole, "seed \(seed)")
    }
}
