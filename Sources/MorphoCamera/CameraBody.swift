import Foundation
import simd

/// The camera as a thing with inertia. Whoever leads it says where it should be and what it should
/// look at; it follows softly and never faster than its limits. The autonomous director and the
/// hand of the user lead one and the same body, so that each can take over from the other in the
/// middle of a movement.
public struct CameraBody: Codable, Equatable, Sendable {
    public internal(set) var position: SIMD3<Double>
    /// Units per second.
    public internal(set) var velocity = SIMD3<Double>.zero
    /// Unit vectors, perpendicular to each other.
    public internal(set) var forward: SIMD3<Double>
    public internal(set) var up: SIMD3<Double>
    /// Radians per second about the axis that it points along.
    public internal(set) var spin = SIMD3<Double>.zero
    public internal(set) var fovY: Double
    public internal(set) var focusDistance: Double
    /// Toward the key light.
    public internal(set) var light: SIMD3<Double>
    /// Rates of change of the field of view and of the logarithm of the distance in focus.
    var fovRate = 0.0, focusRate = 0.0
    var lightRate = 0.0
    /// What was asked of it lately, smoothed, so that no push sets in at once.
    var push = SIMD3<Double>.zero, twist = SIMD3<Double>.zero

    /// The limits. Speeds and accelerations are shares of the distance in focus, which is how large
    /// a movement looks in the picture, and all are per second of the camera's own time.
    public enum Limits {
        public static let speed = 0.30, acceleration = 0.22
        /// Radians per second, and per second again.
        public static let spin = 0.14, spinUp = 0.09, roll = 0.05
        /// Share by which the distance in focus may change per second.
        public static let focus = 0.38
        static let fov = 0.012
        /// Radians per second by which the light may move.
        public static let light = 0.03
        /// The nearest that it focuses.
        static let nearestFocus = 0.2
    }

    /// Diameter of the lens as a share of the distance in focus. The same share gives the same blur at every scale.
    static let lens = 0.013

    public init(position: SIMD3<Double>, forward: SIMD3<Double>, up: SIMD3<Double> = SIMD3(0, 1, 0), fovY: Double = 0.61, focusDistance: Double,
                light: SIMD3<Double> = CameraBody.usualLight) {
        self.position = position
        self.forward = simd_normalize(forward)
        let level = up - simd_dot(up, self.forward) * self.forward
        self.up = simd_length(level) > 1e-6 ? simd_normalize(level) : perpendicular(to: self.forward)
        self.fovY = fovY
        self.focusDistance = max(focusDistance, Limits.nearestFocus)
        self.light = simd_normalize(light)
    }

    /// From above, and to the left of the front: `Renderer.usualLight`.
    public static let usualLight = simd_normalize(SIMD3(-0.55, 0.72, 0.42))

    public var pose: CameraPose {
        CameraPose(position: position, forward: forward, up: up, fovY: fovY, focusDistance: focusDistance, aperture: Self.lens * focusDistance)
    }

    var right: SIMD3<Double> { simd_cross(forward, up) }

    /// Whether all its numbers can be worked with.
    var isSound: Bool {
        guard isPlace(position), (Limits.nearestFocus * 0.99...1e5).contains(focusDistance) else { return false }
        // What the hand of the user can bring it to, with something to spare.
        guard simd_length(velocity) < 4 * focusDistance + 4, simd_length(push) < 40 * focusDistance + 40, simd_length(spin) < 2, simd_length(twist) < 8 else { return false }
        guard abs(fovRate) < 0.1, abs(focusRate) < 4, (0...0.1).contains(lightRate) else { return false }
        guard [forward, up, light].allSatisfy({ abs(simd_length($0) - 1) < 1e-3 }), abs(simd_dot(forward, up)) < 1e-2 else { return false }
        return (0.05...2.5).contains(fovY)
    }

