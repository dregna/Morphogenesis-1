import Foundation
import simd

/// The camera in the hand of the user: around what is in view, through space, nearer and further. It
/// leads the same `CameraBody` as the director, so either takes over from the other without a jump:
///
///     var manual = ManualCamera(taking: director.body!)     // key M
///     let pose = manual.update(world: world, dt: elapsed)   // before each frame
///     director.take(over: manual.body)                      // key A
///
/// Tissue stays solid: it pushes the camera off as it does the director's.
public struct ManualCamera: Sendable {
    public private(set) var body: CameraBody
    /// Where it is led to: a place, and the way it looks from there.
    private var position: SIMD3<Double>, forward: SIMD3<Double>
    /// How far away what it turns around is, and what it is to become.
    private var reach: Double
    private var flight = SIMD3<Double>.zero
    /// What is still to be gone around what is in the middle, in radians to the right and upward, and how fast it goes. The hand is
    /// quicker than the eye may be, which has a long way to go while the gaze only turns.
    private var arc = SIMD2<Double>.zero, arcRate = SIMD2<Double>.zero
    /// Whether it still looks at what it goes or went around, from wherever it is by now.
    private var isGoingAround = false
    private var growth = Growth()
    /// How far off the whole body was shown from: further than usual if the window is narrow.
    private var wholeFrom = 0.0
    /// The side from which the whole body is shown while it grows, until the user moves on.
    private var wholeSide: SIMD3<Double>?
    /// How fast it flies: 1 is its natural pace.
    public var speed = 1.0
    /// Width of the picture over its height.
    public var aspect = 16.0 / 9

    /// The nearest and the furthest it may be zoomed, the latter relative to the body.
    static let nearest = 0.3, furthest = 12.0
    private static let briskness = 6.0

    public init(taking body: CameraBody) {
        self.body = body
        // It runs out softly.
        position = body.position + 0.5 * body.velocity
        forward = body.forward
        reach = body.focusDistance
    }

    private var pivot: SIMD3<Double> { position + reach * forward }

    /// Turns around what is in the middle, in radians: `right` moves the eye to the right, `up` upward.
    public mutating func orbit(right: Double, up: Double) {
        guard right.isFinite, up.isFinite else { return }
        wholeSide = nil
        let pivot = pivot, height = asin(min(max(forward.y, -1), 1))
        turn(right, up)
        position = pivot - reach * forward
        arc += SIMD2(right, height - asin(min(max(forward.y, -1), 1)))
        isGoingAround = true
    }

    /// Goes on along the arc, and gives the direction from there to the middle.
    private mutating func goAround(for dt: Double) -> SIMD3<Double> {
        let steps = max(Int((dt * 60).rounded(.up)), 1), h = dt / Double(steps)
        // It waits for the eye if something holds that up.
        let behind = simd_distance(body.position, pivot - reach * Self.turned(forward, by: -arc)) / max(reach, body.focusDistance)
        let fastest = 0.7 * (1 - 0.9 * smooth((behind - 0.15) / 0.35)), strongest = 1.1
        for _ in 0..<steps {
            let left = simd_length(arc), wanted = left > 1e-9 ? arc / left * min(3 * left, (1.2 * strongest * left).squareRoot(), fastest) : .zero
            let change = (wanted - arcRate) * min(h / 0.2, 1), most = strongest * h, size = simd_length(change)
            arcRate += size > most ? change * (most / size) : change
            arc -= arcRate * h
        }
        return Self.turned(forward, by: -arc)
    }

    /// The direction of the gaze after the eye has gone by so much to the right and upward.
    private static func turned(_ way: SIMD3<Double>, by arc: SIMD2<Double>) -> SIMD3<Double> {
        let height = min(max(asin(min(max(way.y, -1), 1)) - arc.y, -1.5), 1.5), around = atan2(way.x, way.z) + arc.x
        return SIMD3(sin(around) * cos(height), sin(height), cos(around) * cos(height))
    }

    private mutating func stopGoingAround() { (arc, arcRate, isGoingAround) = (.zero, .zero, false) }

    /// Turns the eye itself, in radians.
    public mutating func look(right: Double, up: Double) {
        guard right.isFinite, up.isFinite else { return }
        wholeSide = nil
        stopGoingAround()
        turn(-right, -up)
    }

    private mutating func turn(_ right: Double, _ up: Double) {
        forward = simd_normalize(simd_quatd(angle: right, axis: SIMD3(0, 1, 0)).act(forward))
        // Not quite up to the vertical, where left and right would change places.
        let height = asin(min(max(forward.y, -1), 1)), goal = min(max(height - up, -1.5), 1.5)
        let side = simd_cross(forward, SIMD3(0, 1, 0))
        guard simd_length(side) > 1e-6 else { return }
        forward = simd_normalize(simd_quatd(angle: goal - height, axis: simd_normalize(side)).act(forward))
    }

