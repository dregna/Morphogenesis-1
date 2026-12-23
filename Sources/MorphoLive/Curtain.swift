import Foundation

/// The darkness that a life comes out of, and goes back into.
public struct Curtain: Equatable, Sendable {
    /// 0 is dark, 1 is open.
    private var openness: Double
    private var goal: Double, speed = 1.0
    /// Frames that are still to be drawn unseen, in which all that is slow the first time is done.
    private var rehearsals = 0

    public init() { (openness, goal) = (0, 0) }

    /// Share of the light that is let through. It looks as if it grew evenly.
    public var light: Double {
        let even = openness * openness * (3 - 2 * openness)
        return pow(even, 2.2)
    }

    public var isDark: Bool { openness == 0 && goal == 0 }
    public var isOpen: Bool { openness == 1 && goal == 1 }

    public mutating func open(over seconds: Double, rehearsals: Int = 0) { (goal, speed, self.rehearsals) = (1, 1 / max(seconds, 1e-3), rehearsals) }
    public mutating func close(over seconds: Double) { (goal, speed, rehearsals) = (0, 1 / max(seconds, 1e-3), 0) }

    /// Once for every frame.
    public mutating func advance(by dt: Double) {
        if rehearsals > 0 {
            rehearsals -= 1
            return
        }
        // A stall does not swallow it.
        let step = min(max(dt, 0), 0.1) * speed
        openness = goal > openness ? min(openness + step, goal) : max(openness - step, goal)
    }
}
