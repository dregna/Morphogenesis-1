import MorphoCore
import simd

/// Names a thing to look at, from one snapshot to the next and across a save.
public struct RegionKey: Hashable, Comparable, Codable, Sendable {
    /// The numbers are in saves: never change one.
    public enum Kind: UInt8, Codable, CaseIterable, Sendable {
        /// The whole organism.
        case body = 0
        /// A limb of some size, a growing tip, and the place where a limb leaves its mother.
        case limb = 1, tip = 2, joint = 3
        /// A sheet on one limb, and one between two.
        case fan = 4, web = 5
        /// Small things: a fine curled end, the margin of a fan, and the skin of a stout limb.
        case curl = 6, margin = 7, skin = 8
        /// Where something has just happened.
        case event = 9
        /// The inside of a limb that winds about itself, seen along its axis; and great limbs that arch overhead, seen from among them.
        case coil = 10, vault = 11

        /// Whether it is looked at from very near.
        var isSmall: Bool { [.curl, .margin, .skin].contains(self) }
    }

    public let kind: Kind
    /// Of the limb, the sheet or the event.
    public let id: Int

    public static func < (a: RegionKey, b: RegionKey) -> Bool { (a.kind.rawValue, a.id) < (b.kind.rawValue, b.id) }

    static let body = RegionKey(kind: .body, id: 0)
}

/// Something worth looking at, as it was at the time of a snapshot. All shares are from 0 to 1.
public struct Region: Sendable {
    public let key: RegionKey
    public var center: SIMD3<Double>
    /// Everything that belongs to it is within this distance from `center`.
    public var radius: Double
    /// Places on it that should be seen, in their order along it.
    var samples: [SIMD3<Double>]
    /// The limb that it is, or belongs to.
    public var limb: BranchID
    /// The great limb of which that is a part: its ancestor of the second order, or itself if it is of a lower one. The order of a limb counts from the
    /// nearest leading axis, or in a life that has none from the founder, where it is the generation.
    public var family: BranchID
    public var lineage: BranchID
    /// Across a sheet; out of the skin for a place on it.
    var normal: SIMD3<Double>?
    /// Where it is growing to.
    var heading: SIMD3<Double>?
    /// What tells whether it has changed since: a length.
    var size: Double
    /// How much it is growing or changing now, and how much energy moves in it.
    var activity = 0.0, energy = 0.0
    var youth = 0.0
    /// How rare it is of its kind and size.
    var rarity = 0.0
    /// How large it is beside others of its kind.
    var rank = 0.0
    /// How many of the ways from it lead into open water.
    var openness = 0.0
    var event: BioEvent?
    /// Where to stand to see it, if there is one place for that.
    var stand: SIMD3<Double>?
    /// Where one looks first from there, before the gaze rises to `center`.
    var foot: SIMD3<Double>?
    /// For a sheet: from it to others that stand behind or before it, if there are any, and how many.
    var beyond: SIMD3<Double>?, layers = 0
}

/// Finds what there is to look at. Everything here depends on the sample alone, in a definite order.
struct RegionFinder {
    let sample: WorldSample
    let tree: SolidTree
    let bodyRadius: Double, center: SIMD3<Double>
    let roadmap: Roadmap
    private let places: [BranchID: Int]
    private let families: [BranchID]
    /// See `Region.family`.
    private let orders: [Int]

    init(sample: WorldSample, tree: SolidTree, bodyRadius: Double, center: SIMD3<Double>, roadmap: Roadmap) {
        self.sample = sample
        self.tree = tree
        (self.bodyRadius, self.center, self.roadmap) = (bodyRadius, center, roadmap)
        // Only ever asked for one key at a time.
        var places: [BranchID: Int] = [:]
        places.reserveCapacity(sample.limbs.count)
        var families: [BranchID] = [], orders: [Int] = []
        families.reserveCapacity(sample.limbs.count)
        orders.reserveCapacity(sample.limbs.count)
        for (index, limb) in sample.limbs.enumerated() {
            places[limb.id] = index
            // Parents come before their children.
            let mother = limb.isLeading ? nil : limb.parent.flatMap { places[$0] }
            orders.append(mother.map { orders[$0] + 1 } ?? 0)
            families.append(orders[index] <= 2 ? limb.id : mother.map { families[$0] } ?? limb.id)
        }
        self.places = places
        self.orders = orders
        self.families = families
    }