    /// What it is asked to do.
    struct Aim {
        var position: SIMD3<Double>
        /// Of that position.
        var velocity = SIMD3<Double>.zero
        var forward: SIMD3<Double>
        /// Angle in radians by which the horizon leans.
        var bank = 0.0
        var fovY: Double
        var focus: Double
        /// How far it should keep from everything, if it can.
        var berth: Double
        /// The least that a face toward the eye should be turned to the light: negative for light from behind.
        var lightFloor = 0.15
        /// For the hand of the user: how fast it follows, and how many times the limits it may reach. 1 for the director.
        var briskness = 1.0
        /// For the hand of the user: the horizon goes along when it turns aside, and does not hold it back.
        var carriesHorizon = false
        /// Whether `forward` is never far off, and so is to be taken as it is.
        var isNear = false
    }

    /// The nearest to any tissue that it will ever go, for this distance in focus.
    static func hardBerth(focus: Double) -> Double { min(0.05 + 0.03 * focus, 0.5) }

    /// Seconds in one step of movement at most. Longer times are divided.
    private static let longestStep = 1.0 / 60

    /// Moves on by `dt` seconds. A long stall is not made up for: the picture goes on from where it stood.
    mutating func follow(_ aim: Aim, in world: WorldView, for dt: Double) {
        let steps = Int((dt / Self.longestStep - 1e-9).rounded(.up))
        guard steps > 0 else { return }
        for _ in 0..<steps { step(aim, in: world, for: dt / Double(steps)) }
    }

    private mutating func step(_ aim: Aim, in world: WorldView, for h: Double) {
        move(toward: aim, in: world, for: h)
        turn(toward: aim, for: h)
        focus(on: aim, for: h)
        moveLight(floor: aim.lightFloor, for: h)
    }

    private mutating func move(toward aim: Aim, in world: WorldView, for h: Double) {
        let scale = focusDistance, fastest = Limits.speed * scale * 0.95 * aim.briskness
        // It strives toward the aim, but to where it can come to rest.
        let pull = 0.5 * aim.briskness
        var wanted: SIMD3<Double> = aim.velocity + pull * (aim.position - position)
        wanted = clamped(wanted, to: fastest)

        // Tissue pushes it off before it comes near, and it slows down toward it so that it could never touch it.
        var strongest = Limits.acceleration * scale * 0.88 * aim.briskness, haste = aim.briskness
        let pace = simd_length(velocity)
        let hard = Self.hardBerth(focus: scale), reach = max(aim.berth, 2 * hard) * 1.5 + 0.8 * fastest + pace * pace / strongest
        wanted = slowed(wanted, before: 0.5 * strongest, keeping: hard, in: world)
        let near = world.tree.nearest(to: position, within: reach)
        if let near {
            let gap = near.distance - hard, soft = max(aim.berth, 2 * hard) - hard
            if gap < soft {
                let need = 1 - gap / soft, shove: Double = 0.5 * need * need * soft + max(-gap, 0)
                wanted += min(shove, 0.7 * fastest) * near.away
            }
            // It may be going faster than it could stop with that: when the user lets go in full flight, or the focus has
            // come near at once. Then it brakes as hard as it must.
            let toward = max(-simd_dot(velocity, near.away), 0), needed = toward * toward / max(1.1 * gap, 0.1 * hard)
            if needed > strongest, toward > 0.6 * Limits.speed * scale { (strongest, haste) = (min(needed, 4 * scale), max(haste, 6)) }
            // In a cramped place only real tissue bars the way, or it could never leave.
            var (away, open) = (near.away, gap)
            if gap < 0, let bare = world.tree.nearest(to: position, within: 2 * hard, padded: false) { (away, open) = (bare.away, bare.distance - 0.5 * hard) }
            let inward = -simd_dot(wanted, away)
            let most = max(min(0.35 * open, (0.5 * strongest * max(open - 0.2 * toward, 0)).squareRoot()), -0.7 * fastest)
            if inward > most { wanted += away * (inward - most) }
            // Where it is narrow it goes slowly in every direction, since the next wall is near as well.
            wanted = clamped(wanted, to: min(fastest, 0.12 * scale + 3 * max(near.distance, 0)))
        }

        let asked = clamped((wanted - velocity) * haste / 0.55, to: strongest)
        push += (asked - push) * (1 - exp(-h / 0.12))
        // When the focus comes nearer, or the user lets go, the limits become narrower. Then it slows down to them.
        velocity = clamped(velocity + push * h, to: max(fastest, simd_length(velocity) * exp(-1.5 * h)))
        // Whatever is asked of it, and however hastily: it cannot get through real tissue in one step, nor nearer than by
        // ever smaller ones.
        if let near, near.distance < hard + pace * h * 8, let bare = world.tree.nearest(to: position, within: hard + pace, padded: false) {
            velocity = clamped(velocity, to: 30 * max(bare.distance, 0) + 0.1)
            let inward = -simd_dot(velocity, bare.away), most = 12 * max(bare.distance - 0.3 * hard, 0)
            if inward > most { velocity += bare.away * (inward - most) }
        }
        position += velocity * h
    }

