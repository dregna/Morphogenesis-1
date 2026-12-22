import Foundation
import simd

/// A thin sheet that flares from the outer side of a single limb and ends in a free,
/// ruffled margin (SPEC §09; the broad sheets of the references).
///
/// It is spanned by ribs, which leave the limb's centreline along `root` in its local
/// frame: nearly along the limb at the far end, more and more outward toward the base.
/// From there each follows a golden spiral that opens outward. Courses are fixed when the
/// fan forms, and tissue once laid never moves; only the `reach` of the ribs grows.
/// Between two ribs all values pass smoothly from one to the other.
public struct Fan: Codable, Equatable, Identifiable, Sheet {
    /// The numbers are in every save: never change one.
    public enum Place: Int, Codable, CaseIterable {
        /// Along the outer side of a limb's bend.
        case side = 0
        /// Around the end of a limb that has run out: the ribs leave on both sides of it, and
        /// those in the middle carry on where it ends.
        case end = 1
    }

    /// The way a line of tissue takes from the limb to the margin.
    public struct Course: Codable, Equatable {
        /// Angle from the limb's tangent toward the outside, in radians.
        public internal(set) var lean: Double
        /// Angle out of the plane of tangent and outside, in radians.
        public internal(set) var lift: Double
        /// Which way it bends, toward the outside and out of the plane, and how soon: the
        /// golden spiral is entered at the distance 1 / |bend| from its pole.
        public internal(set) var bend: SIMD2<Double>
    }

    public struct Rib: Codable, Equatable {
        public let course: Course
        /// What it reaches in full growth, relative to the others, 0 to 1.
        public let share: Double
        /// Beyond this distance the sheet would fold over itself.
        let bound: Double
        /// By how much the distance to the next rib widens per unit of reach.
        let opening: Double
        /// Length along the rib from the limb's centreline to the margin. Only rises, and is
        /// never more than `Fan.lead` × `gauge` ahead of the ribs beside it.
        public internal(set) var reach = 0.0
        /// Whether something was in its way when it last looked.
        public internal(set) var isStalled = false
    }

    /// How many ribs a fan has: F(7).
    public static let ribCount = 13

    /// Persistent and never reused, ascending in order of formation.
    public let id: Int
    public let branch: BranchID
    public let place: Place
    /// Where it is rooted, in arc length from the limb's base; see `arcLength(at:)`. Fixed.
    public let root: Membrane.ArcRange
    /// Direction of the outside about the limb's tangent, from the normal to the binormal
    /// of its frame, in radians. For a fan around an end, that of the side of its first rib.
    public let azimuth: Double
    /// At `root.start` first, evenly spaced in `u`.
    public internal(set) var ribs: [Rib]
    /// Developmental scale of the limb.
    public let scale: Double
    /// `size` when it formed.
    public let gauge: Double
    /// What its lengths go by: the scale and the thickness of the limb at `measuredAt`, see
    /// `fanSize`. It rises as the limb thickens, and never falls.
    public internal(set) var size: Double

    /// Stretch of the margin relative to what the tissue bears: 0 slack, above 1 it tears. At most 2.
    public internal(set) var tension = 0.0
    /// Thickness of the sheet in units of length. Zero whenever `vitality` is.
    public internal(set) var thickness = 0.0
    /// Share of the sheet that is open, 0 to 1.
    public internal(set) var perforation = 0.0
    /// Folding of the margin, 0 to 1: its tissue is longer than the line that it follows by
    /// `ruffle` × `Fan.fullness`.
    public internal(set) var ruffle = 0.0
    /// In seconds.
    public internal(set) var age = 0.0
    /// 0 when it forms, and again before it is lost. A renderer should show nothing at 0.
    public internal(set) var vitality = 0.0
    /// 0 whole, 1 torn through. Heals while there is energy.
    public internal(set) var tear = 0.0
    /// Energy bound in the sheet.
    public internal(set) var energy = 0.0
    /// From the identity of the limb. For patterns such as the lace.
    public let seed: UInt32
    /// `Organism.revision` at the latest change that a renderer would show.
    public internal(set) var revision = 0

    /// Surplus of the margin at a ruffle of 1, relative to its line: φ − 1.
    public static let fullness = Golden.phi - 1

    /// The length of the free margin, straight from rib to rib, as of the latest growth.
    var margin: Double
    /// The length that the tissue of the margin has at rest. It outgrows the line on which
    /// it lies, and what it has too much folds.
    var restMargin: Double
    var nourishment = 1.0
    var isTorn = false
    /// Balls in `Organism.veil`, and how many of them each rib has. They follow from the
    /// root, the ribs, `gauge` and `vitality`, see `hang`.
    var handles: [SpatialHash.Handle] = []
    var placed: [Int] = []
    var reported = SIMD8<Float>.zero

    private enum CodingKeys: String, CodingKey {
        case id, branch, place, root, azimuth, ribs, scale, gauge, size, tension, thickness, perforation, ruffle, age,
             vitality, tear, energy, seed, revision, margin, restMargin, nourishment, isTorn
    }

