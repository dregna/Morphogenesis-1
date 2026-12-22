import Foundation

/// Every tunable that affects biology. Presentation settings (camera, materials,
/// quality) live elsewhere and never reach the simulation.
///
/// To add a field: give it its standard value here and add its line to `init(from:)`,
/// so that older files without the key still load.
public struct SimConfig: Codable, Equatable {
    public var seed: UInt64 = 1
    /// Fixed simulation timestep in seconds.
    public var timeStep: Double = 0.1
    /// Spacing of the arc-length lattice trajectories are integrated on, at scale 1.
    public var latticeSpacing: Double = 0.1
    /// Length per second at scale 1.
    public var growthVelocity: Double = 0.2

    // Branching law. Thresholds are `fibonacciUnit · F(n)` for n ≥ `firstThresholdIndex`.
    public var fibonacciUnit: Double = 1
    public var firstThresholdIndex: Int = 5
    /// A child's developmental scale is its parent's divided by this.
    public var childScaleRatio: Double = Golden.phi
    /// Floor on developmental scale, so that descendants stay visible and active.
    public var minimumScale: Double = 0.12
    /// Random deviation from the golden angle between successive children, in radians.
    public var goldenAngleVariation: Double = 0.06

    // Form. Multipliers of the golden-spiral curvature and of branch thickness.
    public var spiralCurvature: Double = 1
    /// Torsion in radians per unit length at scale 1.
    public var torsion: Double = 0.12
    public var structuralThickness: Double = 1

    // Influences layered on the law.
    public var mutationIntensity: Double = 1
    public var membraneDensity: Double = 1
    public var steeringStrength: Double = 1
    public var energyLimited: Bool = true

    public static let standard = SimConfig()

    /// The pure law of SPEC §05: equal velocities, unscaled thresholds, exact golden
    /// angle, and no mutation, energy limit or steering.
    public static let referenceLaw: SimConfig = {
        var config = SimConfig()
        config.childScaleRatio = 1
        config.goldenAngleVariation = 0
        config.mutationIntensity = 0
        config.steeringStrength = 0
        config.energyLimited = false
        return config
    }()

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into field: inout T) throws {
            field = try values.decodeIfPresent(T.self, forKey: key) ?? field
        }
        try read(.seed, into: &seed)
        try read(.timeStep, into: &timeStep)
        try read(.latticeSpacing, into: &latticeSpacing)
        try read(.growthVelocity, into: &growthVelocity)
        try read(.fibonacciUnit, into: &fibonacciUnit)
        try read(.firstThresholdIndex, into: &firstThresholdIndex)
        try read(.childScaleRatio, into: &childScaleRatio)
        try read(.minimumScale, into: &minimumScale)
        try read(.goldenAngleVariation, into: &goldenAngleVariation)
        try read(.spiralCurvature, into: &spiralCurvature)
        try read(.torsion, into: &torsion)
        try read(.structuralThickness, into: &structuralThickness)
        try read(.mutationIntensity, into: &mutationIntensity)
        try read(.membraneDensity, into: &membraneDensity)
        try read(.steeringStrength, into: &steeringStrength)
        try read(.energyLimited, into: &energyLimited)
    }

    public static func load(from url: URL) throws -> SimConfig {
        try JSONDecoder().decode(SimConfig.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
