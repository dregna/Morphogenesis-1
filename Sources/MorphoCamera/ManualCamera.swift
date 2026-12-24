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
    /// How far it was told meanwhile to look past that, to the right and upward: where it looks when it has gone around.
    private var aside = SIMD2<Double>.zero
    /// By how much a flight has brought it nearer to what it went around, as the logarithm of the distance.
    private var neared = 0.0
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
    /// The most in radians that is left to be gone around when the hand rests, so that the eye does so soon after. A quicker hand slips.
    static let longestArc = 1.6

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
        if !isGoingAround, flight == .zero { neared = 0 }
        let pivot = pivot, way = Self.turned(forward, by: -arc)
        arc += SIMD2(right, up)
        // Not over the top.
        arc.y = Self.height(way) - Self.height(Self.turned(way, by: arc))
        // Less if it has first to turn back.
        let left = max(simd_length(arc), 1e-9)
        arc *= min((Self.longestArc + min(simd_dot(arcRate, arc) / left, 0)) / left, 1)
        forward = Self.turned(way, by: arc)
        position = pivot - reach * forward
        isGoingAround = true
    }

    /// Goes on along the arc, and gives the direction from there to the middle.
    private mutating func goAround(for dt: Double) -> (way: SIMD3<Double>, rate: SIMD2<Double>) {
        let steps = max(Int((dt * 60).rounded(.up)), 1), h = dt / Double(steps), far = max(reach, body.focusDistance)
        // It waits for the eye if something holds that up.
        let behind = simd_distance(body.position, pivot - reach * Self.turned(forward, by: -arc)) / far
        let fastest = 0.77 * (1 - 0.9 * smooth((behind - 0.15) / 0.35)), strongest = 0.8 * min(body.focusDistance / far, 1)
        var pull = SIMD2<Double>.zero
        for _ in 0..<steps {
            let left = simd_length(arc), wanted = left > 1e-9 ? arc / left * min(3 * left, (1.2 * strongest * left).squareRoot(), fastest) : .zero
            let change = (wanted - arcRate) * min(h / 0.2, 1), most = strongest * h, size = simd_length(change)
            pull = (size > most ? change * (most / size) : change) / h
            arcRate += pull * h
            arc -= arcRate * h
        }
        return (Self.turned(forward, by: -arc), arcRate + 0.2 * pull)
    }

    private static func height(_ way: SIMD3<Double>) -> Double { asin(min(max(way.y, -1), 1)) }

    /// The direction of the gaze after the eye has gone by so much to the right and upward.
    private static func turned(_ way: SIMD3<Double>, by arc: SIMD2<Double>) -> SIMD3<Double> {
        let height = min(max(height(way) - arc.y, -1.5), 1.5), around = atan2(way.x, way.z) + arc.x
        return SIMD3(sin(around) * cos(height), sin(height), cos(around) * cos(height))
    }

    /// From here on it looks where it was told to.
    private mutating func stopGoingAround() {
        if aside != .zero { forward = Self.turned(forward, by: aside) }
        (arc, arcRate, aside, isGoingAround) = (.zero, .zero, .zero, false)
    }

    /// Turns the eye itself, in radians.
    public mutating func look(right: Double, up: Double) {
        guard right.isFinite, up.isFinite else { return }
        wholeSide = nil
        // Where it goes around something, it does so to the end, and only the gaze leaves that.
        let from = isGoingAround ? Self.turned(forward, by: aside) : forward, to = Self.turned(from, by: SIMD2(-right, -up))
        if isGoingAround { aside += SIMD2(-right, Self.height(from) - Self.height(to)) } else { forward = to }
    }

    /// Goes nearer for a factor below 1, and further for one above.
    public mutating func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        wholeSide = nil
        let pivot = pivot
        neared = 0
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
        // The distance is a new one, of which no flight has taken anything.
        neared = 0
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
        let way = isGoingAround ? Self.turned(forward, by: -arc) : forward, seen = isGoingAround ? Self.turned(way, by: aside) : forward
        let side = simd_cross(seen, SIMD3(0, 1, 0)), right = simd_length(side) > 1e-6 ? simd_normalize(side) : body.right
        let speed = 0.5 * max(reach, 0.5) * (speed.isFinite ? min(max(speed, 0.1), 4) : 1)
        let move = speed * (flight.x * right + flight.y * SIMD3(0, 1, 0) + flight.z * seen), isFlying = simd_length(flight) > 0
        // Of what it goes around.
        var drift = move
        if isFlying, isGoingAround {
            // It comes nearer to that, which so stays in the middle; but a flight that goes on goes past it.
            let before = reach, most = 0.7, next = min(max(neared - log(max(1 - dt * simd_dot(move, way) / reach, 0.1)), -most), most)
            reach = max(reach * exp(neared - next), Self.nearest)
            neared = next
            drift -= (before - reach) / dt * way
            position += (before - reach) * forward
        } else if isFlying {
            // Now that it does not show, what is in the middle is let go ahead again, as far off as it was.
            let next = neared * exp(-dt)
            reach *= exp(neared - next)
            neared = next
        }
        position += dt * drift
        // Neither so far off that the body is lost, nor ahead of the camera by more than it can follow.
        let isOut = simd_distance(position, world.center) > furthest
        position = world.center + clamped(position - world.center, to: furthest)
        if isFlying {
            // Where it should be by now, which on an arc is not yet at its end.
            let here = pivot - reach * way
            position += body.position + clamped(here - body.position, to: 0.8 * max(reach, body.focusDistance)) - here
        }
        // Left before tissue that bars its way it does not go on pressing against it.
        let hard = CameraBody.hardBerth(focus: body.focusDistance)
        let isBarred = !isFlying && wholeSide == nil && world.tree.nearest(to: body.position, within: 1.5 * hard) != nil
        if isBarred, isGoingAround, simd_length(body.velocity) < 0.03 * reach, simd_distance(body.position, pivot - reach * way) > 0.05 * reach {
            // Nor does it go on around then: it ends where the eye has come to, and what is in the middle stays there.
            let sight = pivot - body.position
            if simd_length(sight) > 0.1 * reach { (position, forward, reach) = (body.position, simd_normalize(sight), simd_length(sight)) }
            stopGoingAround()
        }
        if isBarred, !isGoingAround {
            position += (body.position - position) * (1 - exp(-3 * dt))
        }
        var (goal, gaze, rate) = (position, forward, isOut ? .zero : move)
        if isGoingAround {
            let (way, pace) = goAround(for: dt), next = Self.turned(way, by: 0.01 * pace)
            goal = pivot - reach * way
            rate -= reach * (next - way) / 0.01
            // At the middle, from where the eye will be when the gaze has come around.
            let sight = pivot - body.position - 0.35 * (body.velocity - drift)
            if simd_length(sight) > 0.1 * reach { gaze = simd_normalize(sight) }
            let isThere = simd_length(arc) < 1e-3 && simd_length(arcRate) < 1e-3 && (isFlying || simd_dot(gaze, forward) > 0.9999)
            gaze = Self.turned(gaze, by: aside)
            if isThere { stopGoingAround() }
        }
        if wholeSide != nil {
            // At the middle of it from wherever it is on its way.
            let sight = pivot - body.position - 0.35 * body.velocity
            if simd_length(sight) > 0.1 * reach { gaze = simd_normalize(sight) }
        }
        let aim = CameraBody.Aim(position: goal, velocity: rate, forward: gaze, fovY: body.fovY, focus: sharp(in: world),
                                 berth: 2 * hard, briskness: Self.briskness, carriesHorizon: true, isNear: isGoingAround && aside == .zero)
        body.follow(aim, in: world, for: dt)
        return body.pose
    }

    /// In focus is what the middle of the picture shows, if anything.
    private func sharp(in world: WorldView) -> Double {
        world.tree.cast(from: body.position, along: body.forward, within: 1.5 * reach).limb?.distance ?? reach
    }
}