    func all() -> [Region] {
        var regions = limbs() + tips() + joints() + fans() + webs() + curls() + skins() + events() + coils() + vaults()
        regions.withUnsafeMutableBufferPointer { buffer in
            for index in buffer.indices { buffer[index].openness = openness(of: buffer[index]) }
        }
        return regions.filter { $0.radius > 0 && $0.openness > 0.12 && !isInTheDark($0) }
    }

    /// Whether the place on its limb, or on the one that bears that, that is nearest to its middle has sunk into the dark.
    private func isInTheDark(_ region: Region) -> Bool {
        guard let index = index(region.limb) else { return false }
        let limb = sample.limbs[index]
        guard limb.firstLit > 0, !limb.isDark else { return limb.isDark }
        let points = outline(limb), middle = SIMD3<Float>(region.center)
        let nearest = points.indices.min { simd_distance_squared(points[$0].xyz, middle) < simd_distance_squared(points[$1].xyz, middle) }!
        return nearest - points.startIndex < limb.firstLit
    }

    // MARK: Limbs

    func index(_ id: BranchID) -> Int? { places[id] }

    func outline(_ limb: WorldSample.Limb) -> ArraySlice<SIMD4<Float>> { sample.points[limb.points] }

    /// The place at a share of the length, by the outline.
    func place(_ limb: WorldSample.Limb, at share: Double) -> SIMD4<Double> {
        let points = outline(limb), at = min(max(share, 0), 1) * Double(points.count - 1), low = min(Int(at), points.count - 1), high = min(low + 1, points.count - 1)
        let a = SIMD4<Double>(points[points.startIndex + low]), b = SIMD4<Double>(points[points.startIndex + high])
        return a + (b - a) * (at - Double(low))
    }

    func region(_ kind: RegionKey.Kind, _ id: Int, of index: Int, _ points: [SIMD4<Double>], size: Double) -> Region {
        let limb = sample.limbs[index]
        let low = points.reduce(points[0]) { simd_min($0, $1) }, high = points.reduce(points[0]) { simd_max($0, $1) }
        let middle = (low + high) / 2, center = SIMD3(middle.x, middle.y, middle.z)
        let samples = points.map { SIMD3($0.x, $0.y, $0.z) }
        let radius = zip(samples, points).reduce(0) { max($0, simd_distance($1.0, center) + $1.1.w) }
        var region = Region(key: RegionKey(kind: kind, id: id), center: center, radius: radius, samples: samples, limb: limb.id,
                            family: families[index], lineage: limb.lineage, size: size)
        region.energy = limb.glow
        region.activity = limb.velocity > 0 ? 0.4 + 0.6 * limb.glow : 0
        region.youth = max(0, 1 - (sample.time - limb.bornAt) / 240)
        return region
    }

    /// The first `count` by size, with their rank among each other.
    func largest(_ count: Int, of indices: [(size: Double, index: Int)]) -> [(size: Double, index: Int, rank: Double)] {
        let sorted = indices.sorted { ($0.size, $1.index) > ($1.size, $0.index) }.prefix(count)
        return sorted.enumerated().map { ($1.size, $1.index, 1 - Double($0) / Double(max(sorted.count, 1))) }
    }

    /// Up to where along a limb there is more than a thread of it.
    private func soundShare(_ limb: WorldSample.Limb) -> Double {
        let points = outline(limb), last = points.lastIndex { Double($0.w) > 0.3 * limb.radius } ?? points.startIndex
        return Double(last - points.startIndex) / Double(max(points.count - 1, 1))
    }

