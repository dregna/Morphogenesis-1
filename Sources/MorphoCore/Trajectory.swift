import Foundation
import simd

/// Plans the course of one branch: golden-spiral sections that open from a tight curl
/// to a wide sweep, each blending into the next, in a winding plane that turns slowly
/// with torsion and by a larger roll between sections.
///
/// The course is a sequence of bends, one per lattice cell. A bend is a curvature
/// vector (toward the normal, toward the binormal) in the branch's transported frame,
/// so guidance is simply another vector added to it.
struct Trajectory: Equatable {
    /// +1, or −1 for the mirror image.
    let sense: Double
    /// Direction of the first bend, as an angle from the normal toward the binormal.
    let firstDirection: Double

    let scale: Double
    /// Arc length at which the current section starts.
    private var sectionStart = 0.0
    /// Winding direction at the start of the current section.
    private var sectionDirection: Double
    /// Curvature the current section takes over from; nil in the first section.
    private var inheritedCurvature: Double?
    private var roll = 0.0
    private var torsion: Double
    private var endRadius: Double
    /// Radius of curvature at which this branch's sections start, at scale 1. A limb that
    /// will be thick needs wide bends, or it would fold into its own curl.
    private let startRadius: Double
    /// The last section, once the branch closes.
    private var closing: Closing?

    /// A golden spiral wound inward, whose radius of curvature shrinks to `tightRadius`; or
    /// one that opens from there, for a limb that ends in a sweep.
    private struct Closing: Equatable {
        var isOpen = false
        var start, end, tightRadius, inheritedCurvature, direction: Double
        /// Length over which it takes over from the last section.
        var blend: Double

        func bend(at s: Double, ds: Double) -> SIMD2<Double> {
            // κ = 1/(b·(distance to the pole)).
            let way = isOpen ? s + ds / 2 - start : max(end - s - ds / 2, 0)
            let toPole = way + tightRadius / Golden.spiralB
            let x = blend > 0 ? min(max((s - start) / blend, 0), 1) : 1
            let own = 1 / (Golden.spiralB * toPole)
            let bend = inheritedCurvature + (own - inheritedCurvature) * x * x * (3 - 2 * x)
            return bend * SIMD2(cos(direction), sin(direction))
        }

        /// The turns from start to end, summed over the very cells that will be grown.
        func turns(from tip: ClosingTip) -> Double {
            var angle = (min(Double(tip.nextNode) * tip.spacing, end) - start) * simd_length(tip.bend)
            var steering = tip.steering, node = tip.nextNode
            while case let s = Double(node) * tip.spacing, s < end {
                steering *= Trajectory.steeringFade
                angle += simd_length(bend(at: s, ds: tip.spacing) + steering) * min(tip.spacing, end - s)
                node += 1
            }
            return angle / (2 * .pi)
        }
    }

    /// Where and how a branch stands when it begins to close.
    struct ClosingTip {
        var length: Double
        /// The limb's present radius.
        var radius: Double
        /// The bend of the cell that the tip is in, and the node at which that cell ends.
        var bend: SIMD2<Double>
        var nextNode: Int
        var spacing: Double
        var steering: SIMD2<Double>
        /// The most that the limb may have been bent so far, see `nextBend`.
        var most = Double.infinity
    }

    /// Arc length at which the closing section starts, once there is one.
    var closingStart: Double? { closing?.start }
    /// Arc length at which the branch ends.
    var closingEnd: Double? { closing?.end }
    /// Whether that section is an open sweep and not a fiddlehead.
    var endsOpen: Bool { closing?.isOpen ?? false }

    /// Guidance fades by this factor per cell once a branch closes.
    static let steeringFade = 0.8
    /// A closing spiral winds once to twice. Plans keep a little inside of that.
    private static let closingTurns = 1.02...1.95
    /// The same for an open sweep.
    private static let sweepTurns = 0.12...0.35
    /// The most by which an open sweep goes on after the last child, at size 1.
    private static let sweepLength = 8.0

    init(scale: Double, sense: Double, config: SimConfig, random: inout RandomStream) {
        self.scale = scale
        self.sense = sense
        firstDirection = sense * config.varied(config.windingInclination, using: &random)
        sectionDirection = firstDirection
        torsion = config.varied(config.torsion, using: &random)
        startRadius = max(config.sectionStartRadius, 1.5 * config.expectedRadius(scale: scale) / scale)
        endRadius = config.varied(config.sectionEndRadius, using: &random) * startRadius / config.sectionStartRadius
    }

    /// Radius of curvature in the heart of the smallest fiddlehead, at scale 1.
    private static let tightestHeart = 0.15

