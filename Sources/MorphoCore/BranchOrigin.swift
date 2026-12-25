import Foundation
import simd

extension Branch {
    /// Where and how a branch comes into being.
    struct Origin {
        var parent: BranchID?
        var mother: Branch?
        var childOrdinal = 0
        var generation = 0
        var lineage: BranchID
        /// Whether it is born to lead, see `Succession`.
        var isHeir = false
        var attachS = 0.0
        var attachNode = 0
        var pathDistance = 0.0
        /// Birth time, as scheduled and before rounding.
        var time = 0.0
        var exactTime = 0.0
        var scale = 1.0
        var sense = 1.0
        var position = SIMD3<Double>.zero
        /// The normal points straight away from the parent.
        var frame: Frame
        var identity: UInt64
        var genome = Genome()
        var mutations: [Mutation] = []
        /// The branch's own stream, seeded by `identity`.
        var random: RandomStream
    }

    /// The origin of a child that emerges at arc length `s` in direction `azimuth` about
    /// the tangent. `lean`, if given, replaces the inherited departure angle.
    func bear(_ childID: BranchID, ordinal: Int, at s: Double, azimuth: Double, sense: Double,
              lean: Double? = nil, isHeir: Bool = false, time: Double, exactTime: Double, config: SimConfig) -> Origin {
        children.append(childID)
        taper.addSupport(for: ordinal, attachS: s)

        let childIdentity = RandomStream.identity(ofChild: ordinal, of: identity)
        var childRandom = RandomStream(seed: childIdentity, label: "growth")
        let (childGenome, childMutations) = isHeir
            ? genome.inheritedByHeir(using: &childRandom, intensity: config.mutationIntensity)
            : genome.inherited(using: &childRandom, intensity: config.mutationIntensity)
        let own = config.expressed(by: genome), childs = config.expressed(by: childGenome)
        let base = sample(at: s)
        let away = cos(azimuth) * base.frame.normal + sin(azimuth) * base.frame.binormal
        let departure = childs.varied(lean ?? childs.departureAngle, using: &childRandom)

        return Origin(parent: id, mother: self, childOrdinal: ordinal, generation: generation + 1,
                      lineage: lineage, isHeir: isHeir, attachS: s, attachNode: line.node(at: s),
                      pathDistance: pathDistanceAtBase + s, time: time,
                      exactTime: exactTime,
                      scale: isHeir ? own.heirScale(ofParent: scale) : own.childScale(ofParent: scale),
                      sense: sense,
                      position: base.position,
                      frame: Frame(tangent: cos(departure) * base.frame.tangent + sin(departure) * away,
                                   normal: away),
                      identity: childIdentity, genome: childGenome, mutations: childMutations,
                      random: childRandom)
    }
}

extension SimConfig {
    /// The parent's scale divided by `childScaleRatio`, softened so that it settles on
    /// `minimumScale` instead of shrinking for ever.
    func childScale(ofParent scale: Double) -> Double {
        scale - max(0, scale - minimumScale) * (1 - 1 / childScaleRatio)
    }
}
