import Foundation

/// The inheritable developmental parameters, in the order of SPEC §15.
///
/// Every trait is a factor on the matching value of `SimConfig`: 1 is the founder's
/// expression, 1.02 is two percent more. The mathematical constants are not among them.
///
/// The numbers are in every save: never change one or give it to another trait. A new trait
/// comes last, with a new `SaveFile.formatVersion` and a line in `count(inVersion:)`.
public enum Trait: Int, Codable, CaseIterable {
    case growthVelocity = 0
    /// How little smaller than itself a branch makes its children.
    case branchingTendency = 1
    case thresholdScale = 2
    /// Divides the deviation from the golden angle between successive children.
    case goldenAngleAdherence = 3
    case spiralCurvature = 4
    case spiralOrientation = 5
    case torsion = 6
    /// Resistance to being steered off the spiral.
    case directionalPersistence = 7
    case departureAngle = 8
    case structuralThickness = 9
    /// Above 1, thickness gathers toward the base; below 1, limbs stay full to near the tip.
    case taperingCoefficient = 10
    /// Divides the random variation of form, so that siblings resemble each other more.
    case symmetryTendency = 11
    /// How far a tip senses its surroundings.
    case spatialSensitivity = 12
    case energyCollection = 13
    case maintenanceCost = 14
    case membraneFormation = 15
    case membraneElasticity = 16
    case mutationProbability = 17
    case regenerationTendency = 18
    case longevity = 19

    private static let table: [(range: ClosedRange<Double>, deviation: Double)] = [
        (0.6...1.5, 0.02),    // growthVelocity
        (1...1.5, 0.03),      // branchingTendency: φ is the largest reduction
        (0.75...1.35, 0.015), // thresholdScale
        (1...3, 0.05),        // goldenAngleAdherence: never looser than the founder
        (0.7...1.3, 0.025),   // spiralCurvature
        (0.4...1.6, 0.04),    // spiralOrientation
        (0.3...2.2, 0.06),    // torsion
        (0.5...2, 0.04),      // directionalPersistence
        (0.65...1.4, 0.025),  // departureAngle
        (0.7...1.4, 0.025),   // structuralThickness
        (0.85...1.15, 0.012), // taperingCoefficient
        (0.6...2, 0.05),      // symmetryTendency
        (0.6...1.6, 0.04),    // spatialSensitivity
        (0.6...1.5, 0.025),   // energyCollection
        (0.65...1.5, 0.025),  // maintenanceCost
        (0.3...2, 0.05),      // membraneFormation
        (0.5...1.6, 0.04),    // membraneElasticity
        (0.4...2, 0.05),      // mutationProbability
        (0.4...2, 0.05),      // regenerationTendency
        (0.5...2, 0.04),      // longevity
    ]

    /// How many there were in this version of the save format. The rest are then the founder's.
    static func count(inVersion version: Int) -> Int { 20 }

    /// Mutation never leaves this range.
    public var range: ClosedRange<Double> { Self.table[rawValue].range }

    /// Standard deviation of one mutation at intensity 1.
    var mutationDeviation: Double { Self.table[rawValue].deviation }
}

/// One change of one trait, made when a branch was born.
public struct Mutation: Codable, Equatable {
    public let trait: Trait
    public let from: Double
    public let to: Double

    func digest(into digest: inout StateDigest) {
        digest.add(trait.rawValue)
        digest.add(from)
        digest.add(to)
    }

    func write(to writer: inout ByteWriter) {
        writer.put(UInt8(trait.rawValue))
        writer.put(from)
        writer.put(to)
    }
}

extension Mutation {
    init(reading reader: inout ByteReader) throws {
        guard let trait = Trait(rawValue: Int(try reader.byte())) else { throw SaveError.corrupt("trait") }
        self.init(trait: trait, from: try reader.double(), to: try reader.double())
    }

    static func write(_ mutations: [Mutation], to writer: inout ByteWriter) {
        writer.put(mutations.count)
        for mutation in mutations { mutation.write(to: &writer) }
    }

    static func list(reading reader: inout ByteReader) throws -> [Mutation] {
        try (0..<reader.count(ofSize: 17, "mutations")).map { _ in try Mutation(reading: &reader) }
    }
}

