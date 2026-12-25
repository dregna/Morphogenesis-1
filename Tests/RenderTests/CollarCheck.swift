import MorphoCamera
import simd
import Testing
@testable import MorphoCore
@testable import MorphoRender

/// What is measured of a collar, to tell whether it is a sound piece of surface. Lengths are in
/// units of its girth: the radius of the limb plus the width of the flare.
struct CollarCheck {
    let id: BranchID
    let girth: Float
    /// The largest distance of a vertex from the limb's axis.
    var reach: Float = 0
    /// The longest edge of a triangle.
    var edge: Float = 0
    /// The least cosine between the normals of neighbouring vertices.
    var turn: Float = 1
    /// Whether there is a fold, where neighbouring normals point apart, that neither limb nor host hides.
    var isFolded = false
    /// How far the rim is above the skin of the host, at most. Where a host overlaps itself in a
    /// bend, a rim on its skin may lie inside it, where it is out of sight.
    var gap: Float = 0
    /// Whether everything lies in the sphere by which it is culled, and is a number.
    var isInside = true

    /// Checks every collar of an organism as it stands.
    static func all(of organism: Organism, with reader: SkinReader, breathing part: Float? = nil) throws -> [CollarCheck] {
        let builder = SceneBuilder()
        try reader.renderer.apply(builder.delta(from: organism))
        // From close by for all: far enough for the finest limbs not to be widened.
        reader.renderer.profile = .exhibition()
        let pose = CameraPose(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.001, focusDistance: 1, aperture: 0)
        var frame = reader.renderer.view(pose, simTime: organism.time, x: 0, y: 0, width: 3840, height: 2160).0
        guard let part else { return try reader.collars(level: 5, rows: 13, frame: frame).map { CollarCheck($0, builder: builder) } }
        // As deep as they get, and seen from so far off that no breath is held back for the eye.
        (frame.beatPart, frame.eyeCell.x, frame.focalPixels) = (part, 10_000, 1e9)
        let girths = try reader.swollen(frame), all = girths.contents().bindMemory(to: NodeGirth.self, capacity: girths.length / MemoryLayout<NodeGirth>.stride)
        (frame.eyeCell, frame.focalPixels) = (.zero, 1e6)
        let records = Dictionary(uniqueKeysWithValues: reader.renderer.store.limbs.map { ($0.id, $0.record) })
        // Some host is really stouter by more than two hundredths, or this would say nothing.
        #expect(builder.forms.values.contains { form in (1...form.count).contains { all[Int(records[form.id]!.firstNode) + $0].now > 1.02 * form.girths[$0].now } })
        return try reader.collars(level: 5, rows: 13, frame: frame, girths: girths).map { skin in
            CollarCheck(skin, builder: builder) { all[Int(records[$0.id]!.firstNode) + $1].now }
        }
    }

    private init(_ skin: SkinReader.Skin, builder: SceneBuilder, radius: (LimbForm, Int) -> Float = { $0.girths[$1].now }) {
        let limb = builder.forms[skin.limb.id]!, host = builder.forms[limb.rooting.host!]!
        let root = limb.rooting.shape, girth = Float(limb.roundedGirth(at: Int(root.exit))) + root.width
        id = limb.id
        self.girth = girth
        func places(_ form: LimbForm, _ from: Float, _ to: Float) -> [(place: SIMD3<Float>, radius: Float)] {
            let nodes = max(Int(from), 0)...min(max(Int(to.rounded(.up)), Int(from) + 1), form.count)
            return nodes.map { (SIMD3<Float>(form.positions[$0 + 1]), radius(form, $0 + 1)) }
        }
        /// The distance from the skin, or if `isAxis` from the axis, of a chain of nodes.
        func distance(_ p: SIMD3<Float>, _ chain: [(place: SIMD3<Float>, radius: Float)], isAxis: Bool) -> Float {
            zip(chain, chain.dropFirst()).reduce(Float.infinity) { least, cell in
                let way = cell.1.place - cell.0.place
                let t = min(max(simd_dot(p - cell.0.place, way) / simd_length_squared(way), 0), 1)
                let radius = isAxis ? 0 : cell.0.radius + (cell.1.radius - cell.0.radius) * t
                return min(least, simd_distance(p, cell.0.place + t * way) - radius)
            }
        }
        let axis = places(limb, 0, min(root.end, skin.piece.to))
        let span = Float(3 * (Double(Rooting.longestFoot + 1) * limb.roundedGirth(at: 0) + Double(root.width)) / host.spacing)
        let ground = places(host, root.seat - span, root.seat + span), tube = places(limb, 0, Float(limb.count))
        func isHidden(_ p: SIMD3<Float>) -> Bool {
            min(distance(p, ground, isAxis: false), distance(p, tube, isAxis: false)) < -0.01 * girth
        }
        for row in 0...skin.rows {
            for column in 0..<skin.columns {
                let a = skin[row, column]
                if !a.place.x.isFinite || !(simd_distance(a.place, limb.rooting.collar.center) <= limb.rooting.collar.reach) { isInside = false }
                reach = max(reach, distance(a.place, axis, isAxis: true) / girth)
                if row == 1 { gap = max(gap, distance(a.place, ground, isAxis: false) / girth) }
                for b in [skin[row, column + 1]] + (row < skin.rows ? [skin[row + 1, column], skin[row + 1, column + 1]] : []) {
                    edge = max(edge, simd_distance(a.place, b.place) / girth)
                    let cosine = simd_dot(a.normal, b.normal)
                    turn = min(turn, cosine)
                    if cosine < 0, !isFolded { isFolded = !isHidden(a.place) && !isHidden(b.place) }
                }
            }
        }
        if !turn.isFinite || !edge.isFinite { isInside = false }
    }
}
