import Foundation
import simd
@testable import MorphoCamera
@testable import MorphoCore

/// What the camera did in one frame, and what was known of the organism then.
struct Frame {
    let pose: CameraPose
    let behaviour: Behaviour, movement: Behaviour
    let target: RegionKey?
    let family: BranchID?
    let bodyRadius: Double
    let dt: Double
}

/// The movement of a camera, measured from outside: from differences between its poses.
struct Motion {
    /// The greatest found: shares of the distance in focus per second, and radians per second.
    var speed = 0.0, acceleration = 0.0, spin = 0.0, spinUp = 0.0, roll = 0.0, focus = 0.0, light = 0.0

    init(_ frames: [(pose: CameraPose, dt: Double)]) {
        var velocity: SIMD3<Double>?, turning: SIMD3<Double>?, last = 0.0
        for (before, now) in zip(frames, frames.dropFirst()) {
            // Mean velocities belong to the middles of their frames.
            let dt = now.dt, between = (dt + last) / 2, scale = min(before.pose.focusDistance, now.pose.focusDistance)
            let v = (now.pose.position - before.pose.position) / dt
            let a = simd_quatd(from: before.pose.forward, to: now.pose.forward), carried = a.act(before.pose.up)
            let level = now.pose.up - simd_dot(now.pose.up, now.pose.forward) * now.pose.forward
            let lean = atan2(simd_dot(simd_cross(carried, level), now.pose.forward), simd_dot(carried, level)) / dt
            let turn = a.angle > 1e-12 ? a.axis * a.angle / dt : .zero, w = turn + lean * now.pose.forward
            speed = max(speed, simd_length(v) / scale)
            spin = max(spin, simd_length(w))
            roll = max(roll, abs(lean))
            focus = max(focus, abs(log(now.pose.focusDistance / before.pose.focusDistance)) / dt)
            if let velocity { acceleration = max(acceleration, simd_distance(v, velocity) / between / scale) }
            if let turning { spinUp = max(spinUp, simd_distance(w, turning) / between) }
            (velocity, turning, last) = (v, w, dt)
        }
    }
}

/// A living organism that several tests look at, and that none may change.
/// It lives by the rules of the first lives, as saved ones still do: some journeys were chosen for what they meet in it.
let grown = Task.detached(priority: .high) { fastLife(SimConfig()) }
/// The same by the rules that lives are born with now. What holds for every journey is asked of both.
let grownNow = Task.detached(priority: .high) { fastLife(.standard) }

/// A life in fast motion: every world is some seconds older than the one before.
private func fastLife(_ config: SimConfig) -> [WorldView] {
    let organism = Organism(seed: 4, config: config), observer = WorldObserver()
    organism.advance(ticks: 3000)
    var worlds: [WorldView] = []
    for _ in 0..<60 {
        organism.advance(ticks: 40)
        worlds.append(WorldView(observer.look(at: organism)))
    }
    return worlds
}

/// A world of one limb that lies along x and ends there.
func straightLimb(to tip: Double) -> WorldView {
    let limb = WorldSample.Limb(id: 0, parent: nil, lineage: 0, generation: 0, scale: 1, radius: 0.3, length: 20 + tip, velocity: 0.3, glow: 1, vigor: 1,
                                porosity: 0, bornAt: 0, attachS: 0, isLiving: true, isDormant: false, isRegeneration: false, isEngulfed: false, childCount: 0,
                                tipDirection: SIMD3(1, 0, 0), points: 0..<2)
    return WorldView(WorldSample(tick: Int(tip * 100), time: tip, revision: 1, limbs: [limb], points: [SIMD4(-20, 0, 0, 0.3), SIMD4(Float(tip), 0, 0, 0.3)], sheets: [], events: []))
}

/// Some limbs, each from one point to another, with a radius of 0.3.
/// `webs` are given by the two limbs that bear them and four corners: two along the one, two along the other.
func limbs(_ ends: [(SIMD3<Double>, SIMD3<Double>)], webs: [(BranchID, BranchID, [SIMD3<Float>])] = [], tick: Int = 1, areLiving: Bool = true) -> WorldView {
    let limbs = ends.enumerated().map { index, end in
        WorldSample.Limb(id: index, parent: nil, lineage: index, generation: 0, scale: 1, radius: 0.3, length: simd_distance(end.0, end.1), velocity: 0, glow: 1, vigor: 1,
                         porosity: 0, bornAt: 0, attachS: 0, isLiving: areLiving, isDormant: false, isRegeneration: false, isEngulfed: false, childCount: 0,
                         tipDirection: simd_normalize(end.1 - end.0), points: 2 * index..<2 * index + 2)
    }
    let sheets = webs.enumerated().map { index, web in
        let (columns, rows, c) = (WorldSample.Sheet.columns, WorldSample.Sheet.rows, web.2)
        let grid = (0...rows).flatMap { row in
            (0...columns).map { column -> SIMD3<Float> in
                let along = Float(column) / Float(columns), a = c[0] + along * (c[1] - c[0]), b = c[2] + along * (c[3] - c[2])
                return a + Float(row) / Float(rows) * (b - a)
            }
        }
        return WorldSample.Sheet(isFan: false, id: index, limbs: (web.0, web.1), size: 1, vitality: 1, perforation: 0, tear: 0, age: 900, thickness: 0.02, isYoung: false, grid: grid)
    }
    return WorldView(WorldSample(tick: tick, time: Double(tick), revision: tick, limbs: limbs, points: ends.flatMap { [SIMD4(SIMD3<Float>($0.0), 0.3), SIMD4(SIMD3<Float>($0.1), 0.3)] }, sheets: sheets, events: []))
}

/// The longest time in seconds for which nothing could be seen to move. By the second: neither has the camera gone on by
/// as much as a hundred and fiftieth of the distance in focus, nor turned by such an angle.
func longestStandstill(_ frames: [(pose: CameraPose, dt: Double)]) -> Double {
    var mark = frames[0].pose, seconds = 0.0, still = 0.0, longest = 0.0
    for frame in frames.dropFirst() {
        seconds += frame.dt
        guard seconds > 1 - 1e-6 else { continue }
        let shift = simd_distance(mark.position, frame.pose.position) / frame.pose.focusDistance, turn = acos(min(simd_dot(mark.forward, frame.pose.forward), 1))
        still = max(shift, turn) / seconds < 0.006 ? still + seconds : 0
        longest = max(longest, still)
        (mark, seconds) = (frame.pose, 0)
    }
    return longest
}

/// How long in seconds the picture has leaned by more than 15 degrees on end, while it looks
/// less than 37 degrees up or down, where one sees what is upright. From the poses alone.
func longestLean(_ frames: [(pose: CameraPose, dt: Double)]) -> Double {
    var seconds = 0.0, longest = 0.0
    for (pose, dt) in frames {
        let right = simd_normalize(simd_cross(pose.forward, pose.up)), level = max(1 - pose.forward.y * pose.forward.y, 1e-9).squareRoot()
        let lean = abs(asin(min(max(right.y / level, -1), 1)))
        seconds = abs(pose.forward.y) < 0.6 && lean > 15 * .pi / 180 ? seconds + dt : 0
        longest = max(longest, seconds)
    }
    return longest
}