    private func limbs() -> [Region] {
        let candidates = sample.limbs.enumerated().filter { $1.isLiving && $1.length > 4 * $1.radius && $1.length > 0.06 * bodyRadius }
        return largest(56, of: candidates.map { ($1.radius.squareRoot() * $1.length, $0) }).compactMap { size, index, rank in
            let limb = sample.limbs[index]
            // What of the great ones is hidden in others is passed over, and so is an end that has withered to a thread.
            let there = limb.isWasting ? soundShare(limb) : 1
            guard there > 0.3 else { return nil }
            var region = region(.limb, limb.id, of: index, (0...10).map { place(limb, at: (0.12 + 0.88 * Double($0) / 10) * there) }, size: limb.length)
            region.rank = rank
            region.rarity = limb.isRegeneration ? 0.7 : max(0, 0.6 - 0.2 * Double(orders[index]))
            return region
        }
    }

    private func tips() -> [Region] {
        let candidates = sample.limbs.enumerated().filter { $1.velocity > 0 && !$1.isEngulfed && $1.length > 0.5 * $1.scale }
        return largest(48, of: candidates.map { ($1.scale * (0.3 + $1.glow), $0) }).map { size, index, rank in
            let limb = sample.limbs[index], reach = min(2.2 * limb.scale, limb.length)
            var points = (0...4).map { place(limb, at: 1 - reach / limb.length * Double($0) / 4) }
            // The hairs at its tip, which are drawn about as long as the limb's scale.
            points.append(points[0] + SIMD4(limb.tipDirection * 0.8 * limb.scale, 0))
            var region = region(.tip, limb.id, of: index, points, size: limb.length)
            region.heading = limb.tipDirection
            region.rank = rank
            region.rarity = limb.isRegeneration ? 0.8 : 0
            return region
        }
    }

    private func joint(_ index: Int, kind: RegionKey.Kind, id: Int) -> Region? {
        let limb = sample.limbs[index]
        guard let parent = limb.parent.flatMap({ self.index($0) }) else { return nil }
        let mother = sample.limbs[parent], share = (limb.attachS - mother.gone) / max(mother.length, 1e-9)
        guard share > 0 else { return nil }
        let girth = place(mother, at: share).w, reach = girth + 2.2 * limb.radius + 0.6 * limb.scale
        let points = [place(limb, at: min(0.5 * (girth + reach) / max(limb.length, 1e-9), 1)), place(limb, at: min(1.4 * reach / max(limb.length, 1e-9), 1)),
                      place(mother, at: share - reach / max(mother.length, 1e-9)), place(mother, at: share + reach / max(mother.length, 1e-9))]
        return region(kind, id, of: index, points, size: limb.radius)
    }

    private func joints() -> [Region] {
        let candidates = sample.limbs.enumerated().filter { $1.parent != nil && $1.isLiving && $1.length > 5 * $1.radius }
        return largest(30, of: candidates.map { ($1.radius, $0) }).compactMap { size, index, rank in
            guard var region = joint(index, kind: .joint, id: sample.limbs[index].id) else { return nil }
            region.rank = rank
            return region
        }
    }

    private func curls() -> [Region] {
        let candidates = sample.limbs.enumerated().filter { $1.isDormant && $1.isLiving && !$1.isWasting && !$1.isEngulfed && $1.scale < 0.5 && $1.length > 4 * $1.scale }
        return largest(40, of: candidates.map { ($1.radius * $1.length.squareRoot(), $0) }).map { size, index, rank in
            let limb = sample.limbs[index], share = min(8 * limb.scale / limb.length, 0.6)
            var region = region(.curl, limb.id, of: index, (0...8).map { place(limb, at: 1 - share * Double($0) / 8) }, size: limb.length)
            region.rank = rank
            return region
        }
    }

