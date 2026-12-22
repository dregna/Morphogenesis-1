import Foundation
import simd

/// The logarithmic golden spiral r(θ) = a·φ^(2θ/π) in its local plane.
/// Arc length is measured from the pole (θ → −∞).
public struct GoldenSpiral: Codable, Equatable {
    public let a: Double

    public init(a: Double) {
        self.a = a
    }

    /// Arc length per unit of radius.
    private static let lengthPerRadius = (1 + Golden.spiralB * Golden.spiralB).squareRoot() / Golden.spiralB

    public func radius(theta: Double) -> Double {
        a * exp(Golden.spiralB * theta)
    }

    public func point(theta: Double) -> SIMD2<Double> {
        radius(theta: theta) * SIMD2(cos(theta), sin(theta))
    }

    public func arcLength(theta: Double) -> Double {
        Self.lengthPerRadius * radius(theta: theta)
    }

    public func theta(arcLength s: Double) -> Double {
        log(s / (a * Self.lengthPerRadius)) / Golden.spiralB
    }

    /// κ = 1/(b·s), the same for every `a`.
    public func curvature(arcLength s: Double) -> Double {
        1 / (Golden.spiralB * s)
    }
}
