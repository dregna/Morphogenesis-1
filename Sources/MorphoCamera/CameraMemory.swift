import Foundation
import MorphoCore
import simd

/// What the camera remembers of what it has seen (SPEC §21). Of bounded size, and in definite order.
struct CameraMemory: Codable, Equatable {
    struct Visit: Codable, Equatable {
        let key: RegionKey
        /// In the camera's own seconds.
        var lastTime: Double
        var count: Int
        /// From it toward the eye, and the distance of that.
        var direction: SIMD3<Double>, distance: Double
        /// `Region.size` at that time.
        var size: Double
        var firstSize: Double
    }

    /// Seconds lately spent with something, of which half is forgotten in `halfLife`.
    struct Share: Codable, Equatable {
        let id: Int
        var seconds: Double
    }

    struct Whole: Codable, Equatable {
        var time: Double, radius: Double, mass: Double, living: Double
    }

    /// In ascending order of their keys.
    private(set) var visits: [Visit] = []
    /// Great limbs and lineages, by ID.
    private(set) var families: [Share] = [], lineages: [Share] = []
    /// Parts of space by when they were last looked at, in ascending order of their numbers.
    private(set) var cells: [Int] = []
    private(set) var cellTimes: [Double] = []
    /// When the body was last seen from about each of some even directions.
    private(set) var sides = [Double](repeating: -3600, count: Self.sideCount)
    private(set) var whole: Whole?

    /// Passings of the lead that it wanted to go and see and found no way to look at, and how often. Nil in states saved before there was this.
    private(set) var missed: [Miss]?

    struct Miss: Codable, Equatable {
        let key: RegionKey
        var count: Int
    }
    /// After so many plans that came to nothing it lets one be.
    static let mostTries = 3

    /// The lead passes on once in a long while. For that it leaves everything else, unless there is no view of it to be had.
    func awaits(_ region: Region) -> Bool {
        region.isPassing && visit(region.key) == nil && missed?.first { $0.key == region.key }?.count ?? 0 < Self.mostTries
    }

    mutating func miss(_ key: RegionKey) {
        var list = missed ?? []
        if let index = list.firstIndex(where: { $0.key == key }) { list[index].count += 1 } else { list.append(Miss(key: key, count: 1)) }
        missed = list.suffix(16)
    }

    static let mostVisits = 600, mostCells = 1500, mostShares = 200, sideCount = 20
    static let halfLife = 1500.0
    /// Edge of a part of space.
    static let cellSize = 8.0

    func visit(_ key: RegionKey) -> Visit? {
        let index = visits.partitioningIndex { $0.key >= key }
        return index < visits.count && visits[index].key == key ? visits[index] : nil
    }

    /// A region has come to be the subject.
    mutating func begin(_ region: Region, from eye: SIMD3<Double>, at time: Double) {
        let way = eye - region.center, distance = max(simd_length(way), 1e-9), index = visits.partitioningIndex { $0.key >= region.key }
        if index < visits.count, visits[index].key == region.key {
            visits[index].lastTime = time
            visits[index].count += 1
            (visits[index].direction, visits[index].distance, visits[index].size) = (way / distance, distance, region.size)
        } else {
            visits.insert(Visit(key: region.key, lastTime: time, count: 1, direction: way / distance, distance: distance, size: region.size, firstSize: region.size), at: index)
        }
        if visits.count > Self.mostVisits { visits.remove(at: visits.indices.min { visits[$0].lastTime < visits[$1].lastTime }!) }
    }

    /// The subject has been in view for `seconds` more.
    mutating func dwell(on region: Region, from eye: SIMD3<Double>, for seconds: Double, at time: Double) {
        let index = visits.partitioningIndex { $0.key >= region.key }
        if index < visits.count, visits[index].key == region.key {
            visits[index].lastTime = time
            visits[index].size = region.size
        }
        guard region.key.kind != .body else { return }
        Self.add(seconds, to: region.family, in: &families)
        Self.add(seconds, to: region.lineage, in: &lineages)
    }

    /// What is around `point` has been looked at.
    mutating func see(_ point: SIMD3<Double>, at time: Double) {
        let cell = Self.cell(point), index = cells.partitioningIndex { $0 >= cell }
        if index < cells.count, cells[index] == cell {
            cellTimes[index] = time
            return
        }
        cells.insert(cell, at: index)
        cellTimes.insert(time, at: index)
        if cells.count > Self.mostCells {
            let oldest = cellTimes.indices.min { cellTimes[$0] < cellTimes[$1] }!
            cells.remove(at: oldest)
            cellTimes.remove(at: oldest)
        }
    }