public struct Genome: Codable, Equatable {
    /// Indexed by `Trait.rawValue`; unmutated copies share storage.
    private var values: [Double]

    /// The founder's genome.
    public init() {
        values = Trait.allCases.map { _ in 1 }
    }

    /// Setting a trait clamps it to its range.
    public subscript(trait: Trait) -> Double {
        get { values[trait.rawValue] }
        set { values[trait.rawValue] = min(max(newValue, trait.range.lowerBound), trait.range.upperBound) }
    }

    /// Probability that a given trait mutates at a birth, before the genome's own factor.
    static let mutationProbability = 0.25

    /// The genome of a child, and how it differs from this one. `intensity` scales the
    /// size of mutations; at zero the copy is exact.
    public func inherited(using random: inout RandomStream, intensity: Double) -> (Genome, [Mutation]) {
        guard intensity > 0 else { return (self, []) }
        var child = self
        var mutations: [Mutation] = []
        let probability = Self.mutationProbability * self[.mutationProbability]
        for trait in Trait.allCases where random.unit() < probability {
            let size = min(max(random.gaussian(), -3), 3) * trait.mutationDeviation * intensity
            child[trait] = self[trait] + size
            if child[trait] != self[trait] {
                mutations.append(Mutation(trait: trait, from: self[trait], to: child[trait]))
            }
        }
        return (child, mutations)
    }

    /// The genome of an heir, whose line has no end. What sets the mother apart from the founder is handed down by the golden
    /// ratio less, before anything new is added. So the lines go on changing, and none drifts to the edge of what can live.
    func inheritedByHeir(using random: inout RandomStream, intensity: Double) -> (Genome, [Mutation]) {
        guard intensity > 0 else { return (self, []) }
        var settled = self
        for trait in Trait.allCases { settled[trait] = 1 + (self[trait] - 1) / Golden.phi }
        let child = settled.inherited(using: &random, intensity: intensity).0
        return (child, Trait.allCases.filter { child[$0] != self[$0] }.map { Mutation(trait: $0, from: self[$0], to: child[$0]) })
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let stored = try decoder.singleValueContainer().decode([Double].self)
        guard stored.count == values.count, stored.allSatisfy(\.isFinite) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "a genome needs \(values.count) finite traits"))
        }
        for (trait, value) in zip(Trait.allCases, stored) { self[trait] = value }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(values)
    }

    func digest(into digest: inout StateDigest) {
        values.forEach { digest.add($0) }
    }

    func write(to writer: inout ByteWriter) {
        values.forEach { writer.put($0) }
    }

    init(reading reader: inout ByteReader) throws {
        self.init()
        // As it was written, even if the ranges have changed since.
        for trait in Trait.allCases.prefix(Trait.count(inVersion: reader.version)) {
            values[trait.rawValue] = try reader.double(in: 0.01...100, "\(trait)")
        }
    }
}

extension SimConfig {
    /// The configuration as a branch with this genome lives it. This is the only place
    /// where traits meet the values they influence.
    func expressed(by genome: Genome) -> SimConfig {
        var config = self
        config.growthVelocity *= genome[.growthVelocity]
        config.childScaleRatio = 1 + (childScaleRatio - 1) / genome[.branchingTendency]
        config.fibonacciUnit *= genome[.thresholdScale]
        config.goldenAngleVariation /= genome[.goldenAngleAdherence]
        config.spiralCurvature *= genome[.spiralCurvature]
        config.windingInclination *= genome[.spiralOrientation]
        config.torsion *= genome[.torsion]
        config.steeringStrength /= genome[.directionalPersistence]
        config.departureAngle *= genome[.departureAngle]
        config.structuralThickness *= genome[.structuralThickness]
        config.taperExponent *= genome[.taperingCoefficient]
        config.formVariation /= genome[.symmetryTendency]
        config.sensingRange *= genome[.spatialSensitivity]
        config.collectionRate *= genome[.energyCollection]
        config.maintenanceCost *= genome[.maintenanceCost]
        config.regenerationRate *= genome[.regenerationTendency]
        config.lifespan *= genome[.longevity]
        config.membraneDensity *= genome[.membraneFormation]
        config.membraneElasticity *= genome[.membraneElasticity]
        return config
    }
}
