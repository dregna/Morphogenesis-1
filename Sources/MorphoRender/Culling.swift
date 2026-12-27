import MorphoCore
import simd

/// The part of space that a picture, or one tile of it, shows, for spheres.
struct Frustum {
    /// Through the eye, pointing inward.
    private let planes: [SIMD3<Float>]
    private let forward: SIMD3<Float>
    let eye: SIMD3<Float>
    static let near: Float = 1e-4

    /// `low` and `high` are the tangents of the angles at which the picture ends.
    init(eye: SIMD3<Double>, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>, low: SIMD2<Float>, high: SIMD2<Float>) {
        self.eye = SIMD3<Float>(eye)
        self.forward = forward
        planes = [simd_normalize(right - low.x * forward), simd_normalize(high.x * forward - right),
                  simd_normalize(up - low.y * forward), simd_normalize(high.y * forward - up)]
    }

    /// Whether something of a sphere may be visible.
    func shows(_ center: SIMD3<Float>, _ radius: Float) -> Bool {
        let place = center - eye
        guard simd_dot(place, forward) > -radius else { return false }
        for plane in planes where simd_dot(place, plane) < -radius { return false }
        return true
    }
}

/// Chooses what to draw for a frame, and how finely: a limb is covered by stretches that are as
/// long as its bends and its size on screen allow, and those out of sight are left out.
struct Culling {
    /// A grid of vertices that one draw call bends into many pieces.
    struct Grid: Hashable {
        let level: Int
        let rows: Int
    }

    /// How closely the drawn limbs have to follow the true ones. The tolerance itself is in `FrameUniforms`.
    struct Detail {
        var largestTurn: Float
        var hasCollars = true
        /// Limbs of a smaller radius in pixels are left out.
        var finest: Float = 0
        var castsShadows = false

        /// Shadows of threads are not worth their vertices.
        static let shadows = Detail(largestTurn: 0.5, hasCollars: false, finest: 0.35, castsShadows: true)
    }

    static let tubeRows = 8
    /// Corners of a ring: 4 to 128, as powers of two.
    static let levels = 2...7
    static let collarLevels = 3...7
    static func collarRows(_ level: Int) -> Int { [6, 9, 13, 21, 33][level - collarLevels.lowerBound] }
    /// The radius in pixels up to which a limb has no collar.
    private static let finestCollar: Float = 1.5
    /// In the order in which they are drawn.
    static let grids = levels.map { Grid(level: $0, rows: tubeRows) } + collarLevels.map { Grid(level: $0, rows: collarRows($0)) }

    /// For each of `grids`. Kept from frame to frame for their memory.
    private(set) var pieces = [ContiguousArray<SurfacePiece>](repeating: [], count: grids.count)
    private(set) var visibleLimbs = 0
    /// Of all limbs, by their indices.
    private var girths: [Float] = []
    var pieceCount: Int { pieces.reduce(0) { $0 + $1.count } }
    var triangleCount: Int { zip(pieces, Self.grids).reduce(0) { $0 + $1.0.count * 2 * $1.1.rows << $1.1.level } }

    mutating func choose(from limbs: ContiguousArray<NodeStore.Limb>, frustum: Frustum, frame: FrameUniforms,
                         detail: Detail, departed: Departed = Departed()) {
        for index in pieces.indices { pieces[index].removeAll(keepingCapacity: true) }
        visibleLimbs = 0
        // All of them first: a host may come after what rises from it, and an index may have been another limb's.
        for index in limbs.indices {
            let place = limbs[index].index
            if place >= girths.count { girths.append(contentsOf: repeatElement(0, count: place + 1 - girths.count)) }
            girths[place] = limbs[index].bounds.whole.girth
        }
        for index in limbs.indices where detail.castsShadows ? departed.shade(limb: limbs[index].index) > 0 : !departed.hides(limb: limbs[index].index) {
            let before = pieceCount
            choose(limbs[index], frustum: frustum, frame: frame, detail: detail, share: detail.castsShadows ? departed.shade(limb: limbs[index].index) : 1)
            if pieceCount > before { visibleLimbs += 1 }
        }
    }

    /// Pixels per unit at the nearest point of a sphere.
    private func magnification(_ center: SIMD3<Float>, _ radius: Float, _ frustum: Frustum, _ frame: FrameUniforms) -> Float {
        frame.focalPixels / max(simd_distance(center, frustum.eye) - radius, Frustum.near)
    }

    /// The tolerance that holds everywhere in a sphere, see `toleranceAt` in the shaders.
    private func tolerance(_ center: SIMD3<Float>, _ radius: Float, _ frustum: Frustum, _ frame: FrameUniforms) -> Float {
        guard frame.blur > 0 else { return frame.tolerance }
        let distance = simd_dot(center - frustum.eye, SIMD3(frame.forward.x, frame.forward.y, frame.forward.z))
        let nearest = max(distance - radius, Frustum.near), farthest = max(distance + radius, Frustum.near), focus = frame.focusDistance
        let blur = nearest > focus ? 1 - focus / nearest : farthest < focus ? focus / farthest - 1 : 0
        // Less by a hair than what the shaders find, so that no ring wants more corners than there are.
        return max(frame.tolerance, 0.0999 * frame.blur * blur)
    }

