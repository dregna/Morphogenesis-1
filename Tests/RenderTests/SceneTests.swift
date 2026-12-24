import Metal
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

extension RenderTests {
    /// What many small changes lead to is on the GPU what a new start would put there, while
    /// limbs are born, grow, outgrow their slots, are covered by others, decay and vanish.
    @Test(.enabled(if: hasGPU, noGPU)) func changesAddUpToTheWhole() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 150), builder = SceneBuilder()
        try renderer.apply(builder.delta(from: organism))
        var removed = 0, steps = [1, 7, 40, 3, 90], checked = 0
        while organism.time < 500 {
            organism.advance(ticks: steps[0])
            steps.append(steps.removeFirst())
            let delta = builder.delta(from: organism)
            #expect(delta.base != nil)
            removed += delta.removed.count
            try renderer.apply(delta)
            guard organism.time > 190 + 100 * Double(checked) else { continue }
            checked += 1
            let fresh = try Renderer(device: renderer.device)
            try fresh.apply(SceneBuilder().delta(from: organism))
            let a = renderer.store.settled(on: renderer.queue), b = fresh.store.settled(on: fresh.queue)
            #expect(a.count == organism.branches.count && b.count == a.count)
            let different = b.keys.sorted().filter { id in a[id]?.agrees(with: b[id]!) != true }
            #expect(different.isEmpty, "\(different.count) limbs differ at \(organism.time) s, first \(different.prefix(5))")
        }
        #expect(checked >= 4)
        #expect(removed > 100)
        // Those that are gone have left their indices and slots to others.
        let store = renderer.store, largest = store.limbs.count + removed
        #expect(store.indexCount < largest)
        #expect(store.nodeSlots.used <= store.limbs.reduce(0) { $0 + store.nodeSlots.size(for: Int($1.record.nodeCount) + 3) })
    }

    @Test(.enabled(if: hasGPU, noGPU)) func changesMustFollowOnEachOther() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 60), builder = SceneBuilder()
        try renderer.apply(builder.delta(from: organism))
        organism.advance(ticks: 10)
        _ = builder.delta(from: organism)
        organism.advance(ticks: 10)
        let late = builder.delta(from: organism)
        #expect(throws: RenderError.self) { try renderer.apply(late) }
        // Another organism is a new start.
        try renderer.apply(builder.delta(from: grown(seed: 2, to: 60)))
    }

    /// Between two updates a tip moves evenly from where it was to where it is.
    @Test(.enabled(if: hasGPU, noGPU)) func tipsMoveBetweenTicks() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 1, to: 100), builder = SceneBuilder()
        try renderer.apply(builder.delta(from: organism))
        let before = Dictionary(uniqueKeysWithValues: organism.branches.map { ($0.id, $0.length) }), start = organism.time
        organism.step()
        try renderer.apply(builder.delta(from: organism))
        var moving = 0
        for limb in renderer.store.limbs {
            guard let old = before[limb.id], case let new = organism.branch(id: limb.id)!.length, new > old else { continue }
            moving += 1
            for part in [0.0, 0.25, 1] {
                let frame = renderer.view(nearPose, simTime: start + part * organism.config.timeStep, x: 0, y: 0, width: 64, height: 64).0
                let length = Double(limb.tip(at: frame) * limb.record.spacing)
                #expect(abs(length - (old + part * (new - old))) < 1e-3 * (new - old) + 1e-5 * new)
            }
        }
        #expect(moving > 3)
    }

    /// The search in the tree against a look at every node, from places in and around limbs, for limits of all sorts.
    @Test func theNearestPlaceIsFound() {
        let organism = grown(seed: 1, to: 400), builder = SceneBuilder()
        _ = builder.delta(from: organism)
        var random = RandomStream(seed: 5, label: "places"), found = 0, asked = 0
        for form in builder.forms.values.sorted(by: { $0.id < $1.id }) where form.id % 7 == 0 {
            for _ in 0..<12 {
                let node = min(Int(random.unit() * Double(form.count + 1)), form.count), girth = form.roundedGirth(at: node)
                let point = form.positions[node + 1] + 3 * girth * SIMD3(random.range(-1, 1), random.range(-1, 1), random.range(-1, 1))
                var best: (u: Int, distance: Double)?
                for node in 0...form.count {
                    let distance = simd_distance(form.positions[node + 1], point) - form.roundedGirth(at: node)
                    if distance < best?.distance ?? .infinity { best = (node, distance) }
                }
                for limit in [-girth / 2, 0, girth, .infinity] {
                    let near = form.nearest(to: point, within: limit), isThere = best!.distance <= limit
                    #expect((near != nil) == isThere)
                    if let near { #expect(near.distance == best!.distance) }
                    (asked, found) = (asked + 1, found + (isThere ? 1 : 0))
                }
            }
        }
        #expect(asked > 1000 && found > asked / 4 && found < asked)
    }

    /// On its way out of its ancestors a limb leaps over places that are surely inside. Here every place is looked at, with every node of every
    /// ancestor: it must come out at the same place, of the same host.
    @Test func leapsOnTheWayOutMissNothing() {
        let organism = grown(seed: 1, to: 500), builder = SceneBuilder()
        _ = builder.delta(from: organism)
        var compared = 0, leapt = 0, hidden = 0
        for limb in builder.forms.values.sorted(by: { $0.id < $1.id }) where limb.id % 3 == 0 && limb.mother != nil {
            var ancestors: [LimbForm] = []
            while ancestors.count < 5, let id = (ancestors.last ?? limb).mother { ancestors.append(builder.forms[id]!) }
            let stride = max(1, Int(limb.roundedGirth(at: 0) / (4 * limb.spacing)))
            var last: (host: LimbForm, depth: Double, node: Int)?, exit: Int?, inside = 0
            for node in Swift.stride(from: 0, through: limb.count, by: stride) {
                let place = limb.positions[node + 1]
                var deepest: (host: LimbForm, depth: Double)?
                for ancestor in ancestors {
                    let depth = (0...ancestor.count).map { ancestor.roundedGirth(at: $0) - simd_distance(ancestor.positions[$0 + 1], place) }.max()!
                    if depth >= 0, depth > deepest?.depth ?? -1 { deepest = (ancestor, depth) }
                }
                guard let deepest else {
                    exit = node
                    break
                }
                last = (deepest.host, deepest.depth, node)
                inside += 1
            }
            guard let exit, let last else {
                #expect(limb.rooting.host == nil, "limb \(limb.id) never comes out")
                hidden += 1
                continue
            }
            // It may have no collar for other reasons.
            guard let host = limb.rooting.host else { continue }
            let distance = (0...last.host.count).map { simd_distance(last.host.positions[$0 + 1], limb.positions[exit + 1]) - last.host.roundedGirth(at: $0) }.min()!
            let start = Double(last.node) + Double(exit - last.node) * last.depth / (last.depth + max(distance, 0) + 1e-12)
            #expect(host == last.host.id && limb.rooting.shape.exit == Float(start), "limb \(limb.id)")
            compared += 1
            if inside > 3 { leapt += 1 }
        }
        #expect(compared > 200 && leapt > 50 && hidden > 0, "\(compared) \(leapt) \(hidden)")
    }
}