    init(id: Int, site: FanSite, ribs: [Rib], seed: UInt32) {
        self.id = id
        branch = site.branch.id
        place = site.place
        root = site.root
        azimuth = site.azimuth
        self.ribs = ribs
        scale = site.branch.scale
        gauge = site.size
        size = site.size
        margin = site.root.length * (site.place == .end ? 2 : 1)
        restMargin = margin
        self.seed = seed
    }

    /// The longest reach among its ribs.
    public var reach: Double { ribs.reduce(0) { max($0, $1.reach) } }

    /// Where on the limb the sheet is rooted at `u`: from `root.start` to `root.end` along
    /// a side. Around an end it runs out to the tip, at 0.5, and back on the other side.
    public func arcLength(at u: Double) -> Double {
        place.arcLength(at: u, along: root)
    }

    /// Where on the limb its size is taken: in the middle of a side, and where a sheet around
    /// an end begins, since the limb runs out within that.
    var measuredAt: Double { place == .end ? root.start : (root.start + root.end) / 2 }

    /// The resting middle of the sheet, without its ruffles: at `u` from 0 to 1 along the
    /// root, and at `v` from the limb's centreline (0, exactly) to the free margin (1).
    /// `branch` must be the limb that bears it.
    public func point(along u: Double, out v: Double, on branch: Branch) -> SIMD3<Double> {
        let u = min(max(u, 0), 1)
        return base(at: u, on: branch).point(on: course(at: u), distance: min(max(v, 0), 1) * reach(at: u))
    }

    /// The reach at `u`, never beyond that of the ribs on either side.
    public func reach(at u: Double) -> Double { blend(at: u) { ribs[$0].reach } }

    /// The course at `u`.
    public func course(at u: Double) -> Course {
        Course(lean: blend(at: u) { ribs[$0].course.lean }, lift: blend(at: u) { ribs[$0].course.lift },
               bend: SIMD2(blend(at: u) { ribs[$0].course.bend.x }, blend(at: u) { ribs[$0].course.bend.y }))
    }

    /// Where on the limb the sheet is rooted at `u`.
    func base(at u: Double, on branch: Branch) -> Base {
        Base(branch.sample(at: arcLength(at: u)), azimuth: azimuth)
    }

    /// Monotone cubic interpolation over the ribs (Fritsch and Butland): smooth, and
    /// between two ribs never beyond the values of both.
    private func blend(at u: Double, _ value: (Int) -> Double) -> Double {
        let last = ribs.count - 1, place = u * Double(last)
        let k = min(Int(place), last - 1), x = place - Double(k)
        let from = value(k)
        if x <= 0 { return from }
        let to = value(k + 1), step = to - from
        func slope(_ a: Double, _ b: Double) -> Double { a * b > 0 ? 2 * a * b / (a + b) : 0 }
        let slopeA = k > 0 ? slope(from - value(k - 1), step) : step
        let slopeB = k + 1 < last ? slope(step, value(k + 2) - to) : step
        let rest = 1 - x
        return from * (1 + 2 * x) * rest * rest + slopeA * x * rest * rest
            + to * x * x * (3 - 2 * x) - slopeB * x * x * rest
    }

    /// The area of the sheet with the given reaches, as it widens from the root.
    func area(_ reaches: [Double]) -> Double {
        return zip(reaches, reaches.dropFirst()).enumerated().reduce(0) { total, cell in
            let length = (cell.element.0 + cell.element.1) / 2, step = spacing(after: cell.offset)
            return total + length * (step + ribs[cell.offset].opening * length / 2)
        }
    }

    /// How far the root of a rib is from that of the next.
    func spacing(after k: Int) -> Double {
        let last = Double(ribs.count - 1)
        return abs(arcLength(at: Double(k + 1) / last) - arcLength(at: Double(k) / last))
    }

    /// The energy that a sheet with these reaches and this vitality binds.
    func substance(_ reaches: [Double], vitality: Double, config: SimConfig) -> Double {
        config.fanCost * vitality * area(reaches) / (2 * scale)
    }

    func digest(into digest: inout StateDigest) {
        for value in [id, branch, place.rawValue, Int(seed), isTorn ? 1 : 0, ribs.count] { digest.add(value) }
        for value in [root.start, root.end, azimuth, scale, gauge, size, tension, thickness, perforation, ruffle, age,
                      vitality, tear, energy, margin, restMargin, nourishment] {
            digest.add(value)
        }
        for rib in ribs {
            for value in [rib.course.lean, rib.course.lift, rib.course.bend.x, rib.course.bend.y, rib.share, rib.bound,
                          rib.opening, rib.reach] {
                digest.add(value)
            }
            digest.add(rib.isStalled ? 1 : 0)
        }
    }

