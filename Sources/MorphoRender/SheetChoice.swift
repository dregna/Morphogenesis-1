import simd

/// Chooses which sheets, strands and hairs to draw for a frame, and how finely. `lamp` is what the finer map
/// of shadows shows.
struct SheetChoice {
    static let grids = [SheetGrid(columns: 24, rows: 8), SheetGrid(columns: 48, rows: 14), SheetGrid(columns: 96, rows: 26), SheetGrid(columns: 192, rows: 48)]
    static let strandGrids = [StrandGrid(points: 8, sides: 4, knots: 7), StrandGrid(points: 16, sides: 5, knots: 10),
                              StrandGrid(points: 32, sides: 7, knots: 16), StrandGrid(points: 64, sides: 10, knots: 24)]
    /// Hairs of a spray, and buds of a cluster, at most.
    static let hairs = 96, buds = 9
    /// Blur beyond this, in pixels, makes sheets and strands no coarser: it hides detail, but not the corners of an
    /// outline, nor a gap between a margin and its film.
    static let mostBlur: Float = 6

    private(set) var sheets = [[SheetItem]](repeating: [], count: grids.count)
    /// Those in the picture, the farthest first: which level each is in, and its place there.
    private(set) var order: [(level: Int, place: Int, distance: Float)] = []
    private(set) var strands = [[StrandItem]](repeating: [], count: strandGrids.count)
    /// Those that lie on the skin of a limb and cast no shadow of their own.
    private(set) var roots = [[StrandItem]](repeating: [], count: strandGrids.count)
    private(set) var hairs = [[StrandItem]](repeating: [], count: strandGrids.count)
    private(set) var buds: [StrandItem] = []

    var triangleCount: Int {
        zip(sheets, Self.grids).reduce(0) { $0 + $1.0.count * 2 * Int($1.1.columns * $1.1.rows) }
            + (0..<Self.strandGrids.count).reduce(0) { $0 + (strands[$1].count + roots[$1].count + hairs[$1].count) * 2 * Int(Self.strandGrids[$1].points * Self.strandGrids[$1].sides) }
    }

    mutating func choose(from given: [MembraneStore.Sheet], limbs: ContiguousArray<NodeStore.Limb>, departed: Departed = Departed(), frustum: Frustum, frame: FrameUniforms, look: LookUniforms,
                         detail: Float, lamp: Frustum?, hasFilaments: Bool) {
        order.removeAll(keepingCapacity: true)
        for index in sheets.indices { sheets[index].removeAll(keepingCapacity: true) }
        for index in strands.indices {
            strands[index].removeAll(keepingCapacity: true)
            roots[index].removeAll(keepingCapacity: true)
            hairs[index].removeAll(keepingCapacity: true)
        }
        buds.removeAll(keepingCapacity: true)
        for sheet in given { choose(sheet, frustum: frustum, frame: frame, look: look, detail: detail, lamp: lamp, hasFilaments: hasFilaments) }
        // Two at the same distance keep the order of their birth.
        order.sort { ($1.distance, sheets[$0.level][$0.place].sheet) < ($0.distance, sheets[$1.level][$1.place].sheet) }
        guard hasFilaments else { return }
        for limb in limbs where !departed.hides(limb: limb.index) { chooseTip(of: limb, frustum: frustum, frame: frame, look: look) }
    }

    private func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float {
        let y = min(max((x - low) / (high - low), 0), 1)
        return y * y * (3 - 2 * y)
    }

    private func pixels(at center: SIMD3<Float>, _ reach: Float, _ frustum: Frustum, _ frame: FrameUniforms) -> Float {
        frame.focalPixels / max(simd_distance(center, frustum.eye) - reach, 0.4 * reach, Frustum.near)
    }

