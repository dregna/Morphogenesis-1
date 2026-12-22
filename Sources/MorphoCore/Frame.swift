import Foundation
import simd

/// A right-handed orthonormal frame carried along a branch: `binormal = tangent × normal`.
/// Positive curvature turns the tangent toward the normal; positive torsion turns the
/// normal toward the binormal.
public struct Frame: Codable, Equatable {
    public private(set) var tangent: SIMD3<Double>
    public private(set) var normal: SIMD3<Double>
    public private(set) var binormal: SIMD3<Double>

    /// Orthonormalises the input. A normal parallel to the tangent is replaced by an
    /// arbitrary perpendicular.
    public init(tangent: SIMD3<Double>, normal: SIMD3<Double>) {
        let t = simd_normalize(tangent)
        var n = normal - simd_dot(normal, t) * t
        if simd_length(n) <= 1e-9 * simd_length(normal) {
            let axis: SIMD3<Double> = abs(t.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            n = axis - simd_dot(axis, t) * t
        }
        self.tangent = t
        self.normal = simd_normalize(n)
        self.binormal = simd_cross(t, self.normal)
    }

    /// The very frame that was written, not made orthonormal once more.
    init(reading reader: inout ByteReader) throws {
        (tangent, normal, binormal) = (try reader.vector3(), try reader.vector3(), try reader.vector3())
        func isUnit(_ v: SIMD3<Double>) -> Bool { abs(simd_length_squared(v) - 1) < 1e-6 }
        try reader.require(isUnit(tangent) && isUnit(normal) && isUnit(binormal)
                               && simd_distance(simd_cross(tangent, normal), binormal) < 1e-6, "frame")
    }

    func write(to writer: inout ByteWriter) {
        writer.put(tangent)
        writer.put(normal)
        writer.put(binormal)
    }

    /// Follows the curve of constant curvature and torsion (a helix, or a circular arc
    /// when torsion is zero) for length `ds`. Exact for any step size.
    public func advanced(curvature: Double, torsion: Double, ds: Double)
        -> (displacement: SIMD3<Double>, frame: Frame) {
        // The frame rotates rigidly about the Darboux vector τT + κB.
        turned(rate: torsion * tangent + curvature * binormal, ds: ds)
    }

    /// Moves along the tangent for length `ds` while the frame turns about `rate`, by the
    /// angle `|rate|` per unit length.
    func turned(rate vector: SIMD3<Double>, ds: Double) -> (displacement: SIMD3<Double>, frame: Frame) {
        let rate = simd_length(vector)
        guard rate > 1e-12 else { return (tangent * ds, self) }

        let axis = vector / rate
        let angle = rate * ds
        let half = sin(angle / 2)
        let along = simd_dot(axis, tangent) * axis
        // The integral of the rotating tangent over the step.
        let displacement = along * ds
            + (tangent - along) * (sin(angle) / rate)
            + simd_cross(axis, tangent) * (2 * half * half / rate)
        return (displacement, rotated(about: axis, by: angle))
    }

    /// Turns normal and binormal about the tangent, the normal toward the binormal.
    public func rolled(by angle: Double) -> Frame {
        rotated(about: tangent, by: angle)
    }

    /// Parallel transport: the smallest rotation that carries the tangent to `newTangent`.
    public func transported(to newTangent: SIMD3<Double>) -> Frame {
        let target = simd_normalize(newTangent)
        let cross = simd_cross(tangent, target)
        let sine = simd_length(cross)
        let cosine = simd_dot(tangent, target)
        if sine > 1e-9 {
            let turned = rotated(about: cross / sine, by: atan2(sine, cosine))
            return Frame(tangent: target, normal: turned.normal)
        }
        // Parallel, or opposite (where the normal serves as the axis of the half turn).
        return Frame(tangent: target, normal: normal)
    }

    /// Rodrigues rotation about a unit axis, re-orthonormalised against drift.
    private func rotated(about axis: SIMD3<Double>, by angle: Double) -> Frame {
        let c = cos(angle)
        let s = sin(angle)
        func turn(_ v: SIMD3<Double>) -> SIMD3<Double> {
            v * c + simd_cross(axis, v) * s + axis * (simd_dot(axis, v) * (1 - c))
        }
        return Frame(tangent: turn(tangent), normal: turn(normal))
    }
}
