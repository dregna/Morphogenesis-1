import Foundation
import MorphoCamera
import MorphoCore
import simd

/// A living organism and the camera that watches it: the loop of step, snapshot, director and frame,
/// here all on one thread and by a clock of its own. An application does the same with its organism on
/// one queue, the making of `WorldView`s on another, and the director and renderer on the third.
final class Journey {
    let organism: Organism
    let director: Director
    let mode: TemporalDirector.Mode
    /// Multiplies the rate of the `TemporalDirector`. Zero is a pause.
    let speed: Double
    private(set) var time = TemporalDirector()
    private(set) var world: WorldView
    private(set) var pose: CameraPose
    /// Seconds watched so far.
    private(set) var elapsed = 0.0
    /// What each part has cost so far, in seconds.
    private(set) var costs = (steps: 0.0, looks: 0.0, worlds: 0.0, updates: 0.0, slowestUpdate: 0.0)
    private(set) var counts = (looks: 0, updates: 0, ticks: 0)
    private let observer = WorldObserver()
    private var pending = 0.0, sinceLook = 0.0

    init(organism: Organism, director: Director, mode: TemporalDirector.Mode, speed: Double) {
        (self.organism, self.director, self.mode, self.speed) = (organism, director, mode, speed)
        world = WorldView(observer.look(at: organism))
        pose = director.update(world: world, dt: 0)
    }

    private func timed<T>(_ part: WritableKeyPath<(steps: Double, looks: Double, worlds: Double, updates: Double, slowestUpdate: Double), Double>, _ work: () -> T) -> T {
        let start = DispatchTime.now().uptimeNanoseconds
        defer { costs[keyPath: part] += Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 }
        return work()
    }

    /// The moment to draw: between the last two steps, since the next one is not known yet.
    var simTime: Double { organism.time - organism.config.timeStep * (1 - min(pending / organism.config.timeStep, 1)) }

    /// Goes on by one frame.
    func advance(by dt: Double) {
        // As many whole steps as are due.
        pending += dt * speed * time.advance(for: director.observation(of: world), mode: mode, dt: dt)
        let ticks = Int(pending / organism.config.timeStep)
        pending -= Double(ticks) * organism.config.timeStep
        counts.ticks += ticks
        timed(\.steps) { organism.advance(ticks: ticks) }
        // A new look now and then.
        sinceLook += dt
        if sinceLook >= WorldObserver.interval, organism.tick != world.tick {
            sinceLook = 0
            counts.looks += 1
            let sample = timed(\.looks) { observer.look(at: organism) }
            world = timed(\.worlds) { WorldView(sample) }
        }
        let before = costs.updates
        pose = timed(\.updates) { director.update(world: world, dt: dt) }
        costs.slowestUpdate = max(costs.slowestUpdate, costs.updates - before)
        counts.updates += 1
        elapsed += dt
    }
}

/// How the camera moved, measured from its poses alone.
struct JourneyStatistics {
    private var last: (position: SIMD3<Double>, forward: SIMD3<Double>, up: SIMD3<Double>, focus: Double)?
    private var lastVelocity: SIMD3<Double>?, lastSpin: SIMD3<Double>?
    private(set) var most = (speed: 0.0, acceleration: 0.0, spin: 0.0, spinUp: 0.0, roll: 0.0, focus: 0.0)
    private(set) var leastClearance = Double.infinity, inside = 0
    private var seconds: [Behaviour: Double] = [:], shots: [Behaviour: Int] = [:]
    private var families: [BranchID: Double] = [:], lineages: [BranchID: Double] = [:], kinds: [RegionKey.Kind: Double] = [:]
    private var scales: [Double] = [], fills: [Double] = [], blocks: [Double] = [], films: [Double] = [], angles: [Double] = [], levelAngles: [Double] = []
    private var empty = 0, full = 0, stays = 0, missed = 0, veiled = 0, longestVeil = 0
    private(set) var sequence: [Behaviour] = []
    /// By the second: the longest without visible movement, and all such seconds.
    private var mark: (pose: CameraPose, seconds: Double)?, still = 0.0, longestStill = 0.0, allStill = 0.0
    /// Seconds with the horizon leaning by more than 15 degrees.
    private var leaning = 0.0, longestLean = 0.0, allLean = 0.0
    /// Pictures with little to see, in a row; how far the body reaches across whole views; and webs.
    private var murky = 0, longestMurk = 0, allMurk = 0, heights: [Double] = [], widths: [Double] = []
    private var webSeconds = 0.0, greatSeconds = 0.0, greatWebs: Set<Int> = [], shownWebs: Set<Int> = []

