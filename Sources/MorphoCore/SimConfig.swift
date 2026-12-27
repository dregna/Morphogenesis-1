import Foundation

/// Every tunable that affects biology. Presentation settings (camera, materials,
/// quality) live elsewhere and never reach the simulation.
///
/// To add a field: give it its standard value here and add its line to `init(from:)`,
/// so that older files without the key still load. A saved life without the key goes on with
/// that value, so it must be the one that leaves such a life as it was: a new influence is off
/// by default or has just the strength it had as a constant. A new default for a field that
/// exists is no such matter, since saves hold every value.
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
    /// Radius of a growing tip at scale 1.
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
    /// section size and roll) from the values above, for a founder's symmetry tendency.
    public var formVariation: Double = 0.2
    /// The tightest a branch can bend at scale 1, whatever its traits and surroundings.
    public var maximumCurvature: Double = 0.625

    // Structure, see `Taper`.
    /// Widening behind the tip, in tip radii per unit length at scale 1. Zero switches
    /// all thickening off.
    public var thickening: Double = 0.45
    /// Radius behind the tip grows as this power of the distance from it.
    public var taperExponent: Double = 0.9
    /// Exponent n of the pipe model: 2 conserves cross-section, 3 lets it taper.
    public var pipeExponent: Double = 2.5
    /// Radius needed to carry a unit of supported mass; the need grows as its cube root.
    public var loadThickening: Double = 0.1
    /// Extra widening that age brings in the end, as a fraction, and the age at which
    /// half of it is reached, in lengths grown at the standard velocity.
    public var ageThickening: Double = 0.4
    public var ageOfConsolidation: Double = 55
    /// Every branch adapts its structure once in this many steps.
    public var structureInterval: Int = 16

    /// Energy the seed and each new branch start with.
    public var initialEnergy: Double = 1

    // Influences layered on the law.
    public var mutationIntensity: Double = 1
    public var membraneDensity: Double = 1
    /// How strongly surroundings steer a tip, up to `steeringCurvature`. Zero leaves
    /// `Branch.steering` untouched.
    public var steeringStrength: Double = 1
    /// The largest curvature that guidance adds to the spiral, at scale 1.
    public var steeringCurvature: Double = 0.25
    /// How far a tip senses the tissue around it, at scale 1.
    public var sensingRange: Double = 2
    public var energyLimited: Bool = true

    // Living economy, active while `energyLimited`.
    /// The economy settles accounts once in this many steps, and acts on them in between.
    public var economyInterval: Int = 16
    /// Energy laid down in the seed. While it lasts it meets every need, so the young
    /// organism grows by the law alone; after that it lives on what it collects.
    public var yolk: Double = 258
    /// Energy a branch can store, at scale 1. All energies are proportional to scale.
    public var energyCapacity: Double = 2
    /// Energy per second a growing tip collects in the richest surroundings, at scale 1.
    public var collectionRate: Double = 0.1
    /// Energy per second that growth at the standard velocity takes, at scale 1.
    public var growthCost: Double = 0.03
    /// Energy per second a young branch needs to live, at scale 1.
    public var maintenanceCost: Double = 0.01
    /// Distance from the origin, along the branches, at which a growing tip's maintenance
    /// has doubled. This is what bounds the organism's extent.
    public var supportDistance: Double = 100
    /// Distance over which transported energy falls to 1/e.
    public var transportDistance: Double = 80
    /// Energy per second that the whole environment can yield; collectors share it.
    public var environmentSupply: Double = 9
    /// Energy that empties one cell of the environment.
    public var environmentCapacity: Double = 100
    /// Demand, in energy per second, at which collectors in one cell get half of what they
    /// would get alone.
    public var environmentYield: Double = 0.3
    /// Time in seconds in which an emptied cell recovers to 1/e of its deficit.
    public var environmentRecovery: Double = 240
    /// Age in seconds at which a branch of scale 1 turns senescent. Finer ones age faster.
    public var lifespan: Double = 2400
    /// Seconds for which dead tissue of scale 1 stands before it decays, and the time
    /// that its decay takes.
    public var persistenceAfterDeath: Double = 150
    public var decayTime: Double = 700
    /// Rate per second at which vigorous resting tissue of scale 1 opens growth centres.
    public var regenerationRate: Double = 0.012
    /// Largest share of living branches that may be fused to another.
    public var fusionShare: Double = 0.01
    // Budgets. They act through the price of energy, never as cut-offs.
    /// Living branches.
    public var maxLiving: Int = 6000
    /// Growing tips.
    public var maxActiveTips: Int = 1500
    /// Branches physically present, dead ones included.
    public var maxRetained: Int = 12000
    /// Radius that a limb of scale 1 reaches at maturity. Its bends stay wide enough for it.
    public var matureRadius: Double = 6
    /// Radius of curvature in the heart of a closed fiddlehead, at scale 1.
    public var closingRadius: Double = 0.35

    // Membranes, see `Membrane`. `membraneDensity` scales their score and that of fans; zero prevents both.
    /// Widest gap between the surfaces of two branches that a membrane spans, at size 1, see `Membrane.size`.
    public var membraneSpan: Double = 5
    /// Longest stretch of a branch that one membrane takes up, at size 1.
    public var membraneLength: Double = 13
    /// Membranes grow into a closing spiral until its radius of curvature has shrunk to
    /// this, at size 1: between great limbs, some three times the limb's own radius.
    public var membraneCurl: Double = 3
    /// Score, 0 to 1, that a pair of branches needs to form a membrane.
    public var membraneThreshold: Double = 0.6
    /// What the threshold rises by for each membrane per living branch, between twigs. The
    /// stouter the branches, the less it rises.
    public var membraneRestraint: Double = 3
    /// How far the threshold moves with a family's inherited affinity, per deviation.
    public var membraneClustering: Double = 0.28
    /// What the threshold is lower for frills, whose places are few.
    public var membraneFrillBonus: Double = 0.3
    /// Speed at which a web follows its branches, relative to the slower one in full vigour.
    public var membraneGrowth: Double = 0.6
    /// Thickness of a mature sheet at size 1.
    public var membraneThickness: Double = 0.05
    /// Relative stretch at which a sheet begins to tear.
    public var membraneElasticity: Double = 0.35
    /// Seconds in which well-fed tissue widens to 1/e of what it is stretched by. This and the
    /// times below are for fine growth; stouter webs take longer.
    public var membraneRelaxation: Double = 12
    /// Energy bound in a sheet per unit area, at scale 1. Finer sheets take more per area.
    public var membraneCost: Double = 0.05
    /// Share of that energy that a young sheet uses per second.
    public var membraneUpkeep: Double = 0.004
    /// Age in seconds at which a sheet of size 1 begins to fail.
    public var membraneLifespan: Double = 1500
    /// Seconds in which a sheet fades away once a branch lets go of it. Hunger takes twice as long.
    public var membraneFade: Double = 40
    /// Membranes that may exist at once.
    public var maxMembranes: Int = 400
    /// Weights of the factors in the score, see `MembraneScore`.
    public var membraneProximityWeight: Double = 1
    public var membraneAncestryWeight: Double = 0.75
    public var membraneCurvatureWeight: Double = 0.5
    public var membraneTensionWeight: Double = 1
    public var membraneVelocityWeight: Double = 0.4
    public var membraneAgeWeight: Double = 0.75
    public var membraneEnergyWeight: Double = 0.5
    public var membraneSpaceWeight: Double = 1

    // Fans, see `Fan`. Upkeep, thickness, elasticity and lifespan are as for membranes, and so
    // are the weights and the clustering in the score.
    /// Scales the score of fans on top of `membraneDensity`. Zero prevents fans alone.
    public var fanDensity: Double = 1
    /// Score, 0 to 1, that a limb needs to form a fan.
    public var fanThreshold: Double = 0.62
    /// What the threshold rises by for each fan per living branch, on twigs. The stouter the limb, the less it rises.
    public var fanRestraint: Double = 6
    /// How far the longest ribs reach from the centreline, at size 1, see `Fan.size`.
    public var fanReach: Double = 8
    /// Length of the stretch of a limb that a fan takes up, at size 1.
    public var fanRoot: Double = 7
    /// Share of great limbs that end in an open sweep, for a fan around the tip, instead of
    /// a fiddlehead. Rises and falls with the inclination to form fans; finer limbs do it less.
    public var fanEnds: Double = 0.35
    /// What the threshold is lower for the fans around such ends, since limbs run out for them.
    public var fanEndBonus: Double = 0.25
    /// Length of the last stretch of such a limb that its end fan takes up, at size 1. Up to
    /// 1.75 times as much where the limb is stouter further back.
    public var fanEndRoot: Double = 4
    /// Speed at which ribs grow, relative to the limb's own in full vigour.
    public var fanGrowth: Double = 0.8
    /// Radius of the finest tissue that stops a rib, relative to the size of the fan.
    public var fanIndifference: Double = 0.15
    /// Energy bound in a fan per unit area, at scale 1. Finer ones take more per area.
    public var fanCost: Double = 0.03
    /// Fans that may exist at once.
    public var maxFans: Int = 200

    // The founder and its youth. Lives from before there were these are without them, and then neither their files nor their digests have them.
    /// The length up to which the founder keeps the pace that its vigour allows. Beyond it goes ever more slowly, and never
    /// ends. Nil lets it close and come to rest like any other limb.
    public var founderReach: Double?
    /// How much a newborn organism's trunk widens behind its tip, as a share of what it does later, see `substance`.
    /// Nil if the young are as stout as the old.
    public var youthfulSubstance: Double?
    /// Age of the organism at which nothing of that is left, in lengths grown at the standard velocity.
    public var youth: Double?

    /// How the lead passes on and the oldest withers, so that nothing lasts for ever. Nil for lives with one trunk.
    public var succession: Succession?

    /// A life without a centre, see `Succession`.
    public static let endless: SimConfig = {
        var config = SimConfig.standard
        config.founderReach = nil
        config.environmentSupply = 14.3
        config.succession = Succession()
        // With three axes, each as stout as all that it bears together, one always looked like the trunk, and where that broke off like its foot.
        config.succession?.leaders = 4
        config.succession?.girth = 0.45
        // What has grown stays, and the body grows on outward for ever. What is oldest is forgotten, but only so
        // long after it has given way that whoever shows the body has had it out of the picture by then, see `Departed`.
        config.succession?.dusk = 3000
        config.succession?.span = 2500
        // The lead passes on from limb to limb, each a great one and none a trunk, and it is settled early which side of a fork goes on.
        config.succession?.axisReach = 100
        config.succession?.foresight = 1700
        config.succession?.family = 80
        config.succession?.reach = 45
        config.succession?.outward = 0.35
        config.maxLiving = 9000
        config.maxRetained = 24_000
        // The sheets that stand on stout limbs are younger here than in other lives, on average a quarter of their
        // lifespan and not half of it or more, and axes grow at half the pace. Spreading as
        // slowly, most would still be small. So they spread faster, are cheaper to lay down and to keep, and may become larger.
        config.membraneGrowth = 2.4
        config.membraneSpan = 8
        config.membraneLength = 22
        config.membraneRestraint = 4
        config.membraneCost = 0.035
        config.membraneUpkeep = 0.001
        config.fanGrowth = 3
        config.fanReach = 11
        config.fanRoot = 10
        config.fanRestraint = 8
        config.fanCost = 0.02
        return config
    }()

    /// What the application begins new lives with. A life that has begun keeps what it was born with.
    public static let forNewLives = endless

    /// What lives with one trunk were last born with. `SimConfig()` is what they were born with at first.
    public static let standard: SimConfig = {
        var config = SimConfig()
        config.founderReach = 55
        config.youthfulSubstance = 0.2
        config.youth = 55
        return config
    }()

    /// The pure law of SPEC §05: equal velocities, unscaled thresholds, exact golden
    /// angle, and no deviation, mutation, thickening, energy limit or steering.
    public static let referenceLaw: SimConfig = {
        var config = SimConfig()
        config.childScaleRatio = 1
        config.goldenAngleVariation = 0
        config.formVariation = 0
        config.thickening = 0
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
        try read(.maximumCurvature, into: &maximumCurvature)
        try read(.thickening, into: &thickening)
        try read(.taperExponent, into: &taperExponent)
        try read(.pipeExponent, into: &pipeExponent)
        try read(.loadThickening, into: &loadThickening)
        try read(.ageThickening, into: &ageThickening)
        try read(.ageOfConsolidation, into: &ageOfConsolidation)
        try read(.structureInterval, into: &structureInterval)
        try read(.initialEnergy, into: &initialEnergy)
        try read(.mutationIntensity, into: &mutationIntensity)
        try read(.membraneDensity, into: &membraneDensity)
        try read(.steeringStrength, into: &steeringStrength)
        try read(.steeringCurvature, into: &steeringCurvature)
        try read(.sensingRange, into: &sensingRange)
        try read(.energyLimited, into: &energyLimited)
        try read(.economyInterval, into: &economyInterval)
        try read(.yolk, into: &yolk)
        try read(.energyCapacity, into: &energyCapacity)
        try read(.collectionRate, into: &collectionRate)
        try read(.growthCost, into: &growthCost)
        try read(.maintenanceCost, into: &maintenanceCost)
        try read(.supportDistance, into: &supportDistance)
        try read(.transportDistance, into: &transportDistance)
        try read(.environmentSupply, into: &environmentSupply)
        try read(.environmentCapacity, into: &environmentCapacity)
        try read(.environmentYield, into: &environmentYield)
        try read(.environmentRecovery, into: &environmentRecovery)
        try read(.lifespan, into: &lifespan)
        try read(.persistenceAfterDeath, into: &persistenceAfterDeath)
        try read(.decayTime, into: &decayTime)
        try read(.regenerationRate, into: &regenerationRate)
        try read(.fusionShare, into: &fusionShare)
        try read(.maxLiving, into: &maxLiving)
        try read(.maxActiveTips, into: &maxActiveTips)
        try read(.maxRetained, into: &maxRetained)
        try read(.matureRadius, into: &matureRadius)
        try read(.closingRadius, into: &closingRadius)
        try read(.membraneSpan, into: &membraneSpan)
        try read(.membraneLength, into: &membraneLength)
        try read(.membraneCurl, into: &membraneCurl)
        try read(.membraneThreshold, into: &membraneThreshold)
        try read(.membraneRestraint, into: &membraneRestraint)
        try read(.membraneClustering, into: &membraneClustering)
        try read(.membraneFrillBonus, into: &membraneFrillBonus)
        try read(.membraneGrowth, into: &membraneGrowth)
        try read(.membraneThickness, into: &membraneThickness)
        try read(.membraneElasticity, into: &membraneElasticity)
        try read(.membraneRelaxation, into: &membraneRelaxation)
        try read(.membraneCost, into: &membraneCost)
        try read(.membraneUpkeep, into: &membraneUpkeep)
        try read(.membraneLifespan, into: &membraneLifespan)
        try read(.membraneFade, into: &membraneFade)
        try read(.maxMembranes, into: &maxMembranes)
        try read(.membraneProximityWeight, into: &membraneProximityWeight)
        try read(.membraneAncestryWeight, into: &membraneAncestryWeight)
        try read(.membraneCurvatureWeight, into: &membraneCurvatureWeight)
        try read(.membraneTensionWeight, into: &membraneTensionWeight)
        try read(.membraneVelocityWeight, into: &membraneVelocityWeight)
        try read(.membraneAgeWeight, into: &membraneAgeWeight)
        try read(.membraneEnergyWeight, into: &membraneEnergyWeight)
        try read(.membraneSpaceWeight, into: &membraneSpaceWeight)
        try read(.fanDensity, into: &fanDensity)
        try read(.fanThreshold, into: &fanThreshold)
        try read(.fanRestraint, into: &fanRestraint)
        try read(.fanReach, into: &fanReach)
        try read(.fanRoot, into: &fanRoot)
        try read(.fanEnds, into: &fanEnds)
        try read(.fanEndBonus, into: &fanEndBonus)
        try read(.fanEndRoot, into: &fanEndRoot)
        try read(.fanGrowth, into: &fanGrowth)
        try read(.fanIndifference, into: &fanIndifference)
        try read(.fanCost, into: &fanCost)
        try read(.maxFans, into: &maxFans)
        founderReach = try values.decodeIfPresent(Double.self, forKey: .founderReach)
        youthfulSubstance = try values.decodeIfPresent(Double.self, forKey: .youthfulSubstance)
        youth = try values.decodeIfPresent(Double.self, forKey: .youth)
        succession = try values.decodeIfPresent(Succession.self, forKey: .succession)
    }

    func digest(into digest: inout StateDigest) {
        // By way of its coded form, so that no field can be forgotten.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        Self.allowEverything(in: encoder)
        // Numbers and truth values can then always be coded.
        for byte in try! encoder.encode(self) { digest.add(Int(byte)) }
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