    /// Plans the closing section from the `tip` on: one to two turns, extended so that it
    /// ends well past the last of the `milestones` within it. Returns the length at which
    /// the branch ends.
    mutating func close(at tip: ClosingTip, milestones: (Int) -> Double, config: SimConfig) -> Double {
        let s = tip.length
        // Wide enough for the limb's own thickness, present and to come.
        var heart = max(config.closingRadius * scale,
                        min(0.5 * config.expectedRadius(scale: scale), 0.8 * tip.radius))
        let turn = pow(Golden.phi, 4)
        let present = min(curvature(at: s, config: config), tip.most)
        let direction = direction(at: s, config: config)
        func spiral(to end: Double, heart: Double) -> Closing {
            // It takes over early enough to leave most of the way to itself.
            Closing(start: s, end: end, tightRadius: heart, inheritedCurvature: present, direction: direction,
                    blend: min(config.sectionBlend * scale, (end - s) / 4))
        }
        func turns(to end: Double, heart: Double) -> Double { spiral(to: end, heart: heart).turns(from: tip) }

        let opening = min(max(1 / present, turn * heart), 2.5 * turn * heart)
        var end = s + (opening - heart) / Golden.spiralB
        /// The gentler start takes some of the turn away, which more length makes up for.
        func completeTurn() {
            let step = max(tip.spacing, (end - s) / 50)
            while turns(to: end, heart: heart) < Self.closingTurns.lowerBound { end += step }
        }
        completeTurn()
        // Where a tighter curl fits in before the next milestone, the branch settles for
        // that, so that a failing limb does not have to bear yet another child.
        let last = milestones(0) - 0.25 * scale
        let tightest = Self.tightestHeart * scale
        if end > last, last > s, heart <= config.closingRadius * scale,
           turns(to: last, heart: tightest) >= Self.closingTurns.lowerBound {
            end = last
            while turns(to: end, heart: heart) < Self.closingTurns.lowerBound { heart = max(0.97 * heart, tightest) }
        }
        let margin = 2 * scale + heart
        var index = 0
        while milestones(index) <= end {
            end = max(end, milestones(index) + margin)
            index += 1
            completeTurn()
        }
        // A long way to go makes for a wide curl, not for more turns.
        while turns(to: end, heart: heart) > Self.closingTurns.upperBound { heart *= 1.03 }
        closing = spiral(to: end, heart: heart)
        return end
    }

    /// Plans an open end instead: a golden spiral that unwinds by well under a turn, on which
    /// the limb runs out. Returns the length at which the branch ends. It bears the same
    /// children as with a fiddlehead, but does not go on for long after the last, whose load
    /// keeps it stout up to there.
    mutating func sweep(from tip: ClosingTip, milestones: (Int) -> Double, config: SimConfig) -> Double {
        let s = tip.length, present = min(curvature(at: s, config: config), tip.most), direction = direction(at: s, config: config)
        let furthest = close(at: tip, milestones: milestones, config: config)
        var last = s, index = 0
        while milestones(index) <= furthest {
            last = milestones(index)
            index += 1
        }
        let stoutness = min(0.5 * config.expectedRadius(scale: scale), 0.8 * tip.radius)
        let end = min(furthest, last + Self.sweepLength * (scale * scale + stoutness * stoutness).squareRoot())
        func sweep(_ radius: Double) -> Closing {
            Closing(isOpen: true, start: s, end: end, tightRadius: radius, inheritedCurvature: present,
                    direction: direction, blend: min(config.sectionBlend * scale, (end - s) / 4))
        }
        // It carries on as the limb curves now, or as near to that as the turns allow.
        var radius = 1 / present
        while sweep(radius).turns(from: tip) > Self.sweepTurns.upperBound, radius < 1000 * scale { radius *= 1.05 }
        while sweep(radius).turns(from: tip) < Self.sweepTurns.lowerBound, radius > startRadius * scale {
            radius /= 1.05
        }
        closing = sweep(radius)
        return end
    }

    /// The bend of the cell [s, s + ds]. Cells must be requested in order.
    /// `steering` is the curvature that guidance adds to the spiral's own. `config` is
    /// the branch's own, as its genome expresses it, here and in `init`. `most` bounds the sum of all bends,
    /// for a limb that will be stouter than its scale says.
    mutating func nextBend(at s: Double, ds: Double, steering: SIMD2<Double>, most: Double = .infinity,
                           config: SimConfig, random: inout RandomStream) -> SIMD2<Double> {
        if let closing {
            return closing.bend(at: s, ds: ds) + steering
        }
        if startRadius + Golden.spiralB * (s - sectionStart) / scale >= endRadius {
            inheritedCurvature = curvature(at: s, config: config)
            sectionDirection = direction(at: s, config: config)
            sectionStart = s
            roll = config.varied(config.sectionRoll, using: &random)
            torsion = config.varied(config.torsion, using: &random)
            endRadius = config.varied(config.sectionEndRadius, using: &random) * startRadius / config.sectionStartRadius
        }
        let middle = s + ds / 2
        let angle = direction(at: middle, config: config)
        let bend = curvature(at: middle, config: config) * SIMD2(cos(angle), sin(angle)) + steering
        // Whatever traits and guidance ask for, tissue can only bend so far.
        let limit = min(config.maximumCurvature / scale, most)
        return bend * min(1, limit / max(simd_length(bend), .leastNormalMagnitude))
    }

