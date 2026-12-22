import Testing
import simd
@testable import MorphoCore

@Suite struct GoldenSpiralTests {
    let spiral = GoldenSpiral(a: 0.7)

    @Test func radiusGrowsByPhiEveryQuarterTurn() {
        #expect(spiral.radius(theta: 0) == 0.7)
        for theta in stride(from: -12.0, through: 12.0, by: 0.31) {
            let ratio = spiral.radius(theta: theta + .pi / 2) / spiral.radius(theta: theta)
            #expect(abs(ratio - Golden.phi) < 1e-12)
        }
    }

    @Test func pointIsPolarForm() {
        for theta in stride(from: -6.0, through: 6.0, by: 0.7) {
            let p = spiral.point(theta: theta)
            let r = spiral.radius(theta: theta)
            #expect(simd_length(p - SIMD2(r * cos(theta), r * sin(theta))) < 1e-12)
        }
    }

    @Test func numericArcLengthMatchesAnalytic() {
        let from = -3.0, to = 4.0, steps = 200_000
        var length = 0.0
        var previous = spiral.point(theta: from)
        for i in 1...steps {
            let p = spiral.point(theta: from + (to - from) * Double(i) / Double(steps))
            length += simd_length(p - previous)
            previous = p
        }
        let analytic = spiral.arcLength(theta: to) - spiral.arcLength(theta: from)
        #expect(abs(length - analytic) / analytic < 1e-8)
        // Measured from the pole, so it vanishes as theta goes to minus infinity.
        #expect(spiral.arcLength(theta: -200) < 1e-20)
    }

    @Test func thetaInvertsArcLength() {
        for theta in stride(from: -8.0, through: 8.0, by: 0.53) {
            #expect(abs(spiral.theta(arcLength: spiral.arcLength(theta: theta)) - theta) < 1e-12)
        }
    }

    @Test func curvatureMatchesNumericTurningRate() {
        for theta in stride(from: -4.0, through: 4.0, by: 0.9) {
            let s = spiral.arcLength(theta: theta)
            let h = s * 1e-4
            let p = [s - h, s, s + h].map { spiral.point(theta: spiral.theta(arcLength: $0)) }
            let a = p[1] - p[0], b = p[2] - p[1]
            let turn = atan2(a.x * b.y - a.y * b.x, simd_dot(a, b))
            let numeric = turn / h
            #expect(abs(numeric / spiral.curvature(arcLength: s) - 1) < 1e-5)
        }
    }
}
