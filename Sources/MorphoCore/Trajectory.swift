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

    private let scale: Double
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

    /// A golden spiral wound inward: the radius of curvature shrinks to `endRadius`.
    private struct Closing: Equatable {
        var start, end, endRadius, inheritedCurvature, direction: Double
    }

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

    /// Plans the closing section from arc length `s` on: one to two turns, extended so
    /// that it ends well past the last of the `milestones` within it. `radius` is the
    /// limb's present radius. Returns the length at which the branch ends.
    mutating func close(at s: Double, radius: Double, milestones: (Int) -> Double, config: SimConfig) -> Double {
        // Wide enough for the limb's own thickness, present and to come.
        var heart = max(config.closingRadius * scale,
                        min(0.5 * config.expectedRadius(scale: scale), 0.8 * radius))
        let turn = pow(Golden.phi, 4)
        let present = curvature(at: s, config: config)
        let opening = min(max(1 / present, turn * heart), 2.5 * turn * heart)
        var end = s + (opening - heart) / Golden.spiralB
        let margin = 2 * scale + heart
        // Where a tighter curl fits in before the next milestone, the branch settles for
        // that, so that a failing limb does not have to bear yet another child.
        let room = milestones(0) - 0.25 * scale - s
        let tight = Self.tightestHeart * scale
        if end > s + room, heart <= config.closingRadius * scale, room >= (turn - 1) * tight / Golden.spiralB {
            heart = min(heart, room * Golden.spiralB / (turn - 1))
            end = s + (turn - 1) * heart / Golden.spiralB
        }
        var index = 0
        while milestones(index) <= end {
            end = max(end, milestones(index) + margin)
            index += 1
        }
        closing = Closing(start: s, end: end, endRadius: heart, inheritedCurvature: present,
                          direction: direction(at: s, config: config))
        return end
    }

    /// The bend of the cell [s, s + ds]. Cells must be requested in order.
    /// `steering` is the curvature that guidance adds to the spiral's own. `config` is
    /// the branch's own, as its genome expresses it, here and in `init`.
    mutating func nextBend(at s: Double, ds: Double, steering: SIMD2<Double>,
                           config: SimConfig, random: inout RandomStream) -> SIMD2<Double> {
        if let closing {
            // κ = 1/(b·(distance to the pole)), taking over from the last section.
            let toPole = max(closing.end - s - ds / 2, 0) + closing.endRadius / Golden.spiralB
            let x = min(1, (s - closing.start) / (config.sectionBlend * scale))
            let own = 1 / (Golden.spiralB * toPole)
            let bend = closing.inheritedCurvature
                + (own - closing.inheritedCurvature) * max(0, x * x * (3 - 2 * x))
            return bend * SIMD2(cos(closing.direction), sin(closing.direction)) + steering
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
        let limit = config.maximumCurvature / scale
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
                      closing?.endRadius ?? -1, closing?.inheritedCurvature ?? -1, closing?.direction ?? -1] {
            digest.add(value)
        }
        digest.add(inheritedCurvature ?? -1)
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
