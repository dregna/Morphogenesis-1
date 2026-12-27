import Foundation
import simd

/// The factors of SPEC §13's growth score, all between 0 and 1.
struct GrowthScore {
    /// Agreement with the direction in which the branch was born.
    var inheritedDirection = 0.0
    /// How far the way is clear.
    var availableSpace = 0.0
    /// Agreement with the direction in which energy lies; ½ where there is none to follow.
    var energyOpportunity = 0.0
    /// Agreement with the golden spiral.
    var spiralAlignment = 0.0
    /// Tissue all around, more so ahead.
    var crowding = 0.0
    /// The nearest thing in the way.
    var collisionRisk = 0.0
    /// The bend it takes from the present course.
    var structuralCost = 0.0
    var inheritedVariation = 0.0

    /// The weighted sum, normalised to stay between −1 and 1.
    var total: Double {
        let gains = 0.25 * inheritedDirection + availableSpace + energyOpportunity + spiralAlignment
            + 0.15 * inheritedVariation
        let costs = crowding + 2 * collisionRisk + 0.25 * structuralCost
        return (gains - costs) / 3.4
    }
}

/// Chooses how a tip should depart from its spiral, from what it senses around it.
struct Steering {
    /// Tissue within the sensing range, as seen from the tip.
    struct Neighbour {
        /// Unit vector toward it.
        var direction: SIMD3<Double>
        /// 1 at contact, 0 at the limit of the range.
        var proximity: Double
        /// 1 for tissue at least as thick as the tip itself, less for finer tissue.
        var weight: Double
    }

    /// The tip's frame.
    var frame: Frame
    /// The curvature vector of the spiral alone, in that frame.
    var spiral: SIMD2<Double>
    var scale: Double
    var birthDirection: SIMD3<Double>
    /// Direction toward energy, with a length of 0 (neutral) to 1.
    var energyOpportunity = SIMD3<Double>.zero
    var neighbours: [Neighbour] = []

    /// Angle between the spiral's course and the candidates around it.
    private static let tilt = 0.6
    private static let candidateCount = 8
    /// How decisively a better score wins.
    private static let decisiveness = 5.0

    /// The curvature to add to the spiral, in the tip's frame. The candidates lie evenly
    /// about the spiral's own course, so where nothing favours any of them the answer is
    /// zero, and it never exceeds `config.steeringCurvature / scale`.
    /// `config` is the branch's own, as its genome expresses it.
    func curvature(config: SimConfig, random: inout RandomStream) -> SIMD2<Double> {
        let course = frame.bent(by: spiral, ds: scale).frame
        var sum = SIMD3<Double>.zero, weights = 0.0
        func consider(_ direction: SIMD3<Double>) {
            let score = self.score(direction, course: course.tangent, variation: random.unit())
            let weight = exp(Self.decisiveness * score.total)
            sum += weight * direction
            weights += weight
        }
        consider(course.tangent)
        for k in 0..<Self.candidateCount {
            let angle = 2 * Double.pi * Double(k) / Double(Self.candidateCount)
            let side = cos(angle) * course.normal + sin(angle) * course.binormal
            consider(cos(Self.tilt) * course.tangent + sin(Self.tilt) * side)
        }
        let mean = sum / weights
        // Measured in the course's own frame, which parallel transport ties to the tip's.
        let deviation = SIMD2(simd_dot(mean, course.normal), simd_dot(mean, course.binormal)) / sin(Self.tilt)
        let wish = config.steeringStrength * deviation
        return wish / max(1, simd_length(wish)) * config.steeringCurvature / scale
    }

    func score(_ direction: SIMD3<Double>, course: SIMD3<Double>, variation: Double) -> GrowthScore {
        func agreement(_ other: SIMD3<Double>) -> Double { (1 + simd_dot(direction, other)) / 2 }
        var score = GrowthScore()
        score.inheritedDirection = agreement(birthDirection)
        score.energyOpportunity = agreement(energyOpportunity)
        score.spiralAlignment = agreement(course)
        score.structuralCost = 1 - agreement(frame.tangent)
        score.inheritedVariation = variation

        // Summed in whole units of 2^-32, so that the order of neighbours is immaterial.
        var blocked = 0.0, crowdUnits = 0
        for neighbour in neighbours {
            let ahead = simd_dot(direction, neighbour.direction)
            let presence = neighbour.weight * neighbour.proximity
            crowdUnits += Int(presence * (1 + ahead) / 2 * 0x1p32)
            if ahead > 0 { score.collisionRisk = max(score.collisionRisk, presence * ahead * ahead) }
            if ahead > 0.8 { blocked = max(blocked, presence) }
        }
        score.availableSpace = 1 - blocked
        let crowd = Double(crowdUnits) * 0x1p-32
        score.crowding = crowd / (1 + crowd)
        return score
    }
}