    mutating func add(_ journey: Journey, dt: Double, sampled: Bool, aspect: Double) {
        let pose = journey.pose, director = journey.director
        if let last {
            let velocity = (pose.position - last.position) / dt, turn = simd_cross(last.forward, pose.forward) / dt
            most.speed = max(most.speed, simd_length(velocity) / pose.focusDistance)
            // The turn about its own axis, by the upright that is carried along.
            let carried = simd_quatd(from: last.forward, to: pose.forward).act(last.up)
            let roll = simd_dot(simd_cross(carried, pose.up), pose.forward) / dt, spin = turn + roll * pose.forward
            most.spin = max(most.spin, simd_length(spin))
            most.roll = max(most.roll, abs(roll))
            most.focus = max(most.focus, abs(log(pose.focusDistance / last.focus)) / dt)
            if let before = lastVelocity { most.acceleration = max(most.acceleration, simd_distance(velocity, before) / dt / pose.focusDistance) }
            if let before = lastSpin { most.spinUp = max(most.spinUp, simd_distance(spin, before) / dt) }
            (lastVelocity, lastSpin) = (velocity, spin)
        }
        last = (pose.position, pose.forward, pose.up, pose.focusDistance)
        seconds[director.behaviour, default: 0] += dt
        // Looking steeply up or down there is no horizon to lean.
        let isLeaning = abs(pose.forward.y) < 0.6 && Self.lean(of: pose) > 15
        leaning = isLeaning ? leaning + dt : 0
        allLean += isLeaning ? dt : 0
        longestLean = max(longestLean, leaning)
        mark = mark.map { ($0.pose, $0.seconds + dt) } ?? (pose, 0)
        if let old = mark, old.seconds > 1 - 1e-6 {
            // What moves is seen by its shift against what lies behind it, or by the turning of all.
            let shift = simd_distance(old.pose.position, pose.position) / pose.focusDistance, turn = acos(min(simd_dot(old.pose.forward, pose.forward), 1))
            still = max(shift, turn) / old.seconds < 0.006 ? still + old.seconds : 0
            allStill += still > 0 ? old.seconds : 0
            longestStill = max(longestStill, still)
            mark = (pose, 0)
        }
        if let target = director.target, target.kind == .web, director.isStaying || director.observation(of: journey.world).scale < 1.2 {
            webSeconds += dt
            if journey.world.greatWebs.contains(target.id) {
                greatSeconds += dt
                if director.isStaying { shownWebs.insert(target.id) }
            }
        }
        if let target = director.target, let region = journey.world.region(target) {
            kinds[target.kind, default: 0] += dt
            if target.kind != .body {
                families[region.family, default: 0] += dt
                lineages[region.lineage, default: 0] += dt
            }
        }
        guard sampled else { return }
        // To what is drawn: a limb that withers stands there with the girth it had.
        let nearest = journey.world.distance(to: pose.position, within: 5) ?? 5
        leastClearance = min(leastClearance, nearest / pose.focusDistance)
        if nearest < 0 { inside += 1 }
        let picture = journey.world.composition(of: pose, aspect: aspect)
        scales.append(pose.focusDistance / journey.world.radius)
        fills.append(picture.filled)
        blocks.append(picture.blocked)
        films.append(picture.film)
        angles.append(Self.lean(of: pose))
        if abs(pose.forward.y) < 0.6 { levelAngles.append(angles.last!) }
        if director.isStaying, let target = director.target, target.kind != .body, let region = journey.world.region(target) {
            stays += 1
            // The end of a limb, or the middle of anything else.
            let end = target.kind == .tip ? journey.organism.branches.first { $0.id == target.id }.flatMap { journey.organism.outline(of: $0).last } : nil
            let way = (end.map { SIMD3(Double($0.x), Double($0.y), Double($0.z)) } ?? region.center) - pose.position, ahead = simd_dot(way, pose.forward), half = tan(pose.fovY / 2) * ahead
            if ahead <= 0 || abs(simd_dot(way, pose.up)) > half || abs(simd_dot(way, simd_cross(pose.forward, pose.up))) > half * aspect { missed += 1 }
        }
        greatWebs.formUnion(journey.world.greatWebs)
        murky = picture.clear < 0.08 ? murky + 1 : 0
        allMurk += murky > 0 ? 1 : 0
        longestMurk = max(longestMurk, murky)
        if director.isStaying, director.target?.kind == .body {
            let extent = journey.world.extent(in: pose, aspect: aspect)
            heights.append(extent.height)
            widths.append(extent.width)
        }
        veiled = picture.blocked > 0.4 ? veiled + 1 : 0
        longestVeil = max(longestVeil, veiled)
        if picture.filled < 0.03 { empty += 1 }
        if picture.filled > 0.97 { full += 1 }
    }