    private func skins() -> [Region] {
        let candidates = sample.limbs.enumerated().filter { $1.isLiving && $1.radius > 0.25 && $1.length > 5 * $1.radius }
        return largest(36, of: candidates.map { ($1.radius * (0.5 + $1.porosity + $1.glow), $0) }).compactMap { size, index, rank in
            let limb = sample.limbs[index]
            // The place on it with the freest view, among some along and around it.
            var best: (free: Double, point: SIMD3<Double>, out: SIMD3<Double>, girth: Double)?
            for step in 0..<5 {
                let share = 0.3 + 0.13 * Double(step), here = place(limb, at: share), ahead = place(limb, at: share + 0.05)
                let axis = SIMD3(here.x, here.y, here.z), along = simd_normalize(SIMD3(ahead.x, ahead.y, ahead.z) - axis + SIMD3(1e-12, 0, 0))
                let side = perpendicular(to: along)
                for turn in 0..<6 {
                    let angle = Double(turn) * Golden.goldenAngle + Double(limb.id), out = cos(angle) * side + sin(angle) * simd_cross(along, side)
                    let start = axis + out * (here.w * 1.15 + 0.02), hit = tree.cast(from: start, along: out, within: 10 * here.w + 4).limb
                    let free = hit?.distance ?? 10 * here.w + 4
                    if free > (best?.free ?? 1.5 * here.w + 1) { best = (free, axis + out * here.w, out, here.w) }
                }
            }
            guard let best else { return nil }
            // A patch in which the strands and pores can be told apart.
            let reach = min(0.55 * best.girth, 0.9 + 0.1 * best.girth), side = perpendicular(to: best.out)
            let points = [.zero, side, -side, simd_cross(best.out, side), -simd_cross(best.out, side)].map { SIMD4(best.point + reach * $0, 0) }
            var region = region(.skin, limb.id, of: index, points, size: limb.radius)
            region.normal = best.out
            region.rank = rank
            region.activity = 0
            return region
        }
    }

    // MARK: Sheets

    private func isDark(_ sheet: WorldSample.Sheet) -> Bool { [sheet.limbs.0, sheet.limbs.1].contains { index($0).map { sample.limbs[$0].isDark } ?? false } }

    /// Share of a sheet's inner places that no limb covers.
    private func clearShare(_ sheet: WorldSample.Sheet) -> Double {
        let wide = WorldSample.Sheet.columns + 1
        var clear = 0, all = 0
        for row in 1..<WorldSample.Sheet.rows {
            for column in stride(from: 1, to: wide - 1, by: 1) {
                all += 1
                if let near = tree.nearest(to: SIMD3<Double>(sheet.grid[row * wide + column]), within: 0.02, padded: false), near.kind == .limb { continue }
                clear += 1
            }
        }
        return Double(clear) / Double(max(all, 1))
    }

    private func area(_ sheet: WorldSample.Sheet) -> (area: Double, normal: SIMD3<Double>) {
        let wide = WorldSample.Sheet.columns + 1
        var area = 0.0, normal = SIMD3<Float>.zero
        for row in 0..<WorldSample.Sheet.rows {
            for column in 0..<WorldSample.Sheet.columns {
                let at = row * wide + column, across = simd_cross(sheet.grid[at + wide + 1] - sheet.grid[at], sheet.grid[at + wide] - sheet.grid[at + 1]) / 2
                area += Double(simd_length(across))
                normal += across
            }
        }
        let length = simd_length(normal)
        return (area, length > 0 ? SIMD3<Double>(normal / length) : SIMD3(0, 0, 1))
    }

    private func region(_ kind: RegionKey.Kind, of sheet: WorldSample.Sheet, _ points: [SIMD3<Float>], normal: SIMD3<Double>, size: Double) -> Region? {
        guard let index = index(sheet.limbs.0) else { return nil }
        var region = region(kind, sheet.id, of: index, points.map { SIMD4(SIMD3<Double>($0), 0) }, size: size)
        region.normal = normal
        region.activity = sheet.isYoung ? 0.6 : 0
        region.youth = max(0, 1 - sheet.age / 240)
        return region
    }