    private func curvature(at s: Double, config: SimConfig) -> Double {
        // The section starts part-way along an ideal spiral, this far from its pole.
        let fromPole = startRadius * scale / Golden.spiralB + s - sectionStart
        let own = config.spiralCurvature * GoldenSpiral(a: 1).curvature(arcLength: fromPole)
        guard let inheritedCurvature else { return own }
        let takeover = blend(at: s, config: config)
        return inheritedCurvature + (own - inheritedCurvature) * takeover
    }

    private func direction(at s: Double, config: SimConfig) -> Double {
        let twist = torsion * (s - sectionStart) / scale
        return sectionDirection + sense * (twist + roll * blend(at: s, config: config))
    }

    /// Smoothstep from 0 at the start of a section to 1 once it has taken over.
    private func blend(at s: Double, config: SimConfig) -> Double {
        let length = config.sectionBlend * scale
        let x = length > 0 ? min(1, (s - sectionStart) / length) : 1
        return x * x * (3 - 2 * x)
    }

    func digest(into digest: inout StateDigest) {
        for value in [sense, firstDirection, scale, sectionStart, sectionDirection,
                      roll, torsion, endRadius, startRadius, closing?.start ?? -1, closing?.end ?? -1,
                      closing?.tightRadius ?? -1, closing?.inheritedCurvature ?? -1, closing?.direction ?? -1,
                      closing?.blend ?? -1] {
            digest.add(value)
        }
        digest.add(inheritedCurvature ?? -1)
        // Only where there is one, so that limbs without fans keep the digest they always had.
        if endsOpen { digest.add(1) }
    }

    func write(to writer: inout ByteWriter) {
        for value in [sense, firstDirection, scale, sectionStart, sectionDirection, roll, torsion, endRadius, startRadius] {
            writer.put(value)
        }
        writer.put(inheritedCurvature)
        writer.put(closing != nil)
        guard let closing else { return }
        writer.put(closing.isOpen)
        for value in [closing.start, closing.end, closing.tightRadius, closing.inheritedCurvature, closing.direction,
                      closing.blend] {
            writer.put(value)
        }
    }

    init(reading reader: inout ByteReader) throws {
        sense = try reader.double(in: -1...1, "sense")
        try reader.require(abs(sense) == 1, "sense")
        firstDirection = try reader.double()
        scale = try reader.double()
        sectionStart = try reader.double(in: 0...Plausible.extent, "start of a section")
        sectionDirection = try reader.double()
        roll = try reader.double()
        torsion = try reader.double()
        // Curvatures are one over these.
        endRadius = try reader.double(in: 1e-6...1e9, "radius of curvature")
        startRadius = try reader.double(in: 1e-6...1e9, "radius of curvature")
        inheritedCurvature = try reader.optionalDouble()
        if try reader.bool() {
            let isOpen = try reader.bool(), start = try reader.double(in: 0...Plausible.extent, "start of an end")
            closing = Closing(isOpen: isOpen, start: start, end: try reader.double(in: start...Plausible.extent, "end"),
                              tightRadius: try reader.double(in: 1e-9...1e9, "radius of curvature"),
                              inheritedCurvature: try reader.double(), direction: try reader.double(),
                              blend: try reader.double())
        }
    }
}

extension Frame {
    /// Follows a circular arc with the given curvature vector (toward the normal, toward
    /// the binormal) for length `ds`. The frame is parallel-transported: it never turns
    /// about its tangent.
    func bent(by bend: SIMD2<Double>, ds: Double) -> (displacement: SIMD3<Double>, frame: Frame) {
        // The axis of the circle is tangent × (bend.x · normal + bend.y · binormal).
        turned(rate: bend.x * binormal - bend.y * normal, ds: ds)
    }
}

extension SimConfig {
    /// Radius that a limb of this scale is expected to reach in a mature organism. Finer
    /// limbs are slimmer even in proportion, since they carry less. Zero without thickening.
    func expectedRadius(scale: Double) -> Double {
        thickening > 0 ? matureRadius * scale * scale : 0
    }

    /// `value` with a random relative deviation of at most `formVariation`.
    func varied(_ value: Double, using random: inout RandomStream) -> Double {
        value * (1 + formVariation * random.range(-1, 1))
    }
}
