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

    init(scale: Double, sense: Double, config: SimConfig, random: inout RandomStream) {
        self.scale = scale
        self.sense = sense
        firstDirection = sense * config.varied(config.windingInclination, using: &random)
        sectionDirection = firstDirection
        torsion = config.varied(config.torsion, using: &random)
        endRadius = config.varied(config.sectionEndRadius, using: &random)
    }

    /// The bend of the cell [s, s + ds]. Cells must be requested in order.
    /// `steering` is the curvature that guidance adds to the spiral's own. `config` is
    /// the branch's own, as its genome expresses it, here and in `init`.
    mutating func nextBend(at s: Double, ds: Double, steering: SIMD2<Double>,
                           config: SimConfig, random: inout RandomStream) -> SIMD2<Double> {
        let startRadius = config.sectionStartRadius
        if startRadius + Golden.spiralB * (s - sectionStart) / scale >= endRadius {
            inheritedCurvature = curvature(at: s, config: config)
            sectionDirection = direction(at: s, config: config)
            sectionStart = s
            roll = config.varied(config.sectionRoll, using: &random)
            torsion = config.varied(config.torsion, using: &random)
            endRadius = config.varied(config.sectionEndRadius, using: &random)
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
        let fromPole = config.sectionStartRadius * scale / Golden.spiralB + s - sectionStart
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
                      roll, torsion, endRadius] {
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
    /// `value` with a random relative deviation of at most `formVariation`.
    func varied(_ value: Double, using random: inout RandomStream) -> Double {
        value * (1 + formVariation * random.range(-1, 1))
    }
}