    private func fans() -> [Region] {
        let wide = WorldSample.Sheet.columns + 1
        let known = sample.sheets.enumerated().compactMap { index, sheet -> (size: Double, index: Int)? in
            guard sheet.isFan, sheet.vitality > 0.3, !isDark(sheet) else { return nil }
            return (area(sheet).area, index)
        }
        let greatest = largest(50, of: known), faces = greatest.map { _, index, _ -> (middle: SIMD3<Double>, normal: SIMD3<Double>) in
            let grid = sample.sheets[index].grid
            return (SIMD3<Double>(grid.reduce(.zero, +) / Float(grid.count)), area(sample.sheets[index]).normal)
        }
        return greatest.flatMap { size, index, rank -> [Region] in
            let sheet = sample.sheets[index], clear = clearShare(sheet), normal = area(sheet).normal
            guard clear > 0.35 else { return [] }
            let row = { (r: Int) in stride(from: 0, to: wide, by: 2).map { sheet.grid[r * wide + $0] } }
            var result: [Region] = []
            if var fan = region(.fan, of: sheet, row(3) + row(1), normal: normal, size: size.squareRoot()) {
                fan.rank = rank * clear
                fan.rarity = 0.5 * rank * rank
                // Others that stand behind it, face to face: one looks through all of them.
                let behind = greatest.indices.filter { other in
                    guard greatest[other].index != index else { return false }
                    let way = faces[other].middle - fan.center, distance = simd_length(way)
                    return distance > 0.3 * fan.radius && distance < 4.5 * fan.radius && abs(simd_dot(way, normal)) > 0.6 * distance && abs(simd_dot(faces[other].normal, normal)) > 0.5
                }.sorted { simd_distance_squared(faces[$0].middle, fan.center) < simd_distance_squared(faces[$1].middle, fan.center) }
                if let next = behind.first {
                    fan.beyond = simd_normalize(faces[next].middle - fan.center)
                    fan.layers = behind.count
                    fan.rarity = min(fan.rarity + 0.3 * Double(min(behind.count, 3)), 1)
                }
                result.append(fan)
            }
            if sheet.age > 60, rank > 0.3 {
                // Where the sheet reaches furthest.
                let last = WorldSample.Sheet.rows * wide
                let column = (1..<wide - 1).max { a, b in
                    simd_distance(sheet.grid[last + a], sheet.grid[a]) < simd_distance(sheet.grid[last + b], sheet.grid[b])
                }!
                let edge = [column - 1, column, column + 1].map { sheet.grid[last + $0] }, inner = [column - 1, column, column + 1].map { sheet.grid[last - wide + $0] }
                let middle = edge[1] + 0.3 * (inner[1] - edge[1])
                let points = (edge + inner).map { middle + 0.45 * ($0 - middle) }
                let across = simd_cross(edge[2] - edge[0], inner[1] - edge[1]), length = simd_length(across)
                if var margin = region(.margin, of: sheet, points, normal: length > 0 ? SIMD3<Double>(across / length) : normal, size: size.squareRoot()) {
                    margin.rank = rank * clear
                    margin.rarity = 0.3 + 0.4 * sheet.perforation
                    margin.activity = 0
                    result.append(margin)
                }
            }
            return result
        }
    }

    /// Webs count by the area that the limbs leave open, for many are little more than a seam between two.
    private func webs() -> [Region] {
        let wide = WorldSample.Sheet.columns + 1
        let known = sample.sheets.enumerated().compactMap { index, sheet -> (size: Double, index: Int)? in
            guard !sheet.isFan, sheet.vitality > 0.3, !isDark(sheet) else { return nil }
            let size = area(sheet).area * clearShare(sheet)
            return size > 0.25 * sheet.size * sheet.size ? (size, index) : nil
        }
        return largest(24, of: known).compactMap { size, index, rank in
            let sheet = sample.sheets[index]
            let points = [2, 4, 6, 8].flatMap { column in [0, 1, 3].map { sheet.grid[$0 * wide + column] } }
            guard var web = region(.web, of: sheet, points, normal: area(sheet).normal, size: size.squareRoot()) else { return nil }
            web.rank = rank
            // A hundredth of the square across the body is a great one, see docs/MEMBRANES.md.
            web.rarity = min(1, 0.25 + size / (0.01 * 4 * bodyRadius * bodyRadius))
            return web
        }
    }

    // MARK: Events

