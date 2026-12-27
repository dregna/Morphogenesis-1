import Metal
import MorphoCamera
import TestLives
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

extension RenderTests {
    /// The limits that come with withering hold there too, though no front of it is ever seen.
    @Test func livesWithADuskSayThatTheyWither() {
        for (config, hasDusk) in [(SimConfig.endless, true), (.brokenEndless, false), (.standard, false)] {
            #expect(SceneBuilder().delta(from: Organism(seed: 1, config: config)).hasDusk == hasDusk)
        }
    }

    /// What is in the picture stays in it, however long ago it has given way. Once it was out of the picture it is gone, with all that stands on it, and does
    /// not come back; and what is left hangs together.
    @Test(.enabled(if: hasGPU, noGPU)) func nothingGoesWhileItIsSeen() throws {
        let organism = grown(seed: 7, to: 2600, config: .endless), renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), builder = SceneBuilder()
        (renderer.profile.width, renderer.profile.height) = (320, 180)
        func going() -> Branch? { organism.branches.filter { $0.dusk > 0 && $0.dusk < 0.2 && $0.length > 12 && !$0.isHeirOfItsMother && $0.mother != nil }.max { $0.radius < $1.radius } }
        while going() == nil, organism.time < 5000 { organism.advance(ticks: 16) }
        let limb = try #require(going()), place = limb.sample(at: 0.5 * limb.length).position
        func look(_ way: SIMD3<Double>, from distance: Double) throws -> [UInt8] {
            try renderer.apply(builder.delta(from: organism))
            let up = simd_normalize(simd_cross(way, SIMD3(0.31, 0.77, -0.56)))
            let pose = CameraPose(position: place - distance * way, forward: way, up: up, fovY: 0.7, focusDistance: distance, aperture: 0)
            return [UInt8](try Offscreen.render(renderer, pose: pose, light: noon, simTime: organism.time).dataProvider!.data! as Data)
        }
        func differ(_ a: [UInt8], _ b: [UInt8]) -> Int { stride(from: 1, to: a.count, by: 4).count { abs(Int(a[$0]) - Int(b[$0])) > 40 } }
        let way = SIMD3<Double>(0, 0, 1)
        /// Those that are left out though a part of their axis lies in the picture.
        func missing() -> [BranchID] {
            let up = simd_normalize(simd_cross(way, SIMD3(0.31, 0.77, -0.56))), right = simd_cross(way, up), high = tan(0.35)
            return organism.branches.filter { branch in
                !renderer.shows(branch.id) && stride(from: 0, through: branch.length, by: 0.25).contains {
                    let from = branch.sample(at: $0).position - (place - 30 * way), depth = simd_dot(from, way)
                    return depth > 0.1 && abs(simd_dot(from, up)) < high * depth && abs(simd_dot(from, right)) < high * 16 / 9 * depth
                }
            }.map(\.id)
        }
        var last = try look(way, from: 30)
        // What was half forgotten before anyone looked is not shown at all.
        let before = Set(missing())
        #expect(before.allSatisfy { organism.branch(id: $0)!.dusk > 0.5 })
        while limb.dusk < 0.85 {
            organism.advance(ticks: 100)
            last = try look(way, from: 30)
            #expect(renderer.shows(limb.id) && before.isSuperset(of: missing()))
        }
        #expect(renderer.waitingLimbs > 0)

        // The other way: all behind the eye is let go.
        _ = try look(-way, from: -60)
        #expect(!renderer.shows(limb.id))
        for branch in organism.branches where !renderer.shows(branch.id) {
            #expect(branch.dusk > 0)
            for id in branch.children where !organism.branch(id: id)!.isHeirOfItsMother && organism.branch(id: id)!.length > 0.1 { #expect(!renderer.shows(id)) }
        }
        let without = try look(way, from: 30)
        #expect(!renderer.shows(limb.id) && differ(without, last) > 500)

        // Its shadow goes little by little, and no other's.
        #expect(renderer.departed.shade(limb: try #require(renderer.store.limb(limb.id)).index) == 1)
        organism.advance(ticks: 450)
        _ = try look(way, from: 30)
        #expect(abs(renderer.departed.shade(limb: try #require(renderer.store.limb(limb.id)).index) - 0.5) < 0.01)

        // A new start of the scene knows it still, and another life does not, though its limbs have the same numbers.
        builder.startOver()
        _ = try look(way, from: 30)
        #expect(!renderer.shows(limb.id))
        try renderer.apply(SceneBuilder().delta(from: organism))
        #expect(renderer.shows(limb.id))
    }

