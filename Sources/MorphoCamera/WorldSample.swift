import MorphoCore
import simd

/// What an observer takes along from one look at the living organism. Shares nothing with it, so it
/// may be handed to any thread, there to be made into a `WorldView`.
public struct WorldSample: Sendable {
    struct Limb: Sendable {
        var id: BranchID, parent: BranchID?, lineage: BranchID, generation: Int
        var scale, radius, length, velocity, glow, vigor, porosity: Double
        var bornAt: Double, attachS: Double
        var isLiving: Bool, isDormant: Bool, isRegeneration: Bool, isEngulfed: Bool
        var childCount: Int
        /// Where it goes on growing.
        var tipDirection: SIMD3<Double>
        /// Its outline within `points`.
        var points: Range<Int>
        /// Whether it is one of the axes that lead a life without a centre.
        var isLeading = false
        /// Whether it is the first of all, see `Organism.root`.
        var isRoot = false
        /// How much has withered away at its base. `length` and `points` are of what is left, `attachS` of its children counts from where the base was.
        var gone = 0.0
        /// Whether tissue has begun to wither from its tip, though it may live.
        var isWasting = false
        /// From where on it is to be seen, as an index into its outline: what lies before that has sunk into the dark, see `Succession.dusk`. All of it where
        /// this is the number of its points. Tissue in the dark is no part of the body to look at, but the camera keeps clear of it.
        var firstLit = 0
        var isDark: Bool { firstLit >= points.count }
    }

    struct Sheet: Sendable {
        var isFan: Bool, id: Int
        /// The limbs that bear it; twice the same for a fan.
        var limbs: (BranchID, BranchID)
        var size, vitality, perforation, tear, age, thickness: Double
        /// Whether it is still spreading.
        var isYoung: Bool
        /// Rows from the root to the margin, or along a web, of `columns + 1` places each.
        var grid: [SIMD3<Float>]
        static let columns = 8, rows = 3
    }

    let tick: Int
    let time: Double
    let revision: Int
    var limbs: [Limb]
    /// These, and the grids of sheets, are places as seen from `origin`.
    var points: [SIMD4<Float>]
    var sheets: [Sheet]
    var events: [BioEvent]
    /// Near the body, so that single precision is as good wherever it is, see `Organism.neighbourhood`.
    var origin = SIMD3<Double>.zero
}

/// Looks at the organism for the camera, on whatever thread owns that, and changes nothing in it. It
/// remembers the shapes of sheets, which seldom change, so keep one for each organism.
///
///     let sample = observer.look(at: organism)               // where the organism lives, some milliseconds
///     let world = WorldView(sample)                          // on any other thread, some tens of milliseconds
///     let pose = director.update(world: world, dt: elapsed)  // before each frame, some microseconds
public final class WorldObserver {
    /// Real seconds after which it is time for another look. Meanwhile the camera reckons with growth.
    public static let interval = 1.5
    /// Events older than this are no news, in simulated seconds.
    static let memory = 120.0
    /// But the lead of a life without a centre passes on once in some hundred seconds, and what comes of it is to be seen for as long.
    static let longMemory = 600.0

    private struct Known { var revision: Int, grid: [SIMD3<Float>] }
    private weak var organism: Organism?
    /// As seen from `origin`.
    private var fans: [Int: Known] = [:], webs: [Int: Known] = [:]
    private var origin = SIMD3<Double>.zero
    /// The organism itself remembers only so many events.
    private var passings: [BioEvent] = []

    public init() {}

