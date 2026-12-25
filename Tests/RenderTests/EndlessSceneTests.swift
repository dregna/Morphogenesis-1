import Metal
import MorphoCamera
import TestLives
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

extension RenderTests {
    /// While the lead passes on several times, heirs lose the limb on which they stood, and that one goes. What is drawn step by step is what a
    /// new start would draw, and goes over evenly.
    @Test(.enabled(if: hasGPU, noGPU)) func aSceneOutlivesTheLimbsItBeganWith() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 1100, config: .hastyEndless), builder = SceneBuilder()
        builder.renewal = .max
        try renderer.apply(builder.delta(from: organism))
        var alone: Set<BranchID> = [0], releases = 0, lastCheck = 0.0, steps = [16, 7, 40, 3, 90]
        var girths: [BranchID: [Float]] = [:]
        while organism.time < 2700 {
            let before = organism.time
            // Closely where an heir is about to be left alone.
            let isNear = organism.branches.contains { $0.isStandingAloneSoon }
            organism.advance(ticks: isNear ? 4 : steps[0])
            steps.append(steps.removeFirst())
            let delta = builder.delta(from: organism)
            #expect(delta.base != nil)
            try renderer.apply(delta)

            let now = Set(organism.branches.filter { $0.parent == nil }.map(\.id)), fresh = now.subtracting(alone)
            alone.formUnion(now)
            for id in fresh {
                releases += 1
                let limb = try #require(renderer.store.limb(id))
                #expect(limb.record.host == LimbRecord.noLimb && builder.forms[id]!.mother == nil)
                // Its joint was a thread by then, so nothing is seen of its going.
                #expect(limb.record.rootBefore.width < 0.15, "a collar of \(limb.record.rootBefore.width) leaps away")
                // Nor does the light in the body go out while crests find their new way.
                for ticks in stride(from: 0.0, through: 30, by: 5) {
                    let frame = renderer.view(nearPose, simTime: organism.time + ticks * organism.config.timeStep, x: 0, y: 0, width: 64, height: 64).0
                    let flows = renderer.store.flows(at: frame)
                    // Single limbs may find another host at the same time, and those do.
                    let dark = renderer.store.limbs.filter { flows[$0.index].fade < 0.9 }.count
                    #expect(flows[renderer.store.limb(id)!.index].fade > 0.999 && dark * 20 < renderer.store.limbs.count, "\(dark) dark after \(ticks) ticks")
                }
            }
            // No tissue leaps: from one update to the next, none that is there loses more than a little of its girth.
            for form in builder.forms.values {
                let present = form.girths.map(\.now), step = Float(organism.time - before)
                if isNear, let old = girths[form.id] {
                    let most = zip(old, present).reduce(Float(0)) { max($0, $1.0 - $1.1) }
                    #expect(most < 0.35 + 0.1 * step, "limb \(form.id) loses \(most) at \(organism.time)")
                }
                girths[form.id] = present
            }
            guard !fresh.isEmpty || organism.time > lastCheck + 250 else { continue }
            lastCheck = organism.time
            // The organism looks only from time to time what it has to report. In such haste much has gone on since: it looks once more.
            organism.report()
            try renderer.apply(builder.delta(from: organism))
            let other = try Renderer(device: renderer.device)
            try other.apply(SceneBuilder().delta(from: organism))
            var a = renderer.store.settled(on: renderer.queue), b = other.store.settled(on: other.queue)
            // A limb remembers how far a fan reached down it that it had, or is to have. While it has none that means nothing.
            for (id, limb) in a where limb.record.life.ending == 0 { a[id]!.record.endLength = 0 }
            for (id, limb) in b where limb.record.life.ending == 0 { b[id]!.record.endLength = 0 }
            #expect(a.count == organism.branches.count && b.count == a.count)
            let different = b.keys.sorted().filter { id in a[id]?.agrees(with: b[id]!) != true }
            #expect(different.isEmpty, "\(different.count) limbs differ at \(organism.time) s, first \(different.prefix(5))")
        }
        #expect(releases >= 2)
        #expect(organism.branch(id: 0) == nil)
    }

    /// What is drawn of an end that withers: a stout wall, unevenly broken off, and hollow; not a horn, and not a clean cut.
    @Test(.enabled(if: hasGPU, noGPU)) func theWitheredEndIsAHollowStump() throws {
        let reader = try SkinReader(device: #require(MTLCreateSystemDefaultDevice())), renderer = reader.renderer
        renderer.profile = .interactive
        var seen = 0
        for seed in [UInt64](1...3) {
            let organism = grown(seed: seed, to: 1100, config: .hastyEndless)
            while organism.time < 2600 {
                organism.advance(ticks: 600)
                for limb in organism.branches where limb.parent == nil {
                    let front = organism.witheringFront(on: limb)
                    // The last of a limb, and the horn of a seed, are thin in themselves.
                    guard front > (limb.forebear == nil ? 30 : 3), min(limb.length, limb.stump ?? .infinity) - front > 35 else { continue }
                    try renderer.apply(SceneBuilder().delta(from: organism))
                    let there = limb.sample(at: front + 5), aside = there.frame.normal
                    let pose = CameraPose(position: there.position + 40 * aside, forward: -aside, up: there.frame.tangent, fovY: 0.6, focusDistance: 40, aperture: 0)
                    let frame = renderer.view(pose, simTime: organism.time, x: 0, y: 0, width: 1920, height: 1080).0
                    let stored = try #require(renderer.store.limb(limb.id)), spacing = limb.nodeSpacing
                    let piece = SurfacePiece(limb: UInt32(stored.index), kind: SurfacePiece.tube, from: Float(max(front - 2, 0) / spacing), to: Float((front + 34) / spacing))
                    let skin = try reader.read([(stored, piece)], level: 7, rows: 180, frame: frame)[0]
                    let course = stride(from: max(front - 2, 0), through: front + 40, by: 0.2).map { (s: $0, place: limb.sample(at: $0).position) }
                    /// Along the limb, and how far out as a share of its full girth there.
                    func place(_ vertex: SkinReader.Vertex) -> (s: Double, out: Double) {
                        let point = SIMD3<Double>(vertex.place) + pose.position, near = course.min { simd_distance_squared($0.place, point) < simd_distance_squared($1.place, point) }!
                        return (near.s, simd_distance(near.place, point) / limb.soundRadius(at: near.s))
                    }
                    var rims: [(s: Double, out: Double)] = [], hollow = 0
                    for column in stride(from: 0, to: skin.columns, by: 4) {
                        let places = (0...skin.rows).map { place(skin[$0, column]) }, rim = places.filter { $0.out > 0.08 }.min { $0.s < $1.s }!
                        rims.append(rim)
                        // Inside of it there is more of the wall, that goes in toward the middle.
                        if places.contains(where: { $0.s > rim.s + 1 && $0.out < 0.4 * rim.out }) { hollow += 1 }
                    }
                    seen += 1
                    let outs = rims.map(\.out), ends = rims.map(\.s)
                    let girth: Double = outs.reduce(0, +) / Double(outs.count), depth: Double = ends.max()! - ends.min()!
                    #expect(girth > 0.55, "seed \(seed) at \(organism.time) s ends in \(girth) of its girth")
                    #expect(depth > 1.5, "seed \(seed) at \(organism.time) s is cut off within \(depth)")
                    #expect(2 * hollow > rims.count, "seed \(seed) at \(organism.time) s is hollow in \(hollow) of \(rims.count)")
                }
            }
        }
        #expect(seen >= 5, "\(seen)")
    }

    /// The withered end is broken off where nothing needs its skin, and that comes and goes gradually.
    @Test func theEndHasRoomToBreak() {
        func room(_ front: Double, _ joints: (at: Double, decay: Double)...) -> SIMD8<Float> {
            EndRoom(front: front, radius: 100, joints: joints.map { .init(at: $0.at, angle: .pi / 2, decay: $0.decay) }).values
        }
        let most = Float(EndRoom.deepest)
        #expect(room(40) == SIMD8(repeating: most))
        // Under a joint the skin stays, and on the other side it need not.
        #expect(room(40, (60, 0))[2] == 10 && room(40, (60, 0))[6] == most && room(40, (44, 0))[2] == 2)
        #expect(room(40, (60, 1)) == SIMD8(repeating: most))
        // Over what stood there once the front has gone long ago.
        #expect(room(40, (10, 0)) == SIMD8(repeating: most))
        #expect(room(40, (10, 0), (48, 0))[2] == 4)
        let passing = stride(from: 30.0, through: 90, by: 0.1).map { room($0, (at: 60, decay: 0)) }
        #expect(passing.map { $0[2] }.min()! < 0.1)
        #expect(zip(passing, passing.dropFirst()).allSatisfy { simd_reduce_max(simd_abs($0 - $1)) < 0.11 })
        // A thin limb has a short break.
        #expect(EndRoom(front: 40, radius: 1, joints: []).values.max() < 3)
    }

    /// The end that withers is told apart by place, and only in lives that have one.
    @Test func witheringIsKnownByPlace() {
        let old = grown(seed: 1, to: 300)
        #expect(old.branches.allSatisfy { old.witheringFront(on: $0) == -Branch.witheringReach })
        let young = grown(seed: 1, to: 300, config: .hastyEndless)
        #expect(young.branches.allSatisfy { young.witheringFront(on: $0) == -Branch.witheringReach })

        let organism = grown(seed: 1, to: 1300, config: .hastyEndless)
        while organism.branches[0].rear <= 0, organism.time < 2500 { organism.advance(ticks: 100) }
        organism.advance(ticks: 500)
        #expect(organism.branches[0].rear > 0)
        // Until limbs stand there: at a break they are few.
        var near = 0
        while near < 3, organism.time < 3000 {
            organism.advance(ticks: 50)
            for branch in organism.branches {
                let front = organism.witheringFront(on: branch)
                guard let mother = branch.mother, front > -Branch.witheringReach, front < branch.length, mother.rear > 8 || organism.branches[0].forebear != nil else { continue }
                near += 1
                // One front for all that stands there.
                #expect(abs(front + branch.attachS - mother.rear) < 1e-9)
            }
        }
        #expect(near > 0)
    }
}

private extension Branch {
    /// The front of withering is within a length of the joint of the heir that has taken over.
    var isStandingAloneSoon: Bool { stump.map { rear < $0 + 1 && rear > $0 - 4 } ?? false }
}