    /// Lives in which limbs die are drawn as ever, their sheets too, also after one in which something was left out.
    @Test(.enabled(if: hasGPU, noGPU)) func livesOfBeforeAreShownWhole() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        for config in [SimConfig.standard, .brokenEndless] {
            let organism = grown(seed: 1, to: 700, config: config)
            #expect(organism.fans.count + organism.membranes.count > 3)
            try renderer.apply(SceneBuilder().delta(from: organism))
            let place = organism.root.sample(at: 0.5 * organism.root.length).position
            let pose = CameraPose(position: place - SIMD3(0, 0, 40), forward: SIMD3(0, 0, 1), up: SIMD3(0, 1, 0), fovY: 0.7, focusDistance: 40, aperture: 0)
            _ = try Offscreen.render(renderer, pose: pose, light: noon, simTime: organism.time)
            #expect(organism.branches.allSatisfy { renderer.shows($0.id) } && renderer.stats.pieces > 100)
        }
    }

    /// Twigs may be seated on a limb further up than their mother. When that is forgotten they find another seat.
    @Test(.enabled(if: hasGPU, noGPU)) func whatIsForgottenBearsNothing() throws {
        var config = SimConfig.endless
        config.succession?.dusk = 200
        let organism = grown(seed: 1, to: 2000, config: config), renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), builder = SceneBuilder()
        var retired = 0
        while organism.time < 4200 {
            let before = Set(organism.branches.map(\.id))
            organism.advance(ticks: 40)
            retired += before.subtracting(organism.branches.map(\.id)).count
            try renderer.apply(builder.delta(from: organism))
            #expect(builder.forms.values.allSatisfy { $0.rooting.host.map { builder.forms[$0] != nil } ?? true })
        }
        #expect(retired > 500 && organism.root.id != 0)
    }

    /// While the lead passes on several times, heirs lose the limb on which they stood, and that one goes. What is drawn step by step is what a
    /// new start would draw, and goes over evenly.
    @Test(.enabled(if: hasGPU, noGPU)) func aSceneOutlivesTheLimbsItBeganWith() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 1100, config: .hastyEndless), builder = SceneBuilder()
        builder.renewal = .max
        try renderer.apply(builder.delta(from: organism))
        var alone: Set<BranchID> = [0], releases = 0, lastCheck = 0.0, steps = [16, 7, 40, 3, 90]
        var girths: [BranchID: [Float]] = [:], steepest = SIMD2<Float>.zero
        while organism.time < 2700 {
            let before = organism.time, lastTick = organism.tick, shine = shine(of: renderer.store, at: organism.tick)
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
            }
            if !fresh.isEmpty {
                // Nor does the light in the body leap while crests find their new way: neither how strong it is nor its hue, on any limb.
                var last = shine
                for tick in lastTick...lastTick + 34 {
                    let now = self.shine(of: renderer.store, at: tick)
                    for (id, places) in now {
                        guard let old = last[id] else { continue }
                        for (here, before) in zip(places, old) { steepest = simd_max(steepest, abs(here - before)) }
                    }
                    last = now
                }
                #expect(steepest.max() < 0.08, "power and hue leap by \(steepest) in a tick, by \(organism.time) s")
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
            // Beyond that nothing is told anew, or this would not show what the steps have left out.
            organism.report()
            try renderer.apply(builder.delta(from: organism))
            let other = try Renderer(device: renderer.device)
            try other.apply(SceneBuilder().delta(from: organism))
            var a = renderer.store.settled(on: renderer.queue), b = other.store.settled(on: other.queue)
            // A limb remembers how far a fan reached down it that it had, or is to have. While it has none that means nothing.
            for (id, limb) in a where limb.record.life.ending == 0 { a[id]!.record.endLength = 0 }
            for (id, limb) in b where limb.record.life.ending == 0 { b[id]!.record.endLength = 0 }
            #expect(a.count == organism.branches.count && b.count == a.count)
            // The room at an end goes by the girth of a mother that still thickens, and what stands there by its own. Both creep by less than is worth telling.
            for (id, limb) in b {
                guard var here = a[id], here.girths.count == limb.girths.count else { continue }
                let (one, two) = (here.record.life, limb.record.life)
                if max(abs(one.roomA - two.roomA).max(), abs(one.roomB - two.roomB).max()) <= 0.03 { (here.record.life.roomA, here.record.life.roomB) = (two.roomA, two.roomB) }
                for index in here.girths.indices where abs(here.girths[index] - limb.girths[index]) <= 0.02 { here.girths[index] = limb.girths[index] }
                // Where the collar of what has all but gone is a thread, thinner than a twentieth, its end creeps by as little.
                let (ours, theirs) = (here.record.root, limb.record.root)
                if max(ours.width, theirs.width) < 0.05, abs(ours.exit - theirs.exit) <= 0.08, abs(ours.width - theirs.width) <= 0.002 {
                    (here.record.root.exit, here.record.root.width, here.collar) = (theirs.exit, theirs.width, limb.collar)
                }
                a[id] = here
            }
            let different = b.keys.sorted().filter { id in a[id]?.agrees(with: b[id]!) != true }
            #expect(different.isEmpty, "\(different.count) limbs differ at \(organism.time) s, first \(different.prefix(5))")
        }
        #expect(releases >= 2)
        #expect(organism.branch(id: 0) == nil)
    }

    /// How strong the light in each limb is at two places, near its foot and half way along it, and of what hue.
    private func shine(of store: NodeStore, at tick: Int) -> [BranchID: [SIMD2<Float>]] {
        var frame = FrameUniforms()
        frame.tick = Int32(tick)
        let flows = store.flows(at: frame)
        return Dictionary(uniqueKeysWithValues: store.limbs.map { limb in
            let flow = flows[limb.index]
            return (limb.id, [flow.exit + 0.5 * limb.record.scale, max(0.5 * limb.record.length, flow.exit)].map { SIMD2(flow.at($0).power * flow.fade, flow.family($0).kin) })
        })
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

    /// Limbs near the front of withering, each seen from the side, at some moments of two lives.
    private func witheringLimbs(_ look: (_ organism: Organism, _ renderer: Renderer, _ limb: Branch, _ front: Double) throws -> Void) throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        renderer.profile = .interactive
        (renderer.profile.width, renderer.profile.height) = (480, 270)
        for seed in [UInt64](1...2) {
            let organism = grown(seed: seed, to: 1100, config: .hastyEndless)
            for _ in 0..<5 {
                organism.advance(ticks: 2500)
                try renderer.apply(SceneBuilder().delta(from: organism))
                for limb in organism.branches where limb.radius > 0.3 && limb.length > 8 {
                    let front = organism.witheringFront(on: limb)
                    guard front > -Branch.witheringReach, front < limb.length - 4 else { continue }
                    try look(organism, renderer, limb, front)
                }
            }
        }
    }

    /// Where an heir takes over from its mother no ring is to be seen: the skin has no step where the hollow wall ends, and the base of the heir does not come
    /// through the collar, but keeps well within the limb that bears it, until the break comes near.
    @Test func anHeirRunsOnFromItsMotherWithoutASeam() throws {
        var joints = 0, walls = 0, step = 0.0, proud = 0.0
        for seed in [UInt64](1...3) {
            let organism = grown(seed: seed, to: 2000, config: .brokenEndless)
            for _ in 0..<12 {
                organism.advance(ticks: 1000)
                let builder = SceneBuilder()
                _ = builder.delta(from: organism)
                for heir in organism.branches where heir.isHeirOfItsMother && heir.length > 40 {
                    guard let mother = heir.parent.flatMap({ builder.forms[$0] }), let form = builder.forms[heir.id] else { continue }
                    let front = organism.witheringFront(on: heir), girths = form.girths.map { Double($0.now) }, last = Int(60 / form.spacing)
                    // The torn end itself is as uneven as it likes.
                    let first = 2 + Int(max(front + Double(EndRoom.deepest), 0) / form.spacing)
                    joints += 1
                    if front > -Branch.witheringReach { walls += 1 }
                    // Node 0 is the second of them.
                    for i in stride(from: first, to: min(last, girths.count - 2), by: 1) { step = max(step, abs(girths[i + 1] - 2 * girths[i] + girths[i - 1]) / girths[i]) }
                    guard front < -Double(EndRoom.deepest) else { continue }
                    proud = max(proud, girths[1] / Double(mother.girths[Int(heir.attachS / mother.spacing) + 1].now))
                }
            }
        }
        print("joints of heirs: \(joints), \(walls) with a wall, step \(step), base \(proud) of the mother's girth")
        #expect(joints >= 10 && walls >= 3)
        #expect(step < 0.005)
        #expect(proud < 0.85)
    }

    /// Tissue breathes where it lives, and holds still where it is dull and dead, as far as an end may be broken off. Up to there the girths at rest are those
    /// that are drawn, so that the pattern of the skin lies as the hollow wall does.
    @Test(.enabled(if: hasGPU, noGPU)) func whatHasWitheredDoesNotBreathe() throws {
        var still = 0, awake = 0
        try witheringLimbs { organism, renderer, limb, front in
            var frame = FrameUniforms()
            frame.focalPixels = 1e6
            frame.tick = Int32(organism.tick + 1000)
            let stored = try #require(renderer.store.limb(limb.id)), index = Float(stored.index)
            let places = stride(from: max(front, 0), through: limb.length, by: 0.5).map { SIMD4(index, Float($0), 0, 0) }
            for part in stride(from: Float(0), to: 1, by: 0.125) {
                frame.beatPart = part
                let swells = try work(out: "found.x = swellAt(frame, records[uint(p.x)], flows[uint(p.x)], p.y, look);", for: places, frame: frame, of: renderer).map(\.x)
                for (place, swell) in zip(places, swells) {
                    if Double(place.y) - front < EndRoom.deepest {
                        still += 1
                        #expect(swell == 1, "limb \(limb.id) swells by \(swell) at \(Double(place.y) - front) from the front")
                    } else if swell > 1.005 {
                        awake += 1
                    }
                }
            }
        }
        #expect(still > 1000 && awake > 100, "\(still) \(awake)")
    }

    /// No light comes from within dead tissue, neither from embers nor what is spread beneath the skin, nor out of the hollow of the end.
    @Test(.enabled(if: hasGPU, noGPU)) func nothingShinesInWhatHasWithered() throws {
        // By the shader, on skin of all kinds: embers and what lies beneath, as if all of it were at its brightest.
        let left = try work(out: """
            Weave weave = {};
            weave.inside = p.x;
            weave.deep = p.y;
            Tissue tissue = {};
            (tissue.albedo = 0.5f, tissue.emission = 1, tissue.stray = 1);
            Tissue dead = whereWithered(tissue, weave, p.z, look);
            found = float2(max3(dead.emission.r, dead.emission.g, dead.emission.b), max3(dead.stray.r, dead.stray.g, dead.stray.b));
            """, for: [Float(0), 0.5, 1].flatMap { inside in [Float(0), 0.6, 1].map { SIMD4(inside, 0.5, $0, 0) } })
        for (index, light) in left.enumerated() {
            // As it lives, half dull, and dead.
            if index % 3 == 0 { #expect(light == SIMD2(1, 1)) } else { #expect(light.x < 0.05 && light.y < 0.05, "\(light)") }
        }

        // Nor in a limb that dies, though no front has come there: it goes with its decay.
        let dying = try work(out: """
            Tissue tissue = {};
            (tissue.emission = 1, tissue.stray = 1);
            tissue = whereDead(tissue, p.x);
            found = float2(tissue.emission.r, tissue.stray.r);
            """, for: [Float(0), 0.3, 0.6, 1].map { SIMD4($0, 0, 0, 0) })
        #expect(dying[0] == SIMD2(1, 1) && dying[1].max() < 0.6 && dying[1].min() > 0.4 && dying[2] == .zero && dying[3] == .zero, "\(dying)")

        // In the picture, with no light but what the body makes itself: into the hollow from behind.
        var look = LookConfig()
        (look.light.key, look.light.rim, look.light.ambientLow, look.light.ambientHigh) = (.zero, .zero, .zero, .zero)
        (look.atmosphere.deep, look.atmosphere.haze, look.atmosphere.shaft) = (.zero, .zero, .zero)
        (look.film.grain, look.film.bloom) = (0, 0)
        var ends = 0, brightest: [Int] = []
        try witheringLimbs { organism, renderer, limb, front in
            guard limb.parent == nil, limb.radius > 1, front > (limb.forebear == nil ? 30 : 3), min(limb.length, limb.stump ?? .infinity) - front > 35 else { return }
            renderer.look = look
            renderer.profile.hasSheets = false
            let there = limb.sample(at: front + 4), girth = limb.soundRadius(at: front + 5), back = -there.frame.tangent
            let pose = CameraPose(position: there.position + 7 * girth * back, forward: -back, up: there.frame.normal, fovY: 0.6, focusDistance: 7 * girth, aperture: 0)
            let bytes = [UInt8](try Offscreen.render(renderer, pose: pose, light: noon, simTime: organism.time).dataProvider!.data! as Data)
            // The middle of the end: a quarter of its girth about the axis.
            let reach = Int(0.25 * 270 / (2 * 7 * tan(0.3))), middle = (x: 240, y: 135)
            var most = 0
            for y in middle.y - reach...middle.y + reach { for x in middle.x - reach...middle.x + reach { most = max(most, (0..<3).reduce(0) { max($0, Int(bytes[4 * (480 * y + x) + $1])) }) } }
            ends += 1
            brightest.append(most)
        }
        #expect(ends >= 4 && brightest.max() ?? 255 < 30, "\(brightest)")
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
