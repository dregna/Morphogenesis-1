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
    /// Radius of a growing centreline at scale 1, before any thickening.
    public var growthRadius: Double = 0.06
    /// Angle between a newborn child and its parent's tangent, in radians.
    public var departureAngle: Double = 0.9
    /// Angle between "straight away from the parent" and the direction in which a child
    /// first bends, in radians. Its sign follows the child's winding sense.
    public var windingInclination: Double = Double.pi / 3
    /// Radius of curvature at which a spiral section starts, at scale 1.
    public var sectionStartRadius: Double = 2
    /// Radius of curvature at which it gives way to the next one, at scale 1. The
    /// standard value, φ⁴ times the start, makes each section one full turn.
    public var sectionEndRadius: Double = 2 * pow(Golden.phi, 4)
    /// Length over which a new section takes over from the last, at scale 1.
    public var sectionBlend: Double = 4
    /// Turn of the winding plane from one section to the next, in radians.
    public var sectionRoll: Double = Golden.goldenAngle
    /// Largest relative deviation of a branch's form (departure, inclination, torsion,
    /// section size and roll) from the values above.
    public var formVariation: Double = 0.2

    /// Energy the seed and each new branch start with.
    public var initialEnergy: Double = 1

    // Influences layered on the law.
    public var mutationIntensity: Double = 1
    public var membraneDensity: Double = 1
    public var steeringStrength: Double = 1
    public var energyLimited: Bool = true

    public static let standard = SimConfig()

    /// The pure law of SPEC §05: equal velocities, unscaled thresholds, exact golden
    /// angle, and no deviation, mutation, energy limit or steering.
    public static let referenceLaw: SimConfig = {
        var config = SimConfig()
        config.childScaleRatio = 1
        config.goldenAngleVariation = 0
        config.formVariation = 0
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
        try read(.growthRadius, into: &growthRadius)
        try read(.departureAngle, into: &departureAngle)
        try read(.windingInclination, into: &windingInclination)
        try read(.sectionStartRadius, into: &sectionStartRadius)
        try read(.sectionEndRadius, into: &sectionEndRadius)
        try read(.sectionBlend, into: &sectionBlend)
        try read(.sectionRoll, into: &sectionRoll)
        try read(.formVariation, into: &formVariation)
        try read(.initialEnergy, into: &initialEnergy)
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