    /// Goes nearer for a factor below 1, and further for one above.
    public mutating func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        wholeSide = nil
        let pivot = pivot
        reach = max(reach * factor, Self.nearest)
        position = pivot - reach * forward
    }

    /// Flies while a key is held: shares from -1 to 1 of full speed to the right, upward and forward. Zero stops.
    public mutating func fly(right: Double, up: Double, ahead: Double) {
        let wanted = SIMD3(right, up, ahead)
        guard simd_length(wanted).isFinite else { return }
        flight = clamped(wanted, to: 1)
        if simd_length(flight) > 0 { wholeSide = nil }
    }

    /// Shows the whole body, all of it, from the side where it is, though never from steeply above or below. It is kept in the picture
    /// while it grows, until the user moves on. A flight ends with it, also if its key is still held.
    public mutating func frameWholeBody(in world: WorldView, aspect: Double = 16.0 / 9) {
        flight = .zero
        stopGoingAround()
        let way = body.position - world.center, level = SIMD3(way.x, 0, way.z), side = simd_length(level) > 1e-6 ? simd_normalize(level) : SIMD3(0, 0, 1)
        let height = min(max(way.y / max(simd_length(way), 1e-6), -0.7), 0.7), direction = (1 - height * height).squareRoot() * side + SIMD3(0, height, 0)
        (self.aspect, wholeSide) = (aspect, direction)
        keepWhole(in: world, share: 1)
    }

    /// Goes this share of the way to where the whole body is in the picture.
    private mutating func keepWhole(in world: WorldView, share: Double) {
        guard let wholeSide else { return }
        let view = WholeView(world: world, aspect: aspect, fovY: body.fovY, share: 0.9).view(from: wholeSide)
        // As it will be when the eye has come there, which follows by a second and somewhat more.
        let growth = growth.ahead(by: 1.4), eye = world.center + growth.shift + growth.factor * (view.eye - world.center)
        wholeFrom = simd_distance(eye, world.center)
        position += share * (eye - position)
        reach += share * (growth.factor * simd_distance(view.eye, view.subject) - reach)
        forward = -wholeSide
    }

    public mutating func update(world: WorldView, dt: Double) -> CameraPose {
        guard dt.isFinite, dt > 0 else { return body.pose }
        let dt = min(dt, Director.longestFrame)
        growth.see(world, after: dt)
        // Without a jolt whenever there is news of it.
        keepWhole(in: world, share: 1 - exp(-dt))
        let furthest = max(Self.furthest * world.radius, 1.05 * wholeFrom, 1.5 * world.remoteness)
        reach = min(reach, furthest)
        let side = simd_cross(forward, SIMD3(0, 1, 0)), right = simd_length(side) > 1e-6 ? simd_normalize(side) : body.right
        let speed = 0.5 * max(reach, 0.5) * (speed.isFinite ? min(max(speed, 0.1), 4) : 1), move = flight.x * right + flight.y * SIMD3(0, 1, 0) + flight.z * forward
        position += speed * dt * move
        // Neither so far off that the body is lost, nor ahead of the camera by more than it can follow.
        let isOut = simd_distance(position, world.center) > furthest
        position = world.center + clamped(position - world.center, to: furthest)
        if simd_length(flight) > 0 { position = body.position + clamped(position - body.position, to: 0.8 * max(reach, body.focusDistance)) }
        // Left before tissue that bars its way it does not go on pressing against it.
        let hard = CameraBody.hardBerth(focus: body.focusDistance)
        if simd_length(flight) == 0, wholeSide == nil, !isGoingAround, world.tree.nearest(to: body.position, within: 1.5 * hard) != nil {
            position += (body.position - position) * (1 - exp(-3 * dt))
        }
        var (goal, gaze, rate) = (position, forward, isOut ? .zero : speed * move)
        if isGoingAround {
            let way = goAround(for: dt), next = Self.turned(way, by: 0.01 * arcRate)
            goal = pivot - reach * way
            rate -= reach * (next - way) / 0.01
            // At the middle, from where the eye will be when the gaze has come around.
            let sight = pivot - body.position - 0.35 * body.velocity
            if simd_length(sight) > 0.1 * reach { gaze = simd_normalize(sight) }
            if simd_length(arc) < 1e-3, simd_length(arcRate) < 1e-3, simd_dot(gaze, forward) > 0.9999 { stopGoingAround() }
        }
        let aim = CameraBody.Aim(position: goal, velocity: rate, forward: gaze, fovY: body.fovY, focus: sharp(in: world),
                                 berth: 2 * hard, briskness: Self.briskness, carriesHorizon: true, isNear: isGoingAround)
        body.follow(aim, in: world, for: dt)
        return body.pose
    }

    /// In focus is what the middle of the picture shows, if anything.
    private func sharp(in world: WorldView) -> Double {
        world.tree.cast(from: body.position, along: body.forward, within: 1.5 * reach).limb?.distance ?? reach
    }
}
