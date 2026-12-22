import Foundation
import simd

/// A thin sheet of tissue stretched between two branches (SPEC §09).
///
/// Its two sides lie on the centrelines of `branchA` and `branchB`: the point at fraction
/// u of `rangeA` faces the point at the same fraction of `rangeB`, and `sample(at:)` of
/// the branches gives both. The start of the ranges is the crotch from which it grew; the
/// chord between their ends is its free edge. Ranges are equally long, and only their
/// ends ever move, outward.
public struct Membrane: Codable, Equatable, Sheet {
    /// The numbers are in every save: never change one.
    public enum Kind: Int, Codable, CaseIterable {
        /// In a crotch, or between relatives that run side by side.
        case web = 0
        /// A fan between two sibling tips, with a ruffled free edge.
        case frill = 1
    }

    /// A stretch of a branch, in arc length from its base.
    public struct ArcRange: Codable, Equatable {
        public internal(set) var start: Double
        public internal(set) var end: Double
        public var length: Double { end - start }
    }

    /// Persistent and never reused, ascending in order of formation.
    public let id: Int
    public let kind: Kind
    /// In a web between parent and child, the parent. Otherwise the elder.
    public let branchA: BranchID
    public let branchB: BranchID
    public internal(set) var rangeA: ArcRange
    public internal(set) var rangeB: ArcRange
    /// Developmental scale of the finer of the two branches.
    public let scale: Double
    /// What its lengths go by: the scale and the thickness of its branches where it
    /// starts, see `membraneSize`. It rises as they thicken, and never falls.
    public internal(set) var size: Double

    /// Stretch relative to what the tissue bears: 0 slack, above 1 it tears. At most 2.
    public internal(set) var tension = 0.0
    /// Thickness of the sheet in units of length. Zero whenever `vitality` is.
    public internal(set) var thickness = 0.0
    /// Share of the sheet that is open, 0 to 1.
    public internal(set) var perforation = 0.0
    /// Folding of the free edge, 0 to 1.
    public internal(set) var ruffle = 0.0
    /// In seconds.
    public internal(set) var age = 0.0
    /// 0 when it forms, and again before it is lost. A renderer should show nothing at 0.
    public internal(set) var vitality = 0.0
    /// 0 whole, 1 torn through. Heals while there is energy.
    public internal(set) var tear = 0.0
    /// Energy bound in the sheet.
    public internal(set) var energy = 0.0
    /// From the identities of the two branches. For patterns such as the lace.
    public let seed: UInt32
    /// `Organism.revision` at the latest change that a renderer would show.
    public internal(set) var revision = 0

    /// Distance between the surfaces of the two branches at the free edge, 0 where they
    /// meet, as of its latest advance.
    var span = 0.0
    /// The width that the tissue has at rest. It grows toward `span`.
    var restWidth: Double
    /// How far its upkeep has lately been met, 0 to 1.
    var nourishment = 1.0
    /// Whether its latest tear has been recorded and not yet healed.
    var isTorn = false
    /// Balls in `Organism.veil`. They follow from the ranges, `size` and `vitality`, see `hang`.
    var handles: [SpatialHash.Handle] = []
    /// The size for which those were placed: `size` itself, except within a turn.
    var hungAt = 0.0
    /// The attributes as last reported to observers.
    var reported = SIMD8<Float>.zero

    private enum CodingKeys: String, CodingKey {
        case id, kind, branchA, branchB, rangeA, rangeB, scale, size, tension, thickness, perforation, ruffle, age,
             vitality, tear, energy, seed, revision, span, restWidth, nourishment, isTorn
    }

    init(id: Int, site: MembraneSite, seed: UInt32) {
        self.id = id
        kind = site.kind
        (branchA, branchB) = (site.a.id, site.b.id)
        rangeA = ArcRange(start: site.startA, end: site.startA)
        rangeB = ArcRange(start: site.startB, end: site.startB)
        scale = site.scale
        size = site.size
        restWidth = Self.initialWidth * site.size
        self.seed = seed
    }

    /// Width at size 1 of the slack fold with which a membrane begins.
    private static let initialWidth = 1.0

    /// Arc lengths on the two branches that face each other at fraction `u` of the ranges,
    /// from 0 at the crotch to 1 at the free edge.
    public func places(at u: Double) -> (a: Double, b: Double) {
        (min(rangeA.start + u * rangeA.length, rangeA.end), min(rangeB.start + u * rangeB.length, rangeB.end))
    }

    /// The energy that a sheet of this size and vitality binds.
    func substance(length: Double, width: Double, vitality: Double, config: SimConfig) -> Double {
        config.membraneCost * vitality * length * width / (2 * scale)
    }

    func digest(into digest: inout StateDigest) {
        for value in [id, kind.rawValue, branchA, branchB, Int(seed), isTorn ? 1 : 0] { digest.add(value) }
        for value in [rangeA.start, rangeA.end, rangeB.start, rangeB.end, scale, size, tension, thickness, perforation,
                      ruffle, age, vitality, tear, energy, span, restWidth, nourishment] {
            digest.add(value)
        }
    }