    /// How seldom each kind comes, or how much there is to see of it.
    static func weight(of event: BioEvent) -> Double {
        switch event.kind {
        case .passing: return 1.2
        case .regeneration, .lineage: return 1
        case .fusion: return 0.95
        case .membrane: return event.membrane?.change == .lost ? 0.2 : 0.9
        case .mutation: return min(0.8, 0.35 + 2 * event.magnitude)
        case .fan: return event.fan?.change == .lost ? 0.2 : 0.7
        case .collapse: return 0.6
        case .awakening: return 0.5
        case .branch: return min(0.6, 0.15 + event.magnitude)
        case .dormancy: return 0.15
        case .death: return 0.1
        }
    }

    private func events() -> [Region] {
        var regions: [Region] = []
        let sorted = sample.events.enumerated().map { ($1, Self.weight(of: $1) * (0.4 + min($1.magnitude, 1)), $0) }
            // A passing of the lead goes on for longer, and seldom comes.
            .filter { $0.0.time > sample.time - 60 || $0.0.kind == .passing }.sorted { ($0.1, $0.2) > ($1.1, $1.2) }
        for (event, value, _) in sorted.prefix(24) {
            guard let index = index(event.branch), sample.limbs[index].isLiving else { continue }
            let limb = sample.limbs[index], number = Int(event.id.split(separator: "-").last ?? "") ?? 0
            let id = event.kind.rawValue << 40 | number
            var region: Region
            if let sheetID = event.fan?.id ?? event.membrane?.id,
               let sheet = sample.sheets.first(where: { $0.isFan == (event.fan != nil) && $0.id == sheetID }) {
                let points = sheet.grid.enumerated().filter { $0.offset % 4 == 0 }.map { SIMD4(SIMD3<Double>($0.element), 0) }
                region = self.region(.event, id, of: index, points, size: sheet.size)
                region.normal = area(sheet).normal
                // What has only begun is shown where it will be.
                region.radius = max(region.radius, 2 * sheet.size)
            } else if let joint = joint(index, kind: .event, id: id) {
                region = joint
                // With what now goes on as the first of all.
                if event.kind == .passing { region = self.region(.event, id, of: index, joint.samples.map { SIMD4($0, 0) } + [place(limb, at: 0.2), place(limb, at: 0.4)], size: limb.length) }
            } else {
                region = self.region(.event, id, of: index, (0...4).map { place(limb, at: Double($0) / 4) }, size: limb.length)
            }
            region.event = event
            region.activity = 1
            region.youth = 1
            region.rarity = Self.weight(of: event)
            region.rank = min(value, 1)
            regions.append(region)
        }
        return regions
    }

    // MARK: Surroundings

    /// The share of directions from it in which, some way off, there is nothing.
    private func openness(of region: Region) -> Double {
        // These are seen from within.
        if let stand = region.stand { return region.samples.reduce(0) { $0 + (tree.sees($1, from: stand, short: 0.1) ? 1 : 0) } / Double(region.samples.count) }
        let reach = 3 * region.radius + 0.5
        var free = 0
        for index in 0..<16 {
            let direction = evenDirection(index, of: 16)
            // From outside of it, looking in: its own limb must not be in its way.
            let eye = region.center + direction * reach
            if let near = tree.nearest(to: eye, within: 0.25 * region.radius + 0.1, padded: false), near.distance < 0.25 * region.radius { continue }
            let target = region.samples[index % region.samples.count], way = target - eye, length = simd_length(way)
            if let hit = tree.cast(from: eye, along: way / length, within: length).limb, hit.distance < length - 0.5 * region.radius - 0.05 { continue }
            free += 1
        }
        return Double(free) / 16
    }
}

/// The direction in place `index` of `count` that are spread evenly over the sphere by the golden angle.
func evenDirection(_ index: Int, of count: Int, turned: Double = 0) -> SIMD3<Double> {
    let y = 1 - 2 * (Double(index) + 0.5) / Double(count), angle = Double(index) * Golden.goldenAngle + turned, r = (1 - y * y).squareRoot()
    return SIMD3(r * cos(angle), y, r * sin(angle))
}

func perpendicular(to v: SIMD3<Double>) -> SIMD3<Double> {
    simd_normalize(simd_cross(v, abs(v.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)))
}