    public func look(at organism: Organism) -> WorldSample {
        if organism !== self.organism { (fans, webs, passings) = ([:], [:], []) }
        self.organism = organism
        if organism.neighbourhood != origin { (origin, fans, webs) = (organism.neighbourhood, [:], [:]) }
        let time = organism.time, root = organism.root.id
        var points: [SIMD4<Float>] = [], limbs: [WorldSample.Limb] = []
        limbs.reserveCapacity(organism.branches.count)
        points.reserveCapacity(organism.branches.count * 16)
        for branch in organism.branches {
            let first = points.count
            var outline = organism.outline(of: branch, from: origin), length = branch.length
            let step = Double(Organism.outlineStride) * branch.nodeSpacing
            // In a life without a centre a great limb loses its tissue long before it is gone, behind a front and from its tip to where its heir stands.
            // What is left is a course without tissue, and no part of the body.
            if organism.config.succession != nil, branch.decay > 0 {
                let there = max((outline.lastIndex { $0.w > 0 } ?? 0) + 1, 2)
                if there < outline.count {
                    outline.removeLast(outline.count - there)
                    length = Double(there - 1) * step
                }
            }
            let front = organism.witheringFront(on: branch), gone = front > 0 ? max(min(Int(front / step), outline.count - 2), 0) : 0
            // What is there to be seen, and to run into, is the hollow wall of the end.
            if front > -Branch.witheringReach {
                for index in gone..<outline.count {
                    let s = Double(index) * step
                    guard s < front + Branch.wallReach else { break }
                    outline[index].w = Float(branch.standingRadius(at: min(s, length)))
                }
            }
            points.append(contentsOf: outline.dropFirst(gone))
            var firstLit = 0
            if let night = organism.nightfall(on: branch) {
                // What has given way is let go of as soon as nobody looks, and the beginning of the rest is more than half dark then.
                firstLit = branch.dusk > 0 ? points.count - first : min(max(Int(((night + 0.5 * Branch.duskReach) / step).rounded(.up)), 0), points.count - first)
            }
            let isDark = firstLit >= points.count - first
            let isGrowing = branch.velocity > 0 && branch.isLiving && !isDark
            limbs.append(.init(id: branch.id, parent: branch.parent, lineage: branch.lineage, generation: branch.generation,
                               scale: branch.scale, radius: gone > 0 ? branch.radius : Double(points[first].w), length: length - Double(gone) * step,
                               velocity: isGrowing ? branch.velocity : 0, glow: branch.glow, vigor: branch.vigor,
                               porosity: branch.porosity, bornAt: branch.bornAt, attachS: branch.attachS,
                               isLiving: branch.isLiving && !isDark, isDormant: branch.state == .dormant,
                               isRegeneration: branch.isRegeneration, isEngulfed: branch.isEngulfed, childCount: branch.children.count,
                               tipDirection: isGrowing ? branch.sample(at: branch.length).frame.tangent : .zero,
                               points: first..<points.count, isLeading: branch.isLeading, isRoot: branch.id == root, gone: Double(gone) * step, isWasting: branch.decay > 0, firstLit: firstLit))
        }
        let sheets = fans(of: organism) + webs(of: organism)
        let news = organism.events.recent, known = Set(passings.map(\.id))
        passings = (passings + news.filter { $0.kind == .passing && !known.contains($0.id) }).filter { $0.time > time - Self.longMemory }
        let recent = news.filter { $0.time > time - Self.memory && $0.kind != .passing }
        let events = passings.isEmpty ? recent : (passings + recent).sorted { ($0.time, $0.id) < ($1.time, $1.id) }
        return WorldSample(tick: organism.tick, time: time, revision: organism.revision, limbs: limbs, points: points,
                           sheets: sheets, events: events, origin: origin)
    }

    private func fans(of organism: Organism) -> [WorldSample.Sheet] {
        var known: [Int: Known] = [:]
        defer { fans = known }
        return organism.fans.compactMap { fan in
            guard let limb = organism.branch(id: fan.branch) else { return nil }
            let shape: Known
            if let old = fans[fan.id], old.revision == fan.revision {
                shape = old
            } else {
                let columns = WorldSample.Sheet.columns, rows = WorldSample.Sheet.rows
                shape = Known(revision: fan.revision, grid: (0...rows).flatMap { row in
                    (0...columns).map { SIMD3<Float>(fan.point(along: Double($0) / Double(columns), out: Double(row) / Double(rows), on: limb) - origin) }
                })
            }
            known[fan.id] = shape
            return .init(isFan: true, id: fan.id, limbs: (fan.branch, fan.branch), size: fan.size, vitality: fan.vitality,
                         perforation: fan.perforation, tear: fan.tear, age: fan.age, thickness: fan.thickness,
                         isYoung: fan.ribs.contains { !$0.isStalled } && fan.age < 200, grid: shape.grid)
        }
    }

    private func webs(of organism: Organism) -> [WorldSample.Sheet] {
        var known: [Int: Known] = [:]
        defer { webs = known }
        return organism.membranes.compactMap { web in
            guard let a = organism.branch(id: web.branchA), let b = organism.branch(id: web.branchB) else { return nil }
            let shape: Known
            if let old = webs[web.id], old.revision == web.revision {
                shape = old
            } else {
                let columns = WorldSample.Sheet.columns, rows = WorldSample.Sheet.rows
                var grid = [SIMD3<Float>](repeating: .zero, count: (rows + 1) * (columns + 1))
                for column in 0...columns {
                    let places = web.places(at: Double(column) / Double(columns))
                    let from = a.sample(at: places.a), to = b.sample(at: places.b)
                    // From skin to skin, where there is anything between them.
                    let width = max(simd_distance(from.position, to.position), 1e-9), open = max(width - from.radius - to.radius, 0)
                    let start = open > 0 ? from.radius / width : from.radius / max(from.radius + to.radius, 1e-9)
                    for row in 0...rows {
                        let share = start + open / width * Double(row) / Double(rows)
                        grid[row * (columns + 1) + column] = SIMD3<Float>(from.position - origin + share * (to.position - from.position))
                    }
                }
                shape = Known(revision: web.revision, grid: grid)
            }
            known[web.id] = shape
            return .init(isFan: false, id: web.id, limbs: (web.branchA, web.branchB), size: web.size, vitality: web.vitality,
                         perforation: web.perforation, tear: web.tear, age: web.age, thickness: web.thickness,
                         isYoung: web.age < 200, grid: shape.grid)
        }
    }
}

extension WorldSample {
    /// Those of `points` that make up the body as it is seen; all of them, should there be none.
    var pointsInTheLight: [SIMD4<Float>] {
        guard limbs.contains(where: { $0.firstLit > 0 }) else { return points }
        let lit = limbs.flatMap { points[$0.points].dropFirst($0.firstLit) }
        return lit.isEmpty ? points : lit
    }
}