    /// What lies ahead is heeded before it is the nearest thing of all: while it hurries off from one limb, that one is the
    /// nearer for long, and the next would come upon it too late to slow down gently. So `wanted` leads toward that no faster
    /// than what can be stopped before it with an acceleration of `gentle`.
    private func slowed(_ wanted: SIMD3<Double>, before gentle: Double, keeping berth: Double, in world: WorldView) -> SIMD3<Double> {
        let pace = simd_length(velocity)
        guard pace > 0.1 * focusDistance else { return wanted }
        let way = velocity / pace, far = pace * pace / gentle + 0.5 * pace
        var wanted = wanted
        for step in 1...3 {
            let along = far * Double(step) / 3, place = position + along * way
            guard let next = world.tree.nearest(to: place, within: far / 3 + berth), simd_dot(next.away, way) < 0 else { continue }
            let offset = place - max(next.distance, 0) * next.away - position, distance = simd_length(offset)
            guard distance > berth, simd_dot(offset, way) > 0 else { continue }
            let toward = offset / distance, most = (gentle * max(distance - berth - 0.2 * pace, 0)).squareRoot(), inward = simd_dot(wanted, toward)
            if inward > most { wanted -= (inward - most) * toward }
        }
        return wanted
    }

    /// The shortest turn may lead over the vertical, and the picture would arrive upside down. So for a wide turn the
    /// gaze first comes near the level, and goes around.
    private static func waypoint(from: SIMD3<Double>, to: SIMD3<Double>) -> SIMD3<Double> {
        let here = atan2(from.x, from.z), height = asin(min(max(from.y, -1), 1)), rise = asin(min(max(to.y, -1), 1))
        let across = remainder(atan2(to.x, to.z) - here, 2 * .pi)
        // Straight up and down there is no direction to go around in.
        guard abs(across) > 0.6, max(abs(from.y), abs(to.y)) < 0.9999 || abs(from.y) < 0.9 else { return to }
        let most = 1.2 - 0.85 * smooth((abs(across) - 0.6) / 0.8), share = 0.6 / abs(across)
        let still = 1 - 0.9 * smooth((abs(height) - most) / 0.35)
        let azimuth = here + across * share * still, elevation = min(max(height + (rise - height) * share, -most), most)
        return SIMD3(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
    }

    private mutating func turn(toward aim: Aim, for h: Double) {
        let goal = aim.isNear ? simd_normalize(aim.forward) : Self.waypoint(from: forward, to: simd_normalize(aim.forward))
        // The shortest way there.
        var axis = simd_cross(forward, goal)
        let sine = simd_length(axis), angle = atan2(sine, simd_dot(forward, goal))
        axis = sine > 1e-9 ? axis / sine : up
        let fastest = 0.97 * Limits.spin * aim.briskness, strongest = 0.95 * Limits.spinUp * aim.briskness * aim.briskness
        func calm(_ angle: Double, _ fastest: Double) -> Double {
            min(0.55 * angle * aim.briskness, (2 * 0.55 * strongest * angle).squareRoot(), fastest)
        }
        var wanted = axis * calm(angle, 0.95 * fastest)

        // The horizon is kept level, except where up and down have no meaning: near the vertical it is let be.
        let world = SIMD3(0.0, 1, 0), flat = world - simd_dot(world, forward) * forward, steepness = simd_length(flat)
        if steepness > 1e-6 {
            let level = flat / steepness, meant = cos(aim.bank) * level + sin(aim.bank) * simd_cross(forward, level)
            let lean = atan2(simd_dot(simd_cross(up, meant), forward), simd_dot(up, meant))
            let care = min(max((steepness - 0.15) / 0.35, 0), 1)
            // Turning aside while it looks up or down tilts the horizon, the more the steeper it looks. Once it leans, it turns
            // aside no faster than it can be righted, and the more it leans the more of the righting has to be left over.
            let leaning = smooth((abs(lean) - 0.05) / 0.13), slope = abs(forward.y) / steepness
            let around = simd_dot(wanted, level), most = max((0.9 - 0.6 * leaning) * Limits.roll * aim.briskness / max(slope, 1e-6), 0.03 - 0.02 * leaning)
            if aim.carriesHorizon {
                // As one turns about the vertical.
                wanted += min(max((steepness - 0.05) / 0.1, 0), 1) * around * forward.y / steepness * forward
            } else if around * forward.y * lean > 0, abs(around) > most {
                wanted -= (around - (around < 0 ? -most : most)) * leaning * level
            }
            wanted += forward * (lean < 0 ? -1 : 1) * calm(abs(lean), 0.95 * Limits.roll) * care
        }
        wanted = clamped(wanted, to: fastest)
        let asked = clamped((wanted - spin) / (0.5 / aim.briskness), to: strongest)
        twist += (asked - twist) * (1 - exp(-h / 0.12))
        spin = clamped(spin + twist * h, to: max(fastest, simd_length(spin) * exp(-1.5 * h)))
        let rate = simd_length(spin)
        if rate > 1e-12 {
            let rotation = simd_quatd(angle: rate * h, axis: spin / rate)
            forward = simd_normalize(rotation.act(forward))
            let turned = rotation.act(up)
            up = simd_normalize(turned - simd_dot(turned, forward) * forward)
        }
    }

    private mutating func focus(on aim: Aim, for h: Double) {
        let error = log(max(aim.focus, Limits.nearestFocus) / focusDistance)
        let wanted = min(max(0.7 * error * aim.briskness, -0.95 * Limits.focus), 0.95 * Limits.focus)
        focusRate += (wanted - focusRate) * (1 - exp(-h / 0.5))
        focusDistance = max(focusDistance * exp(focusRate * h), Limits.nearestFocus)
        let widening = min(max(0.4 * (aim.fovY - fovY) * aim.briskness, -Limits.fov), Limits.fov)
        fovRate += (widening - fovRate) * (1 - exp(-h / 0.8))
        fovY += fovRate * h
    }

    /// The light stands in the world, and only leans toward where the eye is: far enough that what is seen
    /// is never all in shade.
    private mutating func moveLight(floor: Double, for h: Double) {
        let lamp = simd_normalize(0.62 * up - 0.5 * right - 0.35 * forward)
        var goal = simd_normalize(Self.usualLight + 0.6 * lamp)
        let front = simd_dot(goal, -forward)
        if front < floor { goal = simd_normalize(goal - (floor - front) * 1.2 * forward) }
        let axis = simd_cross(light, goal), sine = simd_length(axis), angle = atan2(sine, simd_dot(light, goal))
        let wanted = min(0.1 * angle, 0.95 * Limits.light)
        lightRate += (wanted - lightRate) * (1 - exp(-h / 1.5))
        guard sine > 1e-9 else { return }
        light = simd_normalize(simd_quatd(angle: min(lightRate * h, angle), axis: axis / sine).act(light))
    }
}

func clamped(_ v: SIMD3<Double>, to most: Double) -> SIMD3<Double> {
    let length = simd_length(v)
    return length > most ? v * (most / length) : v
}
