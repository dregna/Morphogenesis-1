import Foundation

extension SimConfig {
    /// The last index at which a Fibonacci clock may begin, and the most milestones it counts.
    static let lastThresholdIndex = 100

    /// Values that nothing can live with, however strange a life may be allowed to be: they
    /// divide by zero, never let a loop end, or take all memory. Not whether it is a good life.
    private static let limits: [(name: String, field: KeyPath<SimConfig, Double>, range: ClosedRange<Double>)] = [
        ("timeStep", \.timeStep, 1e-5...100),
        ("latticeSpacing", \.latticeSpacing, 1e-3...100),
        ("growthVelocity", \.growthVelocity, 0...100),
        ("fibonacciUnit", \.fibonacciUnit, 1e-3...1e5),
        ("childScaleRatio", \.childScaleRatio, 1...1000),
        ("minimumScale", \.minimumScale, 1e-3...1),
        ("structuralThickness", \.structuralThickness, 1e-6...100),
        ("growthRadius", \.growthRadius, 1e-6...100),
        ("sectionStartRadius", \.sectionStartRadius, 1e-3...1e6),
        ("sectionEndRadius", \.sectionEndRadius, 1e-3...1e6),
        ("sectionBlend", \.sectionBlend, 0...1e6),
        ("maximumCurvature", \.maximumCurvature, 1e-6...1e3),
        ("thickening", \.thickening, 0...100),
        ("taperExponent", \.taperExponent, 0.01...10),
        ("pipeExponent", \.pipeExponent, 0.1...10),
        ("loadThickening", \.loadThickening, 0...100),
        ("ageThickening", \.ageThickening, 0...100),
        ("ageOfConsolidation", \.ageOfConsolidation, 1e-6...1e9),
        ("initialEnergy", \.initialEnergy, 0...1e6),
        ("mutationIntensity", \.mutationIntensity, 0...1e3),
        ("membraneDensity", \.membraneDensity, 0...1e3),
        ("steeringStrength", \.steeringStrength, 0...1e6),
        ("steeringCurvature", \.steeringCurvature, 0...1e3),
        ("sensingRange", \.sensingRange, 1e-6...1e3),
        ("yolk", \.yolk, 0...1e9),
        ("energyCapacity", \.energyCapacity, 1e-6...1e6),
        ("collectionRate", \.collectionRate, 0...1e6),
        ("growthCost", \.growthCost, 1e-9...1e6),
        ("maintenanceCost", \.maintenanceCost, 0...1e6),
        ("supportDistance", \.supportDistance, 1e-3...1e9),
        ("transportDistance", \.transportDistance, 1e-3...1e9),
        ("environmentSupply", \.environmentSupply, 0...1e9),
        ("environmentCapacity", \.environmentCapacity, 1e-6...1e9),
        ("environmentYield", \.environmentYield, 1e-9...1e9),
        ("environmentRecovery", \.environmentRecovery, 1e-3...1e9),
        ("lifespan", \.lifespan, 1e-3...1e9),
        ("persistenceAfterDeath", \.persistenceAfterDeath, 0...1e9),
        ("decayTime", \.decayTime, 1e-3...1e9),
        ("regenerationRate", \.regenerationRate, 0...1e6),
        ("matureRadius", \.matureRadius, 0...1e3),
        ("closingRadius", \.closingRadius, 1e-3...1e3),
        ("membraneSpan", \.membraneSpan, 1e-6...1e3),
        ("membraneLength", \.membraneLength, 0...1e3),
        ("membraneElasticity", \.membraneElasticity, 1e-6...1e6),
        ("membraneRelaxation", \.membraneRelaxation, 1e-6...1e9),
        ("membraneCost", \.membraneCost, 0...1e6),
        ("membraneUpkeep", \.membraneUpkeep, 0...1e3),
        ("membraneLifespan", \.membraneLifespan, 1e-3...1e9),
        ("membraneFade", \.membraneFade, 1e-6...1e9),
        ("fanDensity", \.fanDensity, 0...1e3),
        ("fanReach", \.fanReach, 1e-3...1e3),
        ("fanRoot", \.fanRoot, 1e-3...1e3),
        ("fanEndRoot", \.fanEndRoot, 1e-3...1e3),
        ("fanGrowth", \.fanGrowth, 0...1e3),
        ("fanIndifference", \.fanIndifference, 0...1e3),
        ("fanCost", \.fanCost, 0...1e6),
    ]