    /// Degrees by which the picture is turned about the direction of the gaze from where up is up.
    private static func lean(of pose: CameraPose) -> Double {
        abs(asin(min(max(simd_normalize(simd_cross(pose.forward, pose.up)).y / max(1 - pose.forward.y * pose.forward.y, 1e-9).squareRoot(), -1), 1))) * 180 / .pi
    }

    mutating func began(_ behaviour: Behaviour) {
        shots[behaviour, default: 0] += 1
        sequence.append(behaviour)
    }

    var text: String {
        func share(_ values: [Double], _ q: Double) -> Double { values.isEmpty ? 0 : values.sorted()[min(Int(q * Double(values.count)), values.count - 1)] }
        func spread(_ name: String, _ values: [Double]) -> String {
            name + String(format: " least %.3f, tenth %.3f, middle %.3f, ninetieth %.3f, most %.3f", share(values, 0), share(values, 0.1), share(values, 0.5), share(values, 0.9), share(values, 1))
        }
        func top(_ shares: [BranchID: Double]) -> String {
            let sum = max(shares.values.reduce(0, +), 1e-9), sorted = shares.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            return "\(shares.count), most time: " + sorted.prefix(5).map { String(format: "%d %.0f%%", $0.key, 100 * $0.value / sum) }.joined(separator: ", ")
        }
        let whole = max(seconds.values.reduce(0, +), 1e-9)
        return """
            limits, in shares of the distance in focus per second: speed \(String(format: "%.3f", most.speed)), acceleration \(String(format: "%.3f", most.acceleration)), focus \(String(format: "%.3f", most.focus))
              in radians: turn \(String(format: "%.3f", most.spin)), its acceleration \(String(format: "%.3f", most.spinUp)), roll \(String(format: "%.3f", most.roll))
            clearance: least \(String(format: "%.3f", leastClearance)) of the distance in focus, \(inside) samples inside tissue
            behaviours: \(Behaviour.allCases.map { String(format: "%@ %d× %.0f%%", $0.rawValue, shots[$0] ?? 0, 100 * (seconds[$0] ?? 0) / whole) }.joined(separator: ", "))
            subjects: \(RegionKey.Kind.allCases.map { String(format: "\($0) %.0f%%", 100 * (kinds[$0] ?? 0) / whole) }.joined(separator: ", "))
            \(spread("distance / radius of the body:", scales))
            \(spread("share of the picture filled:", fills)); \(empty) of \(fills.count) nearly empty, \(full) quite full
            \(spread("blocked by what is near:", blocks))
              more than four tenths of it at most \(longestVeil) samples on end; subject out of the picture in \(missed) of \(stays) samples of stays
            \(spread("seen through film:", films))
            standstill: at most \(String(format: "%.0f", longestStill)) s on end, \(String(format: "%.0f", allStill)) s in all
            little to see: at most \(longestMurk) samples on end, \(allMurk) in all
            \(spread("whole views, share of the height:", heights))
            \(spread("whole views, share of the width:", widths))
            webs: \(String(format: "%.1f%% of the time, great ones %.1f%%", 100 * webSeconds / whole, 100 * greatSeconds / whole)); of \(greatWebs.count) great ones \(shownWebs.count) shown
            \(spread("lean of the horizon in degrees:", angles))
            \(spread("the same where it looks less than 37 degrees up or down:", levelAngles))
              there more than 15 degrees: at most \(String(format: "%.1f", longestLean)) s on end, \(String(format: "%.1f", allLean)) s in all
            great limbs \(top(families))
            lineages \(top(lineages))
            """
    }
}
