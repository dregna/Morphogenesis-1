import simd

/// Where the observer is and how it looks.
public struct CameraPose: Sendable {
    public var position: SIMD3<Double>
    /// Unit vector.
    public var forward: SIMD3<Double>
    /// Need not be perpendicular to `forward`.
    public var up: SIMD3<Double>
    /// Vertical field of view in radians.
    public var fovY: Double
    /// Distance in focus.
    public var focusDistance: Double
    /// Diameter of the lens, in units of the world. Zero keeps everything sharp.
    public var aperture: Double

    public init(position: SIMD3<Double>, forward: SIMD3<Double>, up: SIMD3<Double>, fovY: Double,
                focusDistance: Double, aperture: Double) {
        self.position = position
        self.forward = forward
        self.up = up
        self.fovY = fovY
        self.focusDistance = focusDistance
        self.aperture = aperture
    }
}