extension Branch {
    /// How much a membrane weighs as an obstacle, relative to a limb.
    private static let membraneWeight = 0.6

    /// Looks around from the tip and turns `steering` toward what it finds.
    /// `buffer` is scratch space, reused between calls.
    func sense(_ tissue: SpatialHash, veil: SpatialHash, source: SIMD3<Double>? = nil, config: SimConfig, buffer: inout [SpatialHash.Entry]) {
        let config = config.expressed(by: genome)
        let tip = sample(at: length)
        let range = config.sensingRange * scale
        // A tip that is deep inside a limb senses that limb and nothing finer.
        tissue.collect(around: tip.position, reach: range + tip.radius, opaque: true, into: &buffer)
        examine(buffer, tip: tip)
        // A closing spiral no longer responds.
        guard closingLength == nil else { return }

        var view = Steering(frame: tip.frame, spiral: tipBend - steering, scale: scale,
                            birthDirection: base.frame.tangent, energyOpportunity: energyOpportunity)
        view.neighbours.reserveCapacity(buffer.count)
        for entry in buffer where entry.radius > 0 && !isOwnBase(entry, range: range) {
            let offset = entry.position - tip.position
            let distance = simd_length(offset)
            guard distance > 1e-9 else { continue }
            let gap = distance - Double(entry.radius) - tip.radius
            view.neighbours.append(.init(direction: offset / distance,
                                         proximity: min(max(1 - gap / range, 0), 1),
                                         weight: min(1, Double(entry.radius) / tip.radius)))
        }
        if veil.count > 0 {
            veil.collect(around: tip.position, reach: range + tip.radius, into: &buffer)
            // Those that hang on this branch follow its tip and are not in its way.
            for entry in buffer where entry.radius > 0
                && !(entry.branch < 0 ? fans.contains(-entry.branch) : membranes.contains(entry.branch)) {
                let offset = entry.position - tip.position
                let distance = simd_length(offset)
                guard distance > 1e-9 else { continue }
                let gap = distance - Double(entry.radius) - tip.radius
                view.neighbours.append(.init(direction: offset / distance, proximity: min(max(1 - gap / range, 0), 1),
                                             weight: Self.membraneWeight))
            }
        }
        isCrowded = !view.neighbours.isEmpty
        // Halfway at a time, so that the curvature changes gradually.
        steering += (view.curvature(config: config, random: &random) + homeward(from: tip, config) + (source.map { outward(from: $0, tip: tip, config) } ?? .zero) - steering) / 2
    }

    /// Learns from the tissue around the tip whether another limb has engulfed it, and
    /// which one it touches.
    func examine(_ entries: [SpatialHash.Entry], tip: Node) {
        isEngulfed = false
        contact = nil
        // A child starts on its parent's centreline and needs some length to emerge.
        let emerged = length > 2 * scale + (mother.map { 2 * $0.taper.radius(at: attachS) } ?? 0)
        for entry in entries where entry.radius > 0 && entry.branch != id {
            if entry.branch == parent && !emerged { continue }
            let gap = simd_distance(entry.position, tip.position) - Double(entry.radius)
            if gap < 0 { isEngulfed = true }
            if gap < 2 * tip.radius, entry.branch != parent, !children.contains(entry.branch) {
                contact = min(contact ?? .max, entry.branch)
            }
        }
    }

    /// The tissue a tip has just grown from is no obstacle: its own last stretch and, for
    /// a newborn, the parent about the place where it emerged.
    private func isOwnBase(_ entry: SpatialHash.Entry, range: Double) -> Bool {
        if entry.branch == id { return length - Double(entry.node) * spacing < 2 * range }
        return entry.branch == parent && length < range
            && simd_distance(entry.position, base.position) < 2 * range
    }
}