    private mutating func choose(_ sheet: MembraneStore.Sheet, frustum: Frustum, frame: FrameUniforms, look: LookUniforms, detail: Float, lamp: Frustum?, hasFilaments: Bool) {
        let record = sheet.record, state = record.before.mixed(with: record.now, frame.progress(since: record.stateTick, over: record.stateTicks))
        guard state.vitality > 0 else { return }
        // Threads hang out of the bounds of the sheet itself.
        let around = sheet.bounds.reach + (hasFilaments ? 1.6 * look.threadLength * record.gauge : 0)
        guard frustum.shows(sheet.bounds.center, around) else {
            // It may still cast a shadow into the picture.
            if let lamp, lamp.shows(sheet.bounds.center, sheet.bounds.reach) { sheets[0].append(SheetItem(sheet: UInt32(sheet.index))) }
            return
        }
        // Pixels per unit, and what a sharp eye could make out where the lens blurs.
        let scale = pixels(at: sheet.bounds.center, 0.6 * sheet.bounds.reach, frustum, frame), wide = 2 * sheet.bounds.reach * scale
        guard wide > 4 else { return }
        let distance = simd_dot(sheet.bounds.center - frustum.eye, SIMD3(frame.forward.x, frame.forward.y, frame.forward.z))
        let blur = abs(frame.blur * (1 - frame.focusDistance / max(distance, 1e-3)))
        let step = 1.25 * detail * (1 + 0.9 * min(blur, Self.mostBlur)), wanted = wide / step
        let level = Self.grids.firstIndex { Float($0.columns) >= wanted } ?? Self.grids.count - 1
        order.append((level, sheets[level].count, distance))
        sheets[level].append(SheetItem(sheet: UInt32(sheet.index)))

        // Its girth in pixels, and what the lens leaves of it: the finest strands are lost first.
        let girth = look.ribGirth * state.size * scale, seen = girth / (1 + 0.35 * blur)
        func add(_ kind: UInt32, _ count: Int, length: Float, girth: Float, share: Float = 1) {
            guard share > 0 else { return }
            let points = length * scale / (1.5 * step), sides = 2.2 * (8 * girth / step).squareRoot() + 2
            let level = Self.strandGrids.firstIndex { Float($0.points) >= points && Float($0.sides) >= sides } ?? Self.strandGrids.count - 1
            for index in 0..<count {
                let item = StrandItem(owner: UInt32(sheet.index), kind: kind, index: UInt32(index), share: share)
                if kind == StrandItem.root { roots[level].append(item) } else { strands[level].append(item) }
            }
        }
        let threads = hasFilaments ? smooth(12, 45, look.threadLength * record.gauge * scale) : 0
        if record.kind >= SheetRecord.side {
            let reach = (0..<13).reduce(0) { max($0, record.reaches[$1].y) }
            add(StrandItem.rib, 13, length: reach + 2 * state.size, girth: girth)
            add(StrandItem.fork, 12, length: reach, girth: 0.6 * girth, share: smooth(0.4, 1.2, seen))
            add(StrandItem.rim, 12, length: 0.3 * reach, girth: girth)
            add(StrandItem.root, 39, length: 2 * state.size, girth: 0.4 * girth, share: smooth(0.9, 2.2, seen))
            add(StrandItem.thread, 13, length: 2 * look.threadLength * record.gauge, girth: 0.3 * girth, share: threads)
        } else {
            let step = 1.6 * record.gauge
            add(StrandItem.arc, min(Int(record.length / step) + 1, 40), length: 1.5 * sheet.bounds.reach, girth: girth, share: smooth(0.1, 0.5, seen))
            add(StrandItem.webRim, 5, length: 0.6 * sheet.bounds.reach, girth: girth)
            add(StrandItem.webThread, 4, length: 2 * look.threadLength * record.gauge, girth: 0.3 * girth, share: threads)
        }
    }

    /// Hairs where a limb grows, and buds where it has done so.
    private mutating func chooseTip(of limb: NodeStore.Limb, frustum: Frustum, frame: FrameUniforms, look: LookUniforms) {
        let record = limb.record, isGrowing = max(record.life.growing, record.lifeBefore.growing) > 0
        guard isGrowing || Float(record.seed >> 8 & 0xFFFF) / 0xFFFF < look.budShare, let end = limb.bounds.leaves.last else { return }
        let reach = (1 + 1.2 * max(look.sprayLength, look.curlLength)) * record.scale + end.reach
        guard max(record.life.glow, record.lifeBefore.glow) > 0.05 || !isGrowing, frustum.shows(end.center, reach) else { return }
        let scale = pixels(at: end.center, 0, frustum, frame)
        if isGrowing {
            let long = look.sprayLength * record.scale * scale
            // The nearer, the more of them.
            let count = min(1.4 * (long - 7), Float(Self.hairs))
            guard count > 0 else { return }
            let level = long > 260 ? 2 : long > 70 ? 1 : 0
            hairs[long > 120 ? 3 : 2].append(StrandItem(owner: UInt32(limb.index), kind: StrandItem.curl, index: 0, share: min(count, 1)))
            for index in 0..<Int(count.rounded(.up)) {
                hairs[level].append(StrandItem(owner: UInt32(limb.index), kind: StrandItem.hair, index: UInt32(index), share: min(count - Float(index), 1)))
            }
        } else {
            let share = smooth(1, 3, look.budSize * record.scale * scale)
            guard share > 0, record.life.decay < 0.3 else { return }
            let count = 4 + Int(record.seed & 7) * (Self.buds - 4) / 7
            for index in 0..<count { buds.append(StrandItem(owner: UInt32(limb.index), kind: StrandItem.bud, index: UInt32(index), share: share)) }
        }
    }
}
