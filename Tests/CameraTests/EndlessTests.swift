import Foundation
import TestLives
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

/// The camera in a life without a centre, whose lead passes on while it watches and whose oldest part withers away behind it.
@Suite struct EndlessTests {
    private struct Passage: Sendable {
        var frames: [Frame] = [], nearest: [Double] = [], light: [SIMD3<Double>] = []
        /// When the lead passed on, and when the camera was there, in seconds of watching; and how often the founder had gone by the end.
        var passings: [Double] = [], shown: [Double] = [], reasons: [String] = []
        var heads = 0, drawn = 0.0, tissue = 0.0
        var pierced = 0
    }

    /// Watched as in the application, at two simulated seconds in each one, from before the first passing until some time after the second.
    private static let passage = Task.detached { () -> Passage in
        // The same life lived before tells when that is.
        let twin = Organism(seed: 3, config: .hastyEndless)
        while !twin.events.recent.contains(where: { $0.kind == .passing }), twin.tick < 25_000 { twin.advance(ticks: 100) }
        let organism = Organism(seed: 3, config: .hastyEndless), observer = WorldObserver(), director = Director(seed: 5), dt = 1.0 / 30
        organism.advance(ticks: twin.tick - 800)
        var world = WorldView(observer.look(at: organism)), result = Passage(), known = Set(organism.events.recent.filter { $0.kind == .passing }.map(\.id)), last: CameraPose?
        for index in 0..<800 * 30 {
            if result.passings.count >= 2, Double(index) * dt > result.passings[1] + 180 { break }
            if index % 45 == 44 {
                organism.advance(ticks: 30)
                world = WorldView(observer.look(at: organism))
                result.heads = max(result.heads, organism.branches.filter { $0.parent == nil }.count)
                for event in organism.events.recent where event.kind == .passing && known.insert(event.id).inserted { result.passings.append(Double(index) * dt) }
            }
            let pose = director.update(world: world, dt: dt), region = director.target.flatMap { world.region($0) }
            if director.isStaying, region?.isPassing == true { result.shown.append(Double(index) * dt); result.reasons.append(director.selectionReason) }
            result.frames.append(Frame(pose: pose, behaviour: director.behaviour, movement: director.movement, target: director.target, family: region?.family, bodyRadius: world.radius, dt: dt))
            result.nearest.append(world.distance(to: pose.position, within: 3) ?? 3)
            result.light.append(director.light)
            if let last {
                let way = pose.position - last.position, length = simd_length(way)
                if length > 0 { let hits = world.tree.cast(from: last.position, along: way / length, within: length); if hits.limb != nil || hits.sheet != nil { result.pierced += 1 } }
            }
            last = pose
        }
        return result
    }

    /// SPEC §22 over two passings: no jerk, no contact, and never still.
    @Test func theLeadPassesOnWithoutAJerk() async {
        let passage = await Self.passage.value, motion = Motion(passage.frames.map { ($0.pose, $0.dt) })
        #expect(passage.passings.count >= 2)
        #expect(motion.speed <= 1.001 * CameraBody.Limits.speed && motion.acceleration <= 1.001 * CameraBody.Limits.acceleration)
        #expect(motion.spin <= 1.001 * CameraBody.Limits.spin && motion.spinUp <= 1.001 * CameraBody.Limits.spinUp)
        #expect(motion.roll <= 1.001 * CameraBody.Limits.roll && motion.focus <= 1.001 * CameraBody.Limits.focus)
        #expect(passage.nearest.min()! > 0 && passage.pierced == 0)
        #expect(longestStandstill(passage.frames.map { ($0.pose, $0.dt) }) < 6)
    }

    /// It is an event worth a journey: the camera goes there each time while it is news.
    @Test func aPassingIsWatched() async {
        let passage = await Self.passage.value
        #expect(passage.passings.count >= 2)
        for time in passage.passings.prefix(2) {
            let arrival = passage.shown.first { $0 > time }
            #expect(arrival != nil && arrival! - time < 180, "passed at \(time), seen at \(arrival ?? -1)")
        }
        #expect(passage.reasons.allSatisfy { $0.contains("the lead has passed on") })
    }

    /// What has withered away is no part of the body: neither does it make it larger, nor does the camera keep clear of it.
    @Test func whatHasWitheredIsNotThere() {
        let organism = Organism(seed: 1, config: .hastyEndless)
        organism.advance(ticks: 14_000)
        let root = organism.branches[0]
        while root.isLiving || root.tissueRadius(at: 0.9 * root.length) > 0 || organism.witheringFront(on: root) < 10, organism.tick < 25_000 { organism.advance(ticks: 50) }
        let front = organism.witheringFront(on: root)
        #expect(root.parent == nil && front > 10 && organism.branches[0] === root)
        let sample = WorldObserver().look(at: organism), world = WorldView(sample), limb = sample.limbs.first { $0.id == root.id }!
        #expect(limb.gone > front - 1.01 * 10 * root.nodeSpacing && limb.gone <= front && limb.gone + limb.length <= root.length)
        #expect(limb.points.dropFirst().allSatisfy { sample.points[$0].w > 0 })
        // Neither before the front nor where the end has decayed.
        for s in [0.3 * front, 0.9 * root.length] {
            let bare = root.sample(at: s).position
            #expect(root.tissueRadius(at: s) == 0 && (world.distance(to: bare, within: 1) ?? 1) > (organism.nearestSurface(to: bare, within: 1)?.distance ?? 1) - 0.2)
        }
        // Joints lie where they lay.
        for region in world.regions where region.key.kind == .joint {
            let child = organism.branch(id: region.key.id)!, mother = organism.branch(id: child.parent!)!
            #expect(simd_distance(region.center, mother.sample(at: child.attachS).position) < region.radius + 2)
        }
    }