    /// The level at which a ring of this radius in pixels is round to within the tolerance. The
    /// vertex shader does the same sum for every ring, with a radius that is never larger.
    private func level(_ pixels: Float, _ tolerance: Float, _ frame: FrameUniforms) -> Int {
        let corners = Float.pi * (0.5 * max(pixels, frame.minimumRadius) / tolerance).squareRoot()
        return min(max(Int((log2(corners) + 0.001).rounded(.up)), Self.levels.lowerBound), Self.levels.upperBound)
    }

    /// Nil if the limb has none at the moment.
    static func collar(of limb: NodeStore.Limb, frame: FrameUniforms) -> SurfacePiece? {
        let tip = limb.tip(at: frame), root = limb.root(at: frame)
        guard limb.record.host != LimbRecord.noLimb, root.width > 0, root.exit < tip else { return nil }
        // An heir that has become one with the end on which it stood has none, see `mergedAt` in the shaders: it is a tube down to where it is broken off.
        let life = limb.life(at: frame)
        guard life.front <= -Float(Branch.witheringReach) || life.front < -0.45 * life.mostRoom || life.mostRoom <= 0 else { return nil }
        return SurfacePiece(limb: UInt32(limb.index), kind: SurfacePiece.collar, from: 0, to: min(root.end, tip))
    }

    /// Where a limb is broken off its rows lie closely, and move on with the front: were they those of the tube, the rim would lie now here, now there between
    /// two of them. So they do where it gives way to its heir, and there they stay in place.
    private struct Edge {
        /// As places on the limb, like those of pieces.
        let ends: [Float]
        let level: Int
        let center: SIMD3<Float>, reach: Float
        var from: Float { ends.first! }
        var to: Float { ends.last! }
    }
    static let edgePieces = 8

    /// In ascending order; they do not overlap.
    private func edges(of limb: NodeStore.Limb, tip: Float, frustum: Frustum, frame: FrameUniforms) -> [Edge] {
        let record = limb.record
        guard max(record.life.front, record.lifeBefore.front) > -Float(Branch.witheringReach) else { return [] }
        let life = limb.life(at: frame), spacing = record.spacing, start = max(life.front, 0)
        var end = life.front + max(1.05 * life.mostRoom, life.foot - life.front), edges: [Edge] = []
        func add(_ from: Float, _ to: Float, _ ends: () -> [Float]) {
            let from = from / spacing, to = min(to / spacing, tip), cell = Float(LimbBounds.leafCells)
            guard from < to else { return }
            let last = limb.bounds.count(at: 0) - 1
            let leaves = (min(Int(from / cell), last)...min(Int(to / cell), last)).map { limb.bounds[0, $0] }
            let center = leaves.reduce(SIMD3<Float>.zero) { $0 + $1.center } / Float(leaves.count), girth = leaves.reduce(0) { max($0, $1.girth) }
            let reach = leaves.reduce(Float(0)) { max($0, simd_distance($1.center, center) + $1.reach + 1.2 * $1.girth) }
            let scale = magnification(center, reach, frustum, frame)
            guard (to - from) * spacing * scale > 3 else { return }
            edges.append(Edge(ends: [from] + ends().map { $0 / spacing }.filter { $0 > from && $0 < to } + [to],
                              level: level(girth * scale, tolerance(center, reach, frustum, frame), frame), center: center, reach: reach))
        }
        let hasFork = life.fork < LimbLife.noFork / 10 && life.fork - life.front < Float(Branch.witheringReach), before = life.fork - 1, beyond = life.fork + 3
        if hasFork { end = min(end, before) }
        add(start, end) {
            // Closest where an heir begins, whose wall may be broken off just beyond that.
            (1..<Self.edgePieces).map { start + (end - start) * Float($0 * $0) / Float(Self.edgePieces * Self.edgePieces) }
        }
        if hasFork { add(max(before, start), beyond) { [life.fork + 1] } }
        return edges
    }

