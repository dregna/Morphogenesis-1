import Foundation
import simd
import Testing
@testable import MorphoCamera
@testable import MorphoCore

/// The camera in the hand of the user does not lose the organism.
@Suite struct HandTests {
    /// Where a point is in the picture: its middle is zero, its edges are at 1.
    private static func place(_ point: SIMD3<Double>, in pose: CameraPose, aspect: Double = 16.0 / 9) -> SIMD2<Double> {
        let offset = point - pose.position, ahead = simd_dot(offset, pose.forward), half = tan(pose.fovY / 2)
        guard ahead > 0 else { return SIMD2(repeating: .infinity) }
        return SIMD2(simd_dot(offset, simd_cross(pose.forward, pose.up)) / aspect, simd_dot(offset, pose.up)) / (half * ahead)
    }

    private static func lean(of pose: CameraPose) -> Double {
        asin(min(max(simd_cross(pose.forward, pose.up).y / max(1 - pose.forward.y * pose.forward.y, 1e-9).squareRoot(), -1), 1))
    }

    private static func newborn(seconds: Double) -> WorldView {
        let organism = Organism(seed: 7, config: .standard)
        organism.advance(ticks: Int(seconds * 10))
        return WorldView(of: organism)
    }

    /// Goes around by the hand as the application passes it on: 20 drags in 0.6 s, a turn and a third of a right angle and more.
    @Test(arguments: [-65.0, -35, 0, 20, 50, 75])
    func draggingKeepsTheBodyInThePicture(height: Double) async {
        let worlds = [await grown.value[25], await grownNow.value[59], Self.newborn(seconds: 20), Self.newborn(seconds: 90), straightLimb(to: 25)]
        for (index, world) in worlds.enumerated() {
            for lean in [-0.6, 0, 0.25, 1.2] {
                for (right, up) in [(0.116, 0.0), (-0.116, 0.03), (0.02, -0.08), (0.02, 0.08)] {
                    let e = height * .pi / 180, away = SIMD3(0.3 * cos(e), sin(e), cos(e) * 0.91.squareRoot()), forward = -simd_normalize(away)
                    let distance = 5 * world.span, level = simd_normalize(SIMD3(0, 1, 0) - forward.y * forward)
                    let up0 = cos(lean) * level + sin(lean) * simd_cross(forward, level)
                    var manual = ManualCamera(taking: CameraBody(position: world.center - distance * forward, forward: forward, up: up0, focusDistance: distance))
                    var worst = 0.0, last = SIMD2(0.0, 0.0), frames: [CameraPose] = []
                    for frame in 0..<240 {
                        if frame < 20 { manual.orbit(right: right, up: up) }
                        let pose = manual.update(world: world, dt: 1.0 / 30)
                        last = Self.place(world.center, in: pose)
                        worst = max(worst, abs(last.x), abs(last.y))
                        frames.append(pose)
                    }
                    let what: Comment = "body \(index), \(height)°, lean \(lean), \(right) and \(up): worst \(worst), at last \(last)"
                    #expect(worst < 0.8, what)
                    #expect(simd_length(last) < 0.1, what)
                    // It has gone around, and as fast as before.
                    #expect(simd_dot(simd_normalize(world.center - frames[80].position), forward) < 0.75 || abs(right) < 0.1 || abs(height) > 60, what)
                    let end = frames.last!
                    // The horizon is righted meanwhile, and level in the end.
                    #expect(abs(end.forward.y) > 0.85 || abs(Self.lean(of: end)) < max(0.1, 0.75 * abs(lean)), what)
                    for _ in 0..<900 { _ = manual.update(world: world, dt: 1.0 / 30) }
                    let after = manual.update(world: world, dt: 1.0 / 30)
                    if abs(after.forward.y) < 0.85 { #expect(abs(Self.lean(of: after)) < 0.03, "\(Self.lean(of: end)) and then \(Self.lean(of: after))") }
                    let motion = Motion(frames.map { ($0, 1.0 / 30) })
                    #expect(motion.speed < 6 * CameraBody.Limits.speed && motion.spin < 6.5 * CameraBody.Limits.spin, what)
                }
            }
        }
    }

    /// What came of it when the hand drags and flies: how far from the middle of the picture the body was at worst and at last, and how many
    /// seconds after the last touch the eye was at rest, by a hundredth of the distance and of a radian.
    private struct Outcome {
        var worst = 0.0, last = 0.0, rest = 0.0, frames: [CameraPose] = []
    }

    /// From five radii off, 20 degrees up. `act` is asked before each of the frames, 30 a second, and `touch` is the last in which it does something.
    private static func led(_ world: WorldView, touch: Int, frames: Int = 750, _ act: (Int, inout ManualCamera) -> Void) -> Outcome {
        let away = SIMD3(0.28, 0.34, 0.9), forward = -simd_normalize(away), distance = 5 * world.radius
        var manual = ManualCamera(taking: CameraBody(position: world.center - distance * forward, forward: forward, focusDistance: distance)), outcome = Outcome()
        for frame in 0..<frames {
            act(frame, &manual)
            let pose = manual.update(world: world, dt: 1.0 / 30), place = place(world.center, in: pose)
            outcome.last = max(abs(place.x), abs(place.y))
            outcome.worst = max(outcome.worst, outcome.last)
            outcome.frames.append(pose)
        }
        let end = outcome.frames.last!
        let moving = outcome.frames.lastIndex { simd_distance($0.position, end.position) > 0.01 * distance || simd_dot($0.forward, end.forward) < cos(0.01) } ?? 0
        outcome.rest = Double(moving - touch) / 30
        return outcome
    }

    private static func bodies() async -> [WorldView] { [await grown.value[25], await grownNow.value[59], newborn(seconds: 20), newborn(seconds: 90)] }

    /// The quick drag of the trial, 2.33 radians in two thirds of a second, and a flight of a second: a while after it, at once, and during it.
    @Test(arguments: [("a while after", 65, 1.0), ("at once", 20, 1.0), ("at once, back", 20, -1.0), ("meanwhile", 0, 1.0), ("meanwhile, slowly", 0, 0.5)])
    func draggingAndFlyingKeepsTheBodyInThePicture(when: String, start: Int, ahead: Double) async {
        for (index, world) in await Self.bodies().enumerated() {
            for up in [0.0, 0.02, -0.03] {
                let found = Self.led(world, touch: max(start + 30, 20)) { frame, manual in
                    if frame == start { manual.fly(right: 0, up: 0, ahead: ahead) }
                    if frame < 20 { manual.orbit(right: 0.1165, up: up) }
                    if frame == start + 30 { manual.fly(right: 0, up: 0, ahead: 0) }
                }
                let what: Comment = "body \(index), \(when), up \(up): worst \(found.worst), at last \(found.last), rest after \(found.rest) s"
                #expect(found.worst < 0.35, what)
                #expect(found.last < 0.05, what)
                #expect(found.rest < 3.8, what)
                // It has taken one somewhere, and that is not given back.
                let distance = simd_distance(found.frames.last!.position, world.center) / (5 * world.radius)
                #expect(ahead > 0 ? distance < (ahead < 1 ? 0.85 : 0.7) : distance > 1.4, "\(distance) of the way")
                let motion = Motion(found.frames.map { ($0, 1.0 / 30) })
                #expect(motion.speed < 6 * CameraBody.Limits.speed && motion.acceleration < 14 * CameraBody.Limits.speed && motion.spin < 6.5 * CameraBody.Limits.spin, "\(motion)")
            }
        }
    }

    /// The key held on during and after a drag leads past the body, as it does without one.
    @Test func aFlightGoesOnAfterADrag() async {
        for (index, world) in await Self.bodies().enumerated() {
            let found = Self.led(world, touch: 260) { frame, manual in
                if frame < 20 { manual.orbit(right: 0.1165, up: 0) }
                if frame == 20 { manual.fly(right: 0, up: 0.3, ahead: 0.9) }
                if frame == 260 { manual.fly(right: 0, up: 0, ahead: 0) }
            }
            // The last frame in which it flew.
            let letGo = found.frames[259], end = found.frames.last!, distance = 5 * world.radius
            // Still under way in the last second of it, and nothing of that is given back.
            #expect(simd_distance(found.frames[230].position, letGo.position) > 0.2 * distance, "body \(index)")
            #expect(simd_dot(end.position - letGo.position, letGo.forward) > -0.01 * distance, "body \(index)")
            #expect(simd_dot(world.center - end.position, end.forward) < 0, "body \(index) is behind")
        }
    }

    /// However far the hand has drawn, the eye is there soon after. The limits are what it reached, and somewhat more.
    @Test(arguments: [(0.3, 0.9), (0.8, 2.1), (2.33, 3.4), (6.0, 3.4)])
    func aDragIsSoonOver(size: Double, limit: Double) async {
        for (index, world) in await Self.bodies().enumerated() {
            for way in [SIMD2(1.0, 0), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(0, -1), SIMD2(0.8, 0.6)] {
                for isReversed in [false, true] {
                    let step = size / 20 * way
                    let found = Self.led(world, touch: isReversed ? 40 : 20) { frame, manual in
                        if frame < 20 { manual.orbit(right: step.x, up: step.y) } else if isReversed, frame < 40 { manual.orbit(right: -step.x, up: -step.y) }
                    }
                    let what: Comment = "body \(index), \(way), reversed \(isReversed): rest after \(found.rest) s, worst \(found.worst), at last \(found.last)"
                    #expect(found.rest < limit + (isReversed ? 0.4 : 0), what)
                    #expect(found.worst < 0.35 && found.last < 0.02, what)
                }
            }
        }
    }

    /// A look aside while the eye still goes around: it arrives where it would have, and the body stands aside by as much as was asked.
    @Test func lookingAsideDuringADragKeepsTheArc() async {
        for (index, world) in await Self.bodies().enumerated() {
            func run(_ look: Double) -> Outcome {
                Self.led(world, touch: 30) { frame, manual in
                    if frame < 20 { manual.orbit(right: 0.1165, up: 0) }
                    if frame == 30 { manual.look(right: look, up: 0) }
                }
            }
            let found = run(0.1), plain = run(0), aside = acos(simd_dot(found.frames.last!.forward, plain.frames.last!.forward))
            #expect(found.worst < 0.4, "body \(index): \(found.worst)")
            #expect(simd_distance(found.frames.last!.position, plain.frames.last!.position) < 0.05 * world.radius, "body \(index)")
            #expect(abs(aside - 0.1 * cos(asin(plain.frames.last!.forward.y))) < 0.01, "body \(index): \(aside)")
        }
    }

    /// W while the eye still goes around.
    @Test func showingTheWholeBodyDuringADragDoesNotLoseIt() async {
        for (index, world) in await Self.bodies().enumerated() {
            let found = Self.led(world, touch: 30) { frame, manual in
                if frame < 20 { manual.orbit(right: 0.1165, up: 0) }
                if frame == 30 { manual.frameWholeBody(in: world) }
            }
            #expect(found.worst < 0.5, "body \(index): \(found.worst)")
            #expect(world.reach(in: found.frames.last!, aspect: 16.0 / 9) < 0.95, "body \(index)")
        }
    }

    /// What a flight took from the distance before W is not given back by one after it, so that the next drag goes around the body, not past it.
    @Test(arguments: [0.3, 0.5]) func whatWasFlownBeforeTheWholeBodyIsForgotten(gently: Double) async {
        for (index, world) in await Self.bodies().enumerated() {
            func run(isFirst: Bool) -> Outcome {
                Self.led(world, touch: 340) { frame, manual in
                    if isFirst, frame < 20 { manual.orbit(right: 0.1165, up: 0) }
                    if isFirst, frame == 20 { manual.fly(right: 0, up: 0, ahead: 1) }
                    if frame == 50 { manual.fly(right: 0, up: 0, ahead: 0) }
                    if frame == 110 { manual.frameWholeBody(in: world) }
                    if frame == 230 { manual.fly(right: 0, up: 0, ahead: gently) }
                    if frame == 290 { manual.fly(right: 0, up: 0, ahead: 0) }
                    if frame >= 320, frame < 340 { manual.orbit(right: 0.1165, up: 0) }
                }
            }
            let found = run(isFirst: true), plain = run(isFirst: false)
            #expect(found.last < 0.95 && found.last < plain.last + 0.1, "body \(index): at last \(found.last), and \(plain.last) without the first drag and flight")
        }
    }

    /// Among limbs, where one of them often bars the way around: it is never touched, what is in the middle stays in the picture, and the eye comes to rest.
    @Test func draggingAmongLimbsTouchesNone() async {
        let world = await grownNow.value[59]
        var random = RandomStream(seed: 3, label: "test"), tried = 0, moving = 0
        for _ in 0..<250 {
            let around = random.range(0, 2 * .pi), height = random.range(-1, 1), distance = random.range(0.25, 0.85) * world.radius
            let away = SIMD3(sin(around) * cos(height), sin(height), cos(around) * cos(height)), eye = world.center + distance * away
            let step = SIMD2(random.range(-0.2, 0.2), random.range(-0.05, 0.05))
            guard world.distance(to: eye, within: 5) ?? 5 > 1 else { continue }
            tried += 1
            var manual = ManualCamera(taking: CameraBody(position: eye, forward: -away, focusDistance: 0.7 * distance))
            let middle = eye - 0.7 * distance * away
            var least = 5.0, worst = 0.0, last = eye, way = 0.0
            for frame in 0..<900 {
                if frame < 20 { manual.orbit(right: step.x, up: step.y) }
                let pose = manual.update(world: world, dt: 1.0 / 30), place = Self.place(middle, in: pose)
                (least, worst) = (min(least, world.distance(to: pose.position, within: 5) ?? 5), max(worst, abs(place.x), abs(place.y)))
                if frame > 750 { way += simd_distance(last, pose.position) }
                last = pose.position
            }
            #expect(least > 0, "\(around), \(height), \(distance), \(step): \(least)")
            #expect(worst < 1, "\(around), \(height), \(distance), \(step): \(worst)")
            if way > 0.02 * distance { moving += 1 }
        }
        #expect(tried > 150 && moving == 0, "\(moving) of \(tried) still move after 25 s")
    }

    /// Taken over from the director wherever it is: what was in the middle stays there, or at least in the picture.
    @Test(arguments: [false, true])
    func whatWasInTheMiddleStaysThere(isNow: Bool) async {
        let world = await (isNow ? grownNow : grown).value[40], director = Director(seed: 5)
        for round in 0..<12 {
            for _ in 0..<(30 * 47) { _ = director.update(world: world, dt: 1.0 / 30) }
            let body = director.body!, middle = body.position + body.focusDistance * body.forward
            var manual = ManualCamera(taking: body), worst = 0.0
            for frame in 0..<150 {
                if frame < 20 { manual.orbit(right: 0.116, up: 0) }
                let place = Self.place(middle, in: manual.update(world: world, dt: 1.0 / 30))
                worst = max(worst, abs(place.x), abs(place.y))
            }
            #expect(worst < 1, "round \(round): \(worst)")
        }
    }

    /// A newborn soon grows out of a picture that is made for its present size. After W it does not, in the time that the application gives
    /// it: by hand, and by the director.
    @Test(arguments: [7, 1, 4, 396631521], [false, true])
    func allOfANewbornStaysInThePictureWhileItGrows(seed: Int, isByHand: Bool) {
        for age in [15, 40, 75, 130] {
            let organism = Organism(seed: UInt64(seed), config: .standard), observer = WorldObserver(), director = Director(seed: UInt64(seed)), dt = 1.0 / 30
            organism.advance(ticks: age * 10)
            var world = WorldView(observer.look(at: organism)), truth = world, time = TemporalDirector(rate: 3), pending = 0.0, manual: ManualCamera?
            var worst = 0.0, sum = 0.0, count = 0.0, frames: [(pose: CameraPose, dt: Double)] = [], since = 0
            for index in 0..<(isByHand ? 1200 : 2700) {
                if index == 150 {
                    if isByHand { manual = ManualCamera(taking: director.body!); manual!.frameWholeBody(in: world) } else { director.frameWholeBody() }
                }
                let seen = manual.map { Observation(behaviour: .discover, scale: $0.body.focusDistance / world.radius, bodyRadius: world.radius, isRare: false) } ?? director.observation(of: world)
                pending += time.advance(for: seen, mode: .cinematic, dt: dt) * dt
                let ticks = Int(pending / 0.1)
                if ticks > 0 { organism.advance(ticks: ticks); pending -= Double(ticks) * 0.1 }
                // What the camera knows is up to a second and a half old; what counts is what is there.
                if index % 15 == 0 { truth = WorldView(observer.look(at: organism)) }
                if index % Int(WorldObserver.interval * 30) == 0 { world = truth }
                let pose = manual?.update(world: world, dt: dt) ?? director.update(world: world, dt: dt)
                since = isByHand ? (index > 150 ? since + 1 : 0) : director.isShowingWhole ? since + 1 : 0
                guard since > 0 else { continue }
                frames.append((pose, dt))
                // It has to come there first.
                if since > 120 {
                    let reach = truth.reach(in: pose, aspect: 16.0 / 9)
                    (worst, sum, count) = (max(worst, reach), sum + reach, count + 1)
                }
            }
            #expect(count > 100, "from \(age) s: \(count)")
            #expect(worst < 1, "from \(age) s: \(worst)")
            #expect(sum / count < 0.95 && (sum / count > 0.45 || count < 200), "from \(age) s: \(sum / count) on average")
            if isByHand {
                let motion = Motion(Array(frames.dropFirst(150)))
                #expect(motion.acceleration < 0.25, "from \(age) s: \(motion)")
            }
        }
    }

    /// By which the trial knows where in the picture to look for a small body.
    @Test func thePlaceOfTheBodyInThePicture() {
        let world = Self.newborn(seconds: 40), eye = world.center + SIMD3(0, 0, 40)
        func pose(toward side: Double) -> CameraPose { CameraBody(position: eye, forward: SIMD3(side, 0, -1), focusDistance: 40).pose }
        let middle = world.place(in: pose(toward: 0), aspect: 2)!, right = world.place(in: pose(toward: -0.1), aspect: 2)!
        #expect(simd_distance((middle.low + middle.high) / 2, SIMD2(0.5, 0.5)) < 1e-9)
        #expect(right.low.x > middle.low.x && abs(right.low.y - middle.low.y) < 0.01)
        #expect(world.place(in: pose(toward: 3), aspect: 2) == nil)
        #expect(world.place(in: CameraBody(position: eye, forward: SIMD3(0, 0, 1), focusDistance: 40).pose, aspect: 2) == nil)
        var manual = ManualCamera(taking: CameraBody(position: eye, forward: SIMD3(0, 0, -1), focusDistance: 40))
        manual.frameWholeBody(in: world, aspect: 2)
        var last = manual.body.pose
        for _ in 0..<600 { last = manual.update(world: world, dt: 1.0 / 30) }
        #expect(abs(simd_distance(last.position, world.center) / world.wholeDistance(from: last, aspect: 2) - 1) < 0.02)
    }
}
