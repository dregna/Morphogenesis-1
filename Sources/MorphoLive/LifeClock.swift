import Foundation

/// Which moment of a life is on display. It goes on smoothly from frame to frame, while the organism lives in whole steps
/// and somewhat ahead, so that there are always two states between which to show it.
///
/// It can never owe anything: if the organism has not come far enough, the clock waits for it, and what was missed is not
/// made up for. So a slow machine shows a slower life, and never a leap or an ever greater load.
public struct LifeClock: Equatable, Sendable {
    /// In simulated seconds.
    public private(set) var time: Double
    public let timeStep: Double
    /// From 0, at rest, to 1. It rests and goes on gently.
    public private(set) var flow = 1.0
    public var isPaused = false

    /// Longer than this a frame does not count, however long it was.
    static let longestFrame = 0.25
    /// Real seconds between two updates of the scene, about.
    static let updateInterval = 0.1
    private static let ease = 0.25

    public init(tick: Int, timeStep: Double) {
        (time, self.timeStep) = (Double(tick) * timeStep, timeStep)
    }

    /// Goes on for `dt` real seconds at `rate` simulated ones in each, up to the state after `latest` steps.
    public mutating func advance(by dt: Double, rate: Double, upTo latest: Int) {
        guard dt.isFinite, dt > 0, rate.isFinite, rate >= 0 else { return }
        let dt = min(dt, Self.longestFrame), goal = isPaused ? 0.0 : 1
        flow += (goal - flow) * (1 - exp(-dt / Self.ease))
        if abs(goal - flow) < 0.01 { flow = goal }
        time = max(time, min(time + dt * rate * flow, Double(latest) * timeStep))
    }

    /// For a scene that begins anew with this state.
    public mutating func jump(to tick: Int) { time = max(time, Double(tick) * timeStep) }

    /// The steps from one update of the scene to the next at this rate.
    public func stepsPerUpdate(rate: Double) -> Int { max(Int((rate * Self.updateInterval / timeStep).rounded()), 1) }

    /// How far the organism should be by now: some updates ahead of what is shown.
    public func goal(rate: Double) -> Int { Int((time / timeStep + 1e-6).rounded(.down)) + 3 * stepsPerUpdate(rate: rate) }

    /// Whether the display has reached the state after this many steps.
    public func hasReached(_ tick: Int) -> Bool { time >= (Double(tick) - 1e-6) * timeStep }
}
