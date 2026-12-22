import simd

/// How the organism is presented. So far plain clay under one light.
public struct LookConfig: Codable, Equatable {
    /// Linear colours.
    public var clay = SIMD3<Float>(0.80, 0.74, 0.66)
    public var background = SIMD3<Float>(0.004, 0.011, 0.014)
    /// Toward the light, relative to the observer: right, up, back.
    public var light = SIMD3<Float>(-0.55, 0.7, 0.45)
    public var ambient: Float = 0.16
    public var exposure: Float = 1

    public init() {}
}