    private static let successionLimits: [(name: String, field: KeyPath<Succession, Double>, range: ClosedRange<Double>)] = [
        ("span", \.span, 1...1e9),
        ("notice", \.notice, 0...1e9),
        ("foresight", \.foresight, 0...1e9),
        ("pace", \.pace, 0...100),
        ("stride", \.stride, 1e-3...100),
        ("tenure", \.tenure, 1e-3...1e3),
        ("favour", \.favour, 0...1e6),
        ("haste", \.haste, 1e-3...1e3),
    ]

    /// Throws `SaveError.corrupt` with the name of a value that no organism can live with.
    /// Worth asking before one is grown from a file that somebody wrote by hand.
    public func validate() throws {
        func require(_ holds: Bool, _ name: String) throws {
            if !holds { throw SaveError.corrupt("configuration: \(name)") }
        }
        // Every field, those of later versions included.
        for (name, value) in Mirror(reflecting: self).children where name != "seed" {
            if let value = value as? Double { try require(abs(value) <= 1e9, name ?? "") }
            if let value = value as? Int { try require((0...1_000_000_000).contains(value), name ?? "") }
        }
        for limit in Self.limits { try require(limit.range.contains(self[keyPath: limit.field]), limit.name) }
        // Those that lives of before are without.
        try require(founderReach.map((1e-3...1e9).contains) ?? true, "founderReach")
        try require(youthfulSubstance.map((0.01...1).contains) ?? true, "youthfulSubstance")
        try require(youth.map((1e-6...1e9).contains) ?? true, "youth")
        // Neither says anything without the other.
        try require((youthfulSubstance == nil) == (youth == nil), "youth")
        if let succession {
            for (name, value) in Mirror(reflecting: succession).children {
                if let value = value as? Double { try require(abs(value) <= 1e9, "succession, \(name ?? "")") }
            }
            for limit in Self.successionLimits {
                try require(limit.range.contains(succession[keyPath: limit.field]), "succession, \(limit.name)")
            }
            try require((1...1000).contains(succession.leaders), "succession, leaders")
            try require(succession.girth.map((0.1...4).contains) ?? true, "succession, girth")
            try require(succession.dusk.map((1...1e9).contains) ?? true, "succession, dusk")
            try require(succession.family.map((1...1_000_000).contains) ?? true, "succession, family")
            try require(succession.reach.map((1...1e6).contains) ?? true, "succession, reach")
            try require(succession.axisReach.map((1...1e6).contains) ?? true, "succession, axisReach")
            try require(succession.outward.map((0...1).contains) ?? true, "succession, outward")
            try require((1...Self.lastThresholdIndex).contains(succession.heirIndex), "succession, heirIndex")
            // No limb of such a life goes on for ever.
            try require(founderReach == nil, "founderReach")
        }
        try require((1...Self.lastThresholdIndex).contains(firstThresholdIndex), "firstThresholdIndex")
        try require((1...1_000_000).contains(structureInterval), "structureInterval")
        try require((1...1_000_000).contains(economyInterval), "economyInterval")
        try require(maxLiving > 0, "maxLiving")
        try require(maxActiveTips > 0, "maxActiveTips")
        try require(maxRetained > 0, "maxRetained")
        // No step may lay down more than a stretch of its lattice.
        try require(growthVelocity * timeStep / latticeSpacing <= 1000, "timeStep")
    }

    /// By name, so that files from before a field was added still load, with the value of that time.
    func write(to writer: inout ByteWriter) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        Self.allowEverything(in: encoder)
        // Numbers and truth values can then always be coded.
        writer.put(block: [UInt8](try! encoder.encode(self)))
    }

    static func allowEverything(in encoder: JSONEncoder) {
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf",
                                                                      nan: "nan")
    }

    init(reading reader: inout ByteReader) throws {
        let content = Data(try reader.block())
        // Refuses whatever is not a finite number.
        guard let config = try? JSONDecoder().decode(SimConfig.self, from: content) else {
            throw SaveError.corrupt("configuration")
        }
        self = config
        // Nothing of their state is in earlier files.
        try reader.require(config.succession == nil || reader.version >= 2, "configuration: succession")
        try validate()
    }
}