    /// What has sunk into the dark is not looked at, and does not make the body larger; but the camera keeps clear of it.
    @Test func whatIsDarkIsNotLookedAt() throws {
        let organism = Organism(seed: 7, config: .endless)
        organism.advance(ticks: 33_000)
        let sample = WorldObserver().look(at: organism), world = WorldView(sample), dark = organism.branches.filter { $0.dusk > 0.6 && $0.length > 5 }
        #expect(dark.count > 10 && sample.pointsInTheLight.count < sample.points.count && sample.pointsInTheLight.count > sample.points.count / 2)
        for limb in dark {
            let middle = limb.sample(at: limb.length / 2).position
            #expect(!world.regions.contains { $0.key.kind != .body && $0.limb == limb.id })
            #expect(try #require(world.distance(to: middle, within: 1)) < 0)
        }
        let all = WorldView(of: organism).hull.map { simd_distance($0, world.center) }.max()!
        #expect(all <= world.radius + 1e-6)
        let founder = organism.root, night = try #require(organism.nightfall(on: founder))
        for region in world.regions where region.limb == founder.id && region.key.kind == .skin {
            let near = stride(from: 0, to: founder.length, by: 0.5).min { simd_distance(founder.sample(at: $0).position, region.center) < simd_distance(founder.sample(at: $1).position, region.center) }!
            #expect(near > night + 0.4 * Branch.duskReach)
        }
    }

    /// Great limbs and what is rare count from the nearest leading axis. By generations all would be small and of one family after some passings.
    @Test func familiesCountFromTheLeadingAxes() {
        let organism = Organism(seed: 1, config: .hastyEndless)
        organism.advance(ticks: 26_000)
        let world = WorldView(of: organism), great = world.regions.filter { $0.key.kind == .limb }
        #expect(organism.root.generation > 0)
        #expect(Set(great.map(\.family)).count > 8)
        #expect(great.filter { $0.rarity > 0.3 }.count > 3)
        for region in world.regions where region.key.kind != .body { #expect(organism.branch(id: region.family) != nil) }
        #expect(world.founders >= 1 && world.region(.body)!.limb == organism.root.id)

        // In a life with one trunk it is as it was: by the second generation.
        let old = Organism(seed: 4, config: .standard)
        old.advance(ticks: 5000)
        for region in WorldView(of: old).regions {
            var limb = old.branch(id: region.limb)!
            while limb.generation > 2 { limb = old.branch(id: limb.parent!)! }
            #expect(region.family == limb.id)
        }
    }

    /// Wherever it wanders, places have numbers of their own.
    @Test func placesFarOffAreToldApart() {
        var memory = CameraMemory()
        memory.see(SIMD3(9000, 0, 0), at: 5)
        #expect(memory.isUnexplored(SIMD3(9001, 1, 1), at: 5) == 0 && memory.isUnexplored(SIMD3(9100, 0, 0), at: 5) == 1 && memory.isSound)
        memory.see(SIMD3(-9000, 70_000, 3), at: 6)
        #expect(memory.isUnexplored(SIMD3(-9000, 70_000, 3), at: 6) == 0 && memory.isSound)
    }

    /// Down the middle of a limb that winds about itself.
    @Test func itFindsTheInsideOfACoil() throws {
        let turns = (0...80).map { step -> SIMD4<Float> in
            let angle = Float(step) * 0.2
            return SIMD4(3 * cos(angle), 3 * sin(angle), 0.35 * angle, 0.4)
        }
        func limb(_ id: Int, _ range: Range<Int>, _ length: Double) -> WorldSample.Limb {
            .init(id: id, parent: nil, lineage: 0, generation: 0, scale: 0.6, radius: 0.4, length: length, velocity: 0, glow: 1, vigor: 1, porosity: 0, bornAt: 0, attachS: 0,
                  isLiving: true, isDormant: false, isRegeneration: false, isEngulfed: false, childCount: 0, tipDirection: .zero, points: range)
        }
        let straight = (0...20).map { SIMD4<Float>(-20 + Float($0) * 2, 12, 0, 0.4) }
        let world = WorldView(WorldSample(tick: 1, time: 1, revision: 1, limbs: [limb(0, 0..<81, 48), limb(1, 81..<102, 40)], points: turns + straight, sheets: [], events: []))
        let coils = world.regions.filter { $0.key.kind == .coil }, coil = try #require(coils.first)
        #expect(coils.count == 1 && coil.limb == 0 && abs(coil.normal!.z) > 0.95 && hypot(coil.center.x, coil.center.y) < 0.8)
    }
}
