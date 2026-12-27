import MorphoCore
import simd

/// The organism as the camera knows it: what there is to look at, what has happened, how large it
/// is, and where its tissue stands. An immutable copy, which may be made and used on any thread.
public struct WorldView: Sendable {
    /// Of the organism at the time of the look, in simulated seconds.
    public let time: Double
    public let tick: Int
    public let revision: Int
    /// In ascending order of their keys, the body first.
    public let regions: [Region]
    /// Of the last two simulated minutes, and passings of the lead for longer; oldest first.
    public let events: [BioEvent]
    /// The middle of the body, and the distance of its furthest point from there.
    public let center: SIMD3<Double>
    public let radius: Double
    /// The outermost points of the body on all sides.
    let hull: [SIMD3<Double>]
    /// What tells how the body as a whole has changed.
    public let living: Int
    let mass: Double
    /// How many living limbs come from no other that lives. An organism has one, and one without a centre at times has more.
    let founders: Int
    /// Of every limb, in ascending order of their IDs.
    private let limbs: [(id: BranchID, mother: BranchID, isLiving: Bool, tip: SIMD3<Double>)]
    /// Of webs and of fans, each in ascending order.
    private let sheets: (webs: [Int], fans: [Int])
    let tree: SolidTree
    let roadmap: Roadmap

    /// Takes about a tenth of a second for a grown organism, and up to a quarter where the processor is busy (of that `coils` 1 ms, `vaults` about 10), so do it off the thread that draws.
    public init(_ sample: WorldSample) {
        (time, tick, revision, events) = (sample.time, sample.tick, sample.revision, sample.events)
        // All of it is worked out as seen from near the body, for much is measured in single precision, and only then moved to where the body is.
        let near = SolidTree(Self.solids(of: sample)), origin = sample.origin, hull = Self.hull(of: sample.pointsInTheLight)
        let low = hull.reduce(hull[0]) { simd_min($0, $1) }, high = hull.reduce(hull[0]) { simd_max($0, $1) }, center = (low + high) / 2
        // At birth it is a point.
        let radius = max(hull.reduce(0) { max($0, simd_distance($1, center)) }, 1)
        (tree, self.hull, self.center, self.radius) = (near.seen(from: origin), hull.map { $0 + origin }, center + origin, radius)
        // An heir may stand on the dead limb that it has taken over from for a while yet.
        let alive = Set(sample.limbs.lazy.filter(\.isLiving).map(\.id))
        founders = sample.limbs.reduce(0) { $0 + ($1.isLiving && ($1.parent == nil || $1.isLeading && !alive.contains($1.parent!)) ? 1 : 0) }
        living = alive.count
        limbs = sample.limbs.map { ($0.id, $0.parent ?? -1, $0.isLiving, SIMD3<Double>(sample.points[$0.points.upperBound - 1].xyz) + origin) }
        sheets = (sample.sheets.filter { !$0.isFan }.map(\.id), sample.sheets.filter(\.isFan).map(\.id))
        mass = sample.limbs.reduce(0) { $0 + ($1.isLiving ? $1.radius * $1.radius * $1.length : 0) }
        let map = Roadmap(tree: near, center: center, radius: radius)
        roadmap = map.moved(by: origin)
        let root = sample.limbs.first(where: \.isRoot) ?? sample.limbs[0]
        var body = Region(key: .body, center: center, radius: radius, samples: hull, limb: root.id, family: root.id, lineage: root.lineage, size: radius)
        (body.rank, body.openness) = (1, 1)
        let found = RegionFinder(sample: sample, tree: near, bodyRadius: radius, center: center, roadmap: map).all().sorted { $0.key < $1.key }
        regions = ([body] + found).map { $0.moved(by: origin) }
    }

    public init(of organism: Organism) { self.init(WorldObserver().look(at: organism)) }

    public func region(_ key: RegionKey) -> Region? {
        var low = 0, high = regions.count
        while low < high {
            let middle = (low + high) / 2
            if regions[middle].key < key { low = middle + 1 } else { high = middle }
        }
        return low < regions.count && regions[low].key == key ? regions[low] : nil
    }

    private func limb(_ id: BranchID) -> (id: BranchID, mother: BranchID, isLiving: Bool, tip: SIMD3<Double>)? {
        let index = limbs.partitioningIndex { $0.id >= id }
        return index < limbs.count && limbs[index].id == id ? limbs[index] : nil
    }

    func isChild(_ id: BranchID, of mother: BranchID) -> Bool { limb(id)?.mother == mother }

    /// How many children it is known lately to have borne.
    func children(of id: BranchID) -> Int { events.reduce(0) { $0 + ($1.kind == .branch && isChild($1.branch, of: id) ? 1 : 0) } }

