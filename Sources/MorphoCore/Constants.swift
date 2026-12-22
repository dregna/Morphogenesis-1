import Foundation

/// The golden-ratio constants the organism is built from.
public enum Golden {
    public static let phi = 1.618033988749895
    /// 360°/φ² ≈ 137.507764°, in radians.
    public static let goldenAngle = 2 * Double.pi / (phi * phi)
    /// Growth constant of the golden spiral r = a·e^(bθ): the radius gains φ per quarter turn.
    public static let spiralB = 2 * log(phi) / Double.pi
}

public enum Fibonacci {
    /// F(0) = 0, F(1) = F(2) = 1, …  Exact up to F(78), the last value below 2^53.
    public static func value(_ n: Int) -> Double {
        precondition(n >= 0, "Fibonacci index must not be negative")
        var current = 0.0
        var next = 1.0
        for _ in 0..<n {
            (current, next) = (next, current + next)
        }
        return current
    }
}
