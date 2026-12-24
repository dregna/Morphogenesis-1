import Foundation

/// What the camera is looking at, for choosing how fast time passes.
public struct Observation: Equatable, Sendable {
    public var behaviour: Behaviour
    /// Distance in focus relative to the radius of the body.
    public var scale: Double
    public var bodyRadius: Double
    /// Whether something is in view that seldom happens.
    public var isRare: Bool

    public init(behaviour: Behaviour, scale: Double, bodyRadius: Double, isRare: Bool) {
        (self.behaviour, self.scale, self.bodyRadius, self.isRare) = (behaviour, scale, bodyRadius, isRare)
    }
}

/// How many simulated seconds pass in one real second (SPEC §23). It only says how many steps are
/// due; the steps themselves are always the same, so what happens and in which order does not depend on it.
///
///     let rate = time.advance(for: director.observation(of: world), mode: mode, dt: elapsed)
///     pending += elapsed * rate     // and as many whole steps as fit into that
public struct TemporalDirector: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// Always the same rate, whatever the camera does.
        case realTime
        /// By what is being looked at, and how nearly.
        case cinematic
    }

    /// The rate now.
    public private(set) var rate: Double
    private var change = 0.0
    /// Seconds in which most of a change is made.
    static let ease = 5.0

    public init(rate: Double = 1) { self.rate = rate }

    /// The rate that suits an observation, once every change is over.
    public static func rate(for observation: Observation, mode: Mode) -> Double {
        guard mode == .cinematic else { return 1 }
        if observation.isRare { return 0.25 }
        func between(_ x: Double, _ low: Double, _ high: Double) -> Double { smooth((x - low) / (high - low)) }
        // By scale: detail, a region, the whole. A small body grows faster in proportion, so it is given less.
        let whole = 2 + 3 * between(observation.bodyRadius, 1, 5) + 5 * between(observation.bodyRadius, 12, 70)
        let scale = observation.scale.isFinite ? max(observation.scale, 1e-6) : 1
        let detail = 0.25 + 0.75 * between(scale, 0.004, 0.05), region = 2 + 2 * between(scale, 0.35, 1.2)
        var rate = detail + (region - detail) * between(scale, 0.10, 0.30)
        rate += (whole - rate) * between(scale, 1.4, 2.4)
        // What is happening is shown as it happens.
        if observation.behaviour == .follow || observation.behaviour == .observe { rate = min(rate, 1) }
        return rate
    }

    /// Moves toward what suits the observation, never abruptly, and returns the rate now.
    @discardableResult
    public mutating func advance(for observation: Observation, mode: Mode, dt: Double) -> Double {
        guard dt.isFinite, dt > 0 else { return rate }
        let dt = min(dt, 0.5), goal = log(Self.rate(for: observation, mode: mode)), now = log(max(rate, 1e-3))
        // Critically damped, in the logarithm: from 1 to 2 takes as long as from 4 to 8.
        let steps = max(Int((dt / 0.05).rounded(.up)), 1), h = dt / Double(steps), stiffness = 2 / Self.ease
        var (x, v) = (now, change)
        for _ in 0..<steps {
            v += h * (stiffness * stiffness * (goal - x) - 2 * stiffness * v)
            x += h * v
        }
        (rate, change) = (exp(x), v)
        return rate
    }
}