    func tip(of id: BranchID) -> SIMD3<Double>? { limb(id)?.tip }

    /// Whether a region's limb lives and its sheet is there, also when others have taken its place in `regions`.
    func isPresent(_ key: RegionKey, on id: BranchID) -> Bool {
        guard key.kind != .body else { return true }
        // Of what it is seen from within, much stands on long after its death.
        if key.kind == .coil || key.kind == .vault { return limb(id) != nil }
        guard limb(id)?.isLiving == true else { return false }
        func has(_ ids: [Int]) -> Bool {
            let index = ids.partitioningIndex { $0 >= key.id }
            return index < ids.count && ids[index] == key.id
        }
        return key.kind == .web ? has(sheets.webs) : key.kind == .fan || key.kind == .margin ? has(sheets.fans) : true
    }

    /// The distance from `point` to the nearest tissue, sheets included, or nil if there is none
    /// within `limit`. Negative inside a limb. Takes some microseconds.
    public func distance(to point: SIMD3<Double>, within limit: Double) -> Double? {
        tree.nearest(to: point, within: limit, padded: false)?.distance
    }

    /// Simulated seconds of growth that are kept clear ahead of every tip.
    static let foresight = 5.0

    private static func solids(of sample: WorldSample) -> [SolidTree.Solid] {
        var solids: [SolidTree.Solid] = []
        solids.reserveCapacity(sample.points.count + sample.sheets.count * 50)
        var girths: [BranchID: Double] = [:]
        girths.reserveCapacity(sample.limbs.count)
        for limb in sample.limbs {
            girths[limb.id] = limb.radius
            // Where it leaves its mother it is widened by a collar, a fillet about two of its radii wide,
            // which in the corner stands out by a third of that.
            let host = limb.parent.flatMap { girths[$0] } ?? 0, collar = 0.65 * limb.radius, reach = host + 2.5 * limb.radius
            // The course between two points bends a little.
            let slack = 0.1 * limb.scale + 0.025, count = limb.points.count
            func pad(_ index: Int) -> Float {
                let along = Double(index) * limb.scale
                return Float(slack + (limb.parent == nil || along > 2 * reach ? 0 : collar * min(1, max(0, 2 - along / reach))))
            }
            for index in 0..<max(count - 1, 1) {
                let a = sample.points[limb.points.lowerBound + index], b = sample.points[limb.points.lowerBound + min(index + 1, count - 1)]
                solids.append(.init(a: a, b: b, c: SIMD4(pad(index), pad(index + 1), 0, 0), owner: limb.id, kind: .limb))
            }
            if limb.velocity > 0, var end = sample.points[limb.points].last {
                let start = end
                end += SIMD4(SIMD3<Float>(limb.tipDirection * limb.velocity * foresight), 0)
                solids.append(.init(a: start, b: end, c: SIMD4(repeating: Float(slack)), owner: limb.id, kind: .ahead))
            }
        }
        let wide = WorldSample.Sheet.columns + 1
        for (index, sheet) in sample.sheets.enumerated() where sheet.vitality > 0.02 {
            // For its folds.
            let pad = Float(0.12 * sheet.size)
            for row in 0..<WorldSample.Sheet.rows {
                for column in 0..<WorldSample.Sheet.columns {
                    let at = row * wide + column, corners = [at, at + 1, at + wide + 1, at + wide].map { SIMD4(sheet.grid[$0], 0) }
                    for (a, b, c) in [(0, 1, 2), (0, 2, 3)] {
                        solids.append(.init(a: corners[a], b: corners[b], c: SIMD4(corners[c].xyz, pad), owner: index, kind: .sheet))
                    }
                }
            }
        }
        return solids
    }

    /// The furthest points in each of many directions.
    private static func hull(of points: [SIMD4<Float>]) -> [SIMD3<Double>] {
        let directions = (0..<64).map { SIMD3<Float>(evenDirection($0, of: 64)) }
        // From a few points of each limb: ends matter most, and the stride misses none by much.
        var best = [(reach: Float, index: Int)](repeating: (-.infinity, 0), count: directions.count)
        for (index, point) in points.enumerated() {
            for (at, direction) in directions.enumerated() {
                let reach = simd_dot(direction, point.xyz) + point.w
                if reach > best[at].reach { best[at] = (reach, index) }
            }
        }
        return best.enumerated().map { SIMD3<Double>(points[$1.index].xyz + points[$1.index].w * directions[$0]) }
    }
}

private extension Region {
    /// The same elsewhere.
    func moved(by shift: SIMD3<Double>) -> Region {
        var region = self
        region.center += shift
        for index in region.samples.indices { region.samples[index] += shift }
        if let stand { region.stand = stand + shift }
        if let foot { region.foot = foot + shift }
        return region
    }
}
