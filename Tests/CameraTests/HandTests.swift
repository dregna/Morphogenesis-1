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