    private mutating func choose(_ limb: NodeStore.Limb, frustum: Frustum, frame: FrameUniforms, detail: Detail, share: Float) {
        let whole = limb.bounds.whole, record = limb.record
        guard whole.girth > 0 else { return }
        let tip = limb.tip(at: frame), index = UInt32(limb.index)
        let collar = detail.hasCollars ? Self.collar(of: limb, frame: frame) : nil
        // As its host breathes it is carried along, by less than a tenth of the host's girth. Tubes have more room than that already.
        let carried = collar == nil ? 0 : 0.1 * girths[Int(record.host)]
        let showsCollar = collar != nil && frustum.shows(limb.collar.center, limb.collar.reach + carried)
        guard showsCollar || frustum.shows(whole.center, whole.reach + 1.2 * whole.girth) else { return }
        guard detail.finest == 0 || whole.girth * magnification(whole.center, whole.reach, frustum, frame) > detail.finest else { return }

        if let collar, showsCollar {
            let pixels = limb.collar.girth * magnification(limb.collar.center, limb.collar.reach, frustum, frame)
            // Finer ones are not worth their vertices: the limb goes on straight into its host.
            if pixels > Self.finestCollar {
                let level = max(level(pixels, tolerance(limb.collar.center, limb.collar.reach, frustum, frame), frame), Self.collarLevels.lowerBound)
                pieces[Self.levels.count + level - Self.collarLevels.lowerBound].append(collar)
            }
        }

        // The tube, from the coarsest stretches down. It goes on inside the collar, since younger limbs
        // may rise from there too.
        func add(_ level: Int, _ kind: UInt32, _ from: Float, _ to: Float) {
            // Shadows go piece by piece, each at a time of its own.
            if share < 1, share <= (0.618034 * from + Float(record.seed & 1023) / 1024).truncatingRemainder(dividingBy: 1) { return }
            pieces[level - Self.levels.lowerBound].append(
                SurfacePiece(limb: index, kind: kind, from: from, to: to))
        }
        let edges = edges(of: limb, tip: tip, frustum: frustum, frame: frame)
        for edge in edges where frustum.shows(edge.center, edge.reach) {
            for (from, to) in zip(edge.ends, edge.ends.dropFirst()) { add(edge.level, SurfacePiece.tube, from, to) }
        }
        /// Returns false if the stretch has to be halved.
        func cover(_ stretch: Stretch, from: Float, to: Float, isLeaf: Bool) -> Bool {
            let to = min(to, tip)
            if let edge = edges.first(where: { from < $0.to && to > $0.from }) {
                // What is broken off is drawn by itself, and the rest up to there.
                return (from >= edge.from || cover(stretch, from: from, to: edge.from, isLeaf: isLeaf)) && (to <= edge.to || cover(stretch, from: edge.to, to: to, isLeaf: isLeaf))
            }
            guard from < to, frustum.shows(stretch.center, stretch.reach + 1.2 * stretch.girth) else { return true }
            let scale = magnification(stretch.center, stretch.reach + stretch.girth, frustum, frame)
            let pixels = stretch.girth * scale, tolerance = tolerance(stretch.center, stretch.reach + stretch.girth, frustum, frame)
            var row = (8 * tolerance / max(stretch.bend * scale, 1e-9)).squareRoot()
            if pixels > 2 { row = min(row, detail.largestTurn * (tolerance / frame.tolerance).squareRoot() / max(stretch.bend, 1e-9)) }
            let length = (to - from) * record.spacing
            if length > row * Float(Self.tubeRows) {
                guard isLeaf else { return false }
                // Below the nodes themselves: the spline between them is smooth.
                let parts = min(Int((length / (row * Float(Self.tubeRows))).rounded(.up)), 16)
                for part in 0..<parts {
                    let a = part == 0 ? from : from + (to - from) * Float(part) / Float(parts)
                    let b = part == parts - 1 ? to : from + (to - from) * Float(part + 1) / Float(parts)
                    add(level(pixels, tolerance, frame), SurfacePiece.tube, a, b)
                }
            } else {
                add(level(pixels, tolerance, frame), SurfacePiece.tube, from, to)
            }
            return true
        }
        func visit(_ level: Int, _ place: Int) {
            let cells = Float(LimbBounds.leafCells << level)
            guard !cover(limb.bounds[level, place], from: Float(place) * cells, to: Float(place + 1) * cells,
                         isLeaf: level == 0) else { return }
            visit(level - 1, 2 * place)
            if 2 * place + 1 < limb.bounds.count(at: level - 1) { visit(level - 1, 2 * place + 1) }
        }
        visit(limb.bounds.top, 0)

        // The ends.
        func addCap(at u: Float, looksBack: Bool) {
            let leaf = min(Int(u) / LimbBounds.leafCells, limb.bounds.count(at: 0) - 1)
            let stretch = limb.bounds[0, leaf]
            guard frustum.shows(stretch.center, stretch.reach + 1.5 * stretch.girth) else { return }
            let pixels = stretch.girth * magnification(stretch.center, stretch.reach + stretch.girth, frustum, frame)
            if pixels > frame.minimumRadius { add(level(pixels, tolerance(stretch.center, stretch.reach + stretch.girth, frustum, frame), frame), SurfacePiece.cap, u, looksBack ? u - 1 : u) }
        }
        addCap(at: tip, looksBack: false)
        // Its mother hides it only where she is stouter.
        addCap(at: 0, looksBack: true)
    }
}
