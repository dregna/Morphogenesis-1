import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct FrameTests {
    let start = Frame(tangent: SIMD3(1, 0, 0), normal: SIMD3(0, 1, 0))

    private func orthonormalError(_ f: Frame) -> Double {
        let lengths = [f.tangent, f.normal, f.binormal].map { abs(simd_length($0) - 1) }
        let dots = [simd_dot(f.tangent, f.normal), simd_dot(f.tangent, f.binormal),
                    simd_dot(f.normal, f.binormal)].map(abs)
        let handedness = simd_length(simd_cross(f.tangent, f.normal) - f.binormal)
        return (lengths + dots + [handedness]).max()!
    }

    @Test func initOrthonormalisesEvenForParallelNormal() {
        #expect(start.binormal == SIMD3(0, 0, 1))
        let skewed = Frame(tangent: SIMD3(2, 0, 0), normal: SIMD3(1, 3, 0))
        #expect(simd_length(skewed.normal - SIMD3(0, 1, 0)) < 1e-12)
        let degenerate = Frame(tangent: SIMD3(0, 0, 4), normal: SIMD3(0, 0, 1))
        #expect(orthonormalError(degenerate) < 1e-12)
    }

    @Test func positiveCurvatureTurnsTangentTowardNormal() {
        let (d, f) = start.advanced(curvature: 0.5, torsion: 0, ds: 0.2)
        #expect(simd_dot(f.tangent, start.normal) > 0)
        #expect(simd_dot(d, start.normal) > 0)
    }

    @Test func constantCurvatureIsAnExactCircleInOneStep() {
        let k = 0.25, angle = 2.0
        let (d, f) = start.advanced(curvature: k, torsion: 0, ds: angle / k)
        #expect(simd_length(d - SIMD3(sin(angle) / k, (1 - cos(angle)) / k, 0)) < 1e-12)
        #expect(simd_length(f.tangent - SIMD3(cos(angle), sin(angle), 0)) < 1e-12)
        #expect(simd_length(f.normal - SIMD3(-sin(angle), cos(angle), 0)) < 1e-12)
    }

    @Test func constantCurvatureAndTorsionIsAnExactHelix() {
        // Helix (r cos t, r sin t, c t) has curvature r/(r²+c²), torsion c/(r²+c²).
        let r = 2.0, c = 0.75, w = (r * r + c * c).squareRoot()
        let f0 = Frame(tangent: SIMD3(0, r / w, c / w), normal: SIMD3(-1, 0, 0))
        let t = 4.0
        let (d, f) = f0.advanced(curvature: r / (w * w), torsion: c / (w * w), ds: t * w)
        #expect(simd_length(d - SIMD3(r * cos(t) - r, r * sin(t), c * t)) < 1e-12)
        #expect(simd_length(f.tangent - SIMD3(-r * sin(t), r * cos(t), c) / w) < 1e-12)
        #expect(simd_length(f.normal - SIMD3(-cos(t), -sin(t), 0)) < 1e-12)
    }

    @Test func zeroCurvatureAndTorsionIsStraight() {
        let (d, f) = start.advanced(curvature: 0, torsion: 0, ds: 3)
        #expect(d == SIMD3(3, 0, 0))
        #expect(f == start)
    }

    @Test func integratingCurvatureReproducesTheGoldenSpiral() {
        let spiral = GoldenSpiral(a: 1)
        let s0 = 1.0, ds = 0.01
        let theta0 = spiral.theta(arcLength: s0)
        let b = Golden.spiralB
        let t0 = simd_normalize(SIMD2(b * cos(theta0) - sin(theta0), b * sin(theta0) + cos(theta0)))
        var frame = Frame(tangent: SIMD3(t0.x, t0.y, 0), normal: SIMD3(-t0.y, t0.x, 0))
        let p0 = spiral.point(theta: theta0)
        var position = SIMD3(p0.x, p0.y, 0)
        var worst = 0.0
        for i in 0..<100_000 {
            let s = s0 + Double(i) * ds
            let step = frame.advanced(curvature: spiral.curvature(arcLength: s + ds / 2), torsion: 0, ds: ds)
            position += step.displacement
            frame = step.frame
            let theta = spiral.theta(arcLength: s + ds)
            let exact = spiral.point(theta: theta)
            let error = simd_length(position - SIMD3(exact.x, exact.y, 0)) / spiral.radius(theta: theta)
            worst = max(worst, error)
        }
        #expect(worst < 1e-3, "worst relative error \(worst)")
    }

    @Test func staysOrthonormalWithoutFlipsOver100kSteps() {
        var frame = start
        var worst = 0.0, minNormalDot = 1.0, minBinormalDot = 1.0
        for i in 0..<100_000 {
            let x = Double(i) * 0.001
            // Curvature passes through zero and changes sign along the way.
            let next = frame.advanced(curvature: 2 * sin(x), torsion: 1.5 * cos(x * 0.7), ds: 0.01).frame
            minNormalDot = min(minNormalDot, simd_dot(next.normal, frame.normal))
            minBinormalDot = min(minBinormalDot, simd_dot(next.binormal, frame.binormal))
            frame = next
            worst = max(worst, orthonormalError(frame))
        }
        #expect(worst < 1e-12, "worst orthonormality error \(worst)")
        #expect(minNormalDot > 0.99)
        #expect(minBinormalDot > 0.99)
    }

    @Test func rollTurnsNormalTowardBinormal() {
        let f = start.rolled(by: .pi / 2)
        #expect(f.tangent == start.tangent)
        #expect(simd_length(f.normal - start.binormal) < 1e-12)
        #expect(orthonormalError(f) < 1e-12)
    }

    @Test func transportIsTheMinimalRotation() {
        let target = simd_normalize(SIMD3<Double>(1, 1, 0))
        let f = start.transported(to: target * 3)
        #expect(simd_length(f.tangent - target) < 1e-12)
        // The rotation axis (z) is left unchanged.
        #expect(simd_length(f.binormal - start.binormal) < 1e-12)
        #expect(orthonormalError(f) < 1e-12)
        #expect(start.transported(to: start.tangent) == start)
    }

    @Test func transportToTheOppositeTangentKeepsTheNormal() {
        for target in [SIMD3<Double>(-1, 0, 0), SIMD3(-1, 1e-12, 1e-13)] {
            let f = start.transported(to: target)
            #expect(simd_length(f.tangent - simd_normalize(target)) < 1e-12)
            #expect(simd_length(f.normal - start.normal) < 1e-9)
            #expect(orthonormalError(f) < 1e-12)
        }
    }

    @Test func codableRoundTripIsBitExact() throws {
        let f = start.advanced(curvature: 0.3, torsion: 0.2, ds: 1.7).frame
        #expect(try JSONDecoder().decode(Frame.self, from: JSONEncoder().encode(f)) == f)
    }
}