    mutating func seeWhole(_ world: WorldView, from eye: SIMD3<Double>, at time: Double) {
        sides[Self.side(eye - world.center)] = time
        whole = Whole(time: time, radius: world.radius, mass: world.mass, living: Double(world.living))
    }

    private static func cell(_ point: SIMD3<Double>) -> Int {
        // A body that wanders on for ever comes to the same numbers again after 8000 units. By then what was there is long forgotten.
        let at = (point / cellSize).rounded(.down) + 512
        func part(_ x: Double) -> Int { Int(x - 1024 * (x / 1024).rounded(.down)) & 1023 }
        return (part(at.x) * 1024 + part(at.y)) * 1024 + part(at.z)
    }

    private static func side(_ way: SIMD3<Double>) -> Int {
        (0..<sideCount).max { simd_dot(evenDirection($0, of: sideCount), way) < simd_dot(evenDirection($1, of: sideCount), way) }!
    }

    /// How long ago something around there was looked at, as a share of ten minutes, at most 1.
    func isUnexplored(_ point: SIMD3<Double>, at time: Double) -> Double {
        let cell = Self.cell(point), index = cells.partitioningIndex { $0 >= cell }
        guard index < cells.count, cells[index] == cell else { return 1 }
        return min(max((time - cellTimes[index]) / 600, 0), 1)
    }

    /// The same for the side of the body that is seen from there.
    func isUnseen(side way: SIMD3<Double>, at time: Double) -> Double { min(max((time - sides[Self.side(way)]) / 900, 0), 1) }

    /// The share of the time lately that went to a great limb, and to a lineage.
    func share(ofFamily id: Int) -> Double { Self.share(id, in: families) }
    func share(ofLineage id: Int) -> Double { Self.share(id, in: lineages) }

    /// How much the body has changed since it was last seen as a whole.
    func change(of world: WorldView) -> Double {
        guard let whole else { return 1 }
        func shift(_ now: Double, _ then: Double) -> Double { abs(log(max(now, 1e-6) / max(then, 1e-6))) }
        return 3 * shift(world.radius, whole.radius) + shift(world.mass, whole.mass) + 0.5 * shift(Double(world.living), whole.living)
    }

    mutating func forget(for seconds: Double) {
        let left = pow(0.5, seconds / Self.halfLife)
        for index in families.indices { families[index].seconds *= left }
        for index in lineages.indices { lineages[index].seconds *= left }
    }

    private static func add(_ seconds: Double, to id: Int, in shares: inout [Share]) {
        let index = shares.partitioningIndex { $0.id >= id }
        if index < shares.count, shares[index].id == id {
            shares[index].seconds += seconds
        } else {
            shares.insert(Share(id: id, seconds: seconds), at: index)
        }
        if shares.count > mostShares { shares.remove(at: shares.indices.min { shares[$0].seconds < shares[$1].seconds }!) }
    }

    private static func share(_ id: Int, in shares: [Share]) -> Double {
        let index = shares.partitioningIndex { $0.id >= id }
        guard index < shares.count, shares[index].id == id else { return 0 }
        // In the first minutes little has been seen of anything, which means nothing yet.
        return shares[index].seconds / max(shares.reduce(0) { $0 + $1.seconds }, 240)
    }

    var isSound: Bool {
        let times = -1e12...1e12, sizes = 0...1e9
        func isRising<T: Comparable>(_ list: [T]) -> Bool { zip(list, list.dropFirst()).allSatisfy { $0 < $1 } }
        return cells.count == cellTimes.count && cells.count <= Self.mostCells && isRising(cells) && cellTimes.allSatisfy(times.contains)
            && missed?.count ?? 0 <= 16 && missed?.allSatisfy { (1...1000).contains($0.count) } ?? true
            && sides.count == Self.sideCount && sides.allSatisfy(times.contains)
            && visits.count <= Self.mostVisits && isRising(visits.map(\.key)) && visits.allSatisfy {
                times.contains($0.lastTime) && (1...1_000_000_000).contains($0.count) && simd_length($0.direction) < 1.01 && [$0.distance, $0.size, $0.firstSize].allSatisfy(sizes.contains)
            }
            && [families, lineages].allSatisfy { $0.count <= Self.mostShares && isRising($0.map(\.id)) && $0.allSatisfy { sizes.contains($0.seconds) } }
            && (whole.map { times.contains($0.time) && [$0.radius, $0.mass, $0.living].allSatisfy(sizes.contains) } ?? true)
    }
}

extension Array {
    /// Binary search: the first index at which `predicate` holds, given that it holds for every element after that.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if predicate(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