    /// Without its balls, which `hang` puts back.
    func write(to writer: inout ByteWriter) {
        writer.put(id)
        writer.put(UInt8(kind.rawValue))
        writer.put(branchA)
        writer.put(branchB)
        writer.put(seed)
        writer.put(isTorn)
        for value in [rangeA.start, rangeA.end, rangeB.start, rangeB.end, scale, size, tension, thickness, perforation,
                      ruffle, age, vitality, tear, energy, span, restWidth, nourishment] {
            writer.put(value)
        }
        writer.put(revision)
        writer.put(reported)
    }

    init(reading reader: inout ByteReader) throws {
        id = try reader.int(in: Plausible.ids, "membrane")
        guard let kind = Kind(rawValue: Int(try reader.byte())) else { throw SaveError.corrupt("kind of membrane") }
        self.kind = kind
        branchA = try reader.int(in: Plausible.ids, "branch")
        branchB = try reader.int(in: Plausible.ids, "branch")
        seed = try reader.uint32()
        isTorn = try reader.bool()
        rangeA = try ArcRange(reading: &reader)
        rangeB = try ArcRange(reading: &reader)
        scale = try reader.double(in: 1e-6...Plausible.radius, "scale")
        size = try reader.double(in: scale * 0.999...Plausible.radius, "size")
        (tension, thickness) = (try reader.double(), try reader.double())
        (perforation, ruffle) = (try reader.double(), try reader.double())
        (age, vitality) = (try reader.double(), try reader.double(in: 0...1, "vitality"))
        (tear, energy, span) = (try reader.double(), try reader.double(), try reader.double())
        // The stretch is measured by it.
        restWidth = try reader.double(in: .leastNormalMagnitude...ByteReader.largest, "width")
        nourishment = try reader.double()
        revision = try reader.int(in: 0...Plausible.count, "revision")
        reported = try reader.vector8()
    }
}

extension Membrane.ArcRange {
    init(reading reader: inout ByteReader) throws {
        start = try reader.double(in: 0...Plausible.extent, "place on a branch")
        end = try reader.double(in: start...Plausible.extent, "place on a branch")
    }
}

extension Branch {
    /// How far along this branch membranes may begin: not quite at the tip, and not in a
    /// closing spiral. A hair short of that, so that rounding cannot carry an end across.
    var membraneLimit: Double { min(length - 0.5 * scale, (closingStart ?? .infinity) - 1e-9) }

    /// Whether the edge of a membrane may move on to `s`, where the branch has already been
    /// laid down: in a closing spiral only while that bends in a radius of at least `radius`.
    func admitsMembrane(at s: Double, radius: Double) -> Bool {
        s <= closingStart ?? .infinity || simd_length(line.bend(at: s)) * radius <= 1
    }

    /// Whether a membrane can live on this branch.
    var bearsMembranes: Bool { isLiving && !isCollapsing }
}

/// The size of a membrane between two branches at given places. On fine growth, which is
/// thinner than its scale, that is about the scale of the finer branch; between great limbs
/// it is about the radius of the thinner one.
func membraneSize(_ a: Branch, _ sA: Double, _ b: Branch, _ sB: Double) -> Double {
    let scale = min(a.scale, b.scale), radius = min(a.surfaceRadius(at: sA), b.surfaceRadius(at: sB))
    return (scale * scale + radius * radius).squareRoot()
}

/// From one branch's centreline to the other's, at given places.
func membraneChord(_ a: Branch, _ sA: Double, _ b: Branch, _ sB: Double) -> SIMD3<Double> {
    b.sample(at: sB).position - a.sample(at: sA).position
}

/// Whether a sheet between two branches still runs forward at given places, seen across the
/// chord between them: the lesser share of the two tangents along their common direction, 1
/// where they run side by side. Where it falls to 0, one side of the sheet turns back, and
/// the sheet would fold over itself.
func membraneAdvance(_ a: Branch, _ sA: Double, _ b: Branch, _ sB: Double) -> Double {
    let nodeA = a.sample(at: sA), nodeB = b.sample(at: sB)
    let chord = nodeB.position - nodeA.position, square = simd_length_squared(chord)
    guard square > 0 else { return 0 }
    func across(_ v: SIMD3<Double>) -> SIMD3<Double> { v - chord * (simd_dot(v, chord) / square) }
    let (sideA, sideB) = (across(nodeA.frame.tangent), across(nodeB.frame.tangent))
    let common = simd_length(sideA + sideB)
    guard common > 0 else { return 0 }
    return min(simd_dot(sideA, sideA + sideB), simd_dot(sideB, sideA + sideB)) / common
}

/// The distance between two branches' surfaces at given places, negative where they
/// overlap, and the middle between their centrelines.
func membraneGap(_ a: Branch, _ sA: Double, _ b: Branch, _ sB: Double) -> (width: Double, middle: SIMD3<Double>) {
    let nodeA = a.sample(at: sA), nodeB = b.sample(at: sB)
    return (simd_distance(nodeA.position, nodeB.position) - nodeA.radius - nodeB.radius,
            (nodeA.position + nodeB.position) / 2)
}