    /// Without its balls, which `hang` puts back.
    func write(to writer: inout ByteWriter) {
        writer.put(id)
        writer.put(branch)
        writer.put(UInt8(place.rawValue))
        writer.put(seed)
        writer.put(isTorn)
        for value in [root.start, root.end, azimuth, scale, gauge, size, tension, thickness, perforation, ruffle, age,
                      vitality, tear, energy, margin, restMargin, nourishment] {
            writer.put(value)
        }
        writer.put(ribs.count)
        for rib in ribs {
            for value in [rib.course.lean, rib.course.lift, rib.course.bend.x, rib.course.bend.y, rib.share, rib.bound,
                          rib.opening, rib.reach] {
                writer.put(value)
            }
            writer.put(rib.isStalled)
        }
        writer.put(revision)
        writer.put(reported)
    }

    init(reading reader: inout ByteReader) throws {
        id = try reader.int(in: Plausible.ids, "fan")
        branch = try reader.int(in: Plausible.ids, "branch")
        guard let place = Place(rawValue: Int(try reader.byte())) else { throw SaveError.corrupt("place of a fan") }
        self.place = place
        seed = try reader.uint32()
        isTorn = try reader.bool()
        root = try Membrane.ArcRange(reading: &reader)
        azimuth = try reader.double()
        scale = try reader.double(in: 1e-6...Plausible.radius, "scale")
        gauge = try reader.double(in: scale * 0.999...Plausible.radius, "gauge")
        size = try reader.double(in: gauge...Plausible.radius, "size")
        (tension, thickness) = (try reader.double(), try reader.double())
        (perforation, ruffle) = (try reader.double(), try reader.double())
        (age, vitality) = (try reader.double(), try reader.double(in: 0...1, "vitality"))
        (tear, energy) = (try reader.double(), try reader.double())
        // The stretch and the folds are measured by these.
        margin = try reader.double(in: .leastNormalMagnitude...ByteReader.largest, "margin")
        restMargin = try reader.double(in: .leastNormalMagnitude...ByteReader.largest, "margin")
        nourishment = try reader.double()
        ribs = try (0..<reader.count(ofSize: 65, "ribs")).map { _ in
            let course = Course(lean: try reader.double(), lift: try reader.double(), bend: try reader.vector2())
            return Rib(course: course, share: try reader.double(), bound: try reader.double(), opening: try reader.double(),
                       reach: try reader.double(in: 0...Plausible.extent, "reach"), isStalled: try reader.bool())
        }
        try reader.require(ribs.count == Self.ribCount, "number of ribs")
        revision = try reader.int(in: 0...Plausible.count, "revision")
        reported = try reader.vector8()
    }
}

extension Fan {
    /// A place on the limb's centreline and the directions there.
    struct Base {
        let position: SIMD3<Double>
        /// Radius of the limb.
        let radius: Double
        let along, outside, across: SIMD3<Double>

        init(_ node: Node, azimuth: Double) {
            position = node.position
            radius = node.radius
            along = node.frame.tangent
            outside = cos(azimuth) * node.frame.normal + sin(azimuth) * node.frame.binormal
            across = simd_cross(along, outside)
        }

        /// The point of a golden spiral at `distance` from the limb's centreline.
        func point(on course: Course, distance: Double) -> SIMD3<Double> {
            let forth = cos(course.lean) * along + sin(course.lean) * outside
            let ahead = cos(course.lift) * forth + sin(course.lift) * across
            let tightness = simd_length(course.bend)
            let q = tightness * distance
            // Too straight to tell.
            guard q > 1e-6 else { return position + distance * ahead }
            let back = cos(course.lean) * outside - sin(course.lean) * along
            let up = cos(course.lift) * across - sin(course.lift) * forth
            let side = (course.bend.x * back + course.bend.y * up) / tightness
            // The curvature at arc length s from the pole is 1/(b·s), so the course has
            // turned by ln(1 + q)/b, and its integral is a logarithmic spiral.
            let b = Golden.spiralB, turned = log1p(q) / b
            let (x, y) = ((1 + q) * cos(turned) - 1, (1 + q) * sin(turned))
            let unit = tightness * (1 + 1 / (b * b))
            return position + (x + y / b) / unit * ahead + (y - x / b) / unit * side
        }
    }

    /// Distance between balls along a rib, relative to `gauge`, and how many a rib has at
    /// most: enough for the furthest `bound`. Every second rib has them.
    static let ballSpacing = 2.0
    static let ballsPerRib = 5
    /// By how much a rib may outreach those beside it, relative to `gauge`.
    static let lead = 2.5
    /// The furthest that ribs are planned, relative to `gauge`.
    static let furthest = 11.0
    /// Young and failing fans are hardly in the way.
    var ballRadius: Double { 0.8 * gauge * vitality }
}

/// The size of a fan on a limb with this radius: about its scale on fine growth, which is
/// thinner than that, and about its radius on a great limb.
func fanSize(_ branch: Branch, radius: Double) -> Double {
    (branch.scale * branch.scale + radius * radius).squareRoot()
}
