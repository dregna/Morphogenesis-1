import Foundation
import Metal
import MorphoCamera
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// From the middle, with so narrow a view that nothing is too fine to be drawn at its own girth.
let nearPose = CameraPose(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.001, focusDistance: 1, aperture: 0)

extension RenderTests {
    /// The surface that the GPU makes of whole organisms, collar by collar. Lengths are in units of
    /// a collar's girth.
    ///
    /// Organisms of an age that takes long to grow are looked at too if MORPHO_SAVES names a folder
    /// with their saves. A change to `Rooting` or to the collars' shaders has to pass this as well,
    /// with at least two seeds at 200, 900, 2500 and 6000 s, made by `morpho-tool grow --seed N --duration SECONDS --save FILE`:
    ///
    ///     MORPHO_SAVES=<folder> scripts/test.sh --filter collarsAreSound
    @Test(.enabled(if: hasGPU, noGPU)) func collarsAreSound() throws {
        let reader = try SkinReader(device: #require(MTLCreateSystemDefaultDevice()))
        for (seed, age) in [(1, 350), (4, 900)] as [(UInt64, Double)] {
            let organism = grown(seed: seed, to: age)
            try check(organism, with: reader)
            // And so they are while host and limb breathe, each in its own time.
            for part in [Float(0.1), 0.45, 0.8] { try check(organism, with: reader, breathing: part) }
        }
        if let folder = ProcessInfo.processInfo.environment["MORPHO_SAVES"] {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder).sorted() where name.hasSuffix(".morpho") {
                let organism = try SaveFile.decode(Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name))).organism
                try check(organism, with: reader)
                for part in [Float(0.1), 0.45, 0.8] { try check(organism, with: reader, breathing: part) }
            }
        }
    }

    private func check(_ organism: Organism, with reader: SkinReader, breathing part: Float? = nil) throws {
        let all = try CollarCheck.all(of: organism, with: reader, breathing: part), count = Double(all.count)
        let name: Comment = "seed \(organism.config.seed) at \(organism.time) s"
        #expect(count > 0.7 * Double(organism.branches.count), name)
        #expect(all.filter { !$0.isInside }.map(\.id) == [], name)
        // No shards: no edge is long, whatever the junction is like.
        #expect(all.filter { $0.edge > 2.5 }.map(\.id) == [], name)
        // Near the limb. A few threads a hundredth as stout as their host are off by more.
        #expect(all.allSatisfy { $0.reach < 8 }, name)
        #expect(Double(all.filter { $0.reach > 2.5 }.count) <= 0.002 * count, name)
        // The rim lies on the host.
        #expect(Double(all.filter { $0.gap > 0.03 }.count) <= 0.001 * count, name)
        // Folds there are only where limbs crowd or bend back, and most of them are out of sight.
        // The stoutest are what one sees, so they are counted by themselves.
        let stoutest = all.sorted { $0.girth > $1.girth }
        for (share, folds, inSight) in [(stoutest[...], 0.027 * count, 0.012 * count), (stoutest.prefix(200), 16, 7), (stoutest.prefix(50), 4, 2)] {
            #expect(Double(share.filter { $0.turn < 0 }.count) <= folds, name)
            #expect(Double(share.filter(\.isFolded).count) <= inSight, name)
        }
        #expect(all.map(\.turn).sorted()[all.count / 2] > 0.8, name)
    }

    /// A limb that breathes grows stouter, but what is drawn on it stays where it is: not a strand, fibre or net moves about it.
    @Test(.enabled(if: hasGPU, noGPU)) func skinHoldsStillAsLimbsBreathe() throws {
        let reader = try SkinReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 900), renderer = reader.renderer
        try renderer.apply(SceneBuilder().delta(from: organism))
        renderer.profile = .exhibition()
        var frame = renderer.view(nearPose, simTime: organism.time, x: 0, y: 0, width: 3840, height: 2160).0
        (frame.beatPart, frame.eyeCell.x, frame.focalPixels) = (0.45, 10_000, 1e9)
        let girths = try renderer.swollen(frame)
        (frame.eyeCell, frame.focalPixels) = (.zero, 1e6)
        let limbs = renderer.store.limbs.filter { $0.record.nodeCount > 12 }
        let tubes = limbs.map { limb in (limb, SurfacePiece(limb: UInt32(limb.index), kind: SurfacePiece.tube, from: 0, to: limb.tip(at: frame))) }
        var stoutest: Float = 0
        /// The skin of the limbs themselves, wherever it is what one sees.
        func compare(_ name: String, _ rest: [SkinReader.Skin], _ awake: [SkinReader.Skin]) throws {
            var spots: [SIMD4<Float>] = [], places: [SIMD4<Float>] = []
            for (a, b) in zip(rest, awake) {
                for (p, q) in zip(a.vertices, b.vertices) {
                    let (old, new) = (p.skin, q.skin)
                    stoutest = max(stoutest, simd_distance(p.place, q.place) / max(old.3, 1e-6))
                    guard old.3 > 0.05, p.hostShare < 0.5 else { continue }
                    spots.append(SIMD4(atan2(old.1, old.0), old.2, old.3, new.3))
                    places.append(SIMD4(new.0 - old.0, new.1 - old.1, (new.2 - old.2) / old.3, new.3 / old.3 - 1))
                }
            }
            let off = places.filter { abs($0.w) > 1e-4 }.count, slid = places.filter { simd_length(SIMD3($0.x, $0.y, $0.z)) > 1e-3 }.count
            #expect(off == 0, "\(name): the pattern goes by another radius than at rest at \(off) of \(places.count), by up to \(places.map { abs($0.w) }.max() ?? 0) of it")
            #expect(slid == 0, "\(name): the pattern slides at \(slid) of \(places.count)")
            // What that does to the light there, from so near that all levels are to be seen.
            let step = max(spots.count / 20_000, 1)
            let light = try work(out: """
                float seen[2];
                for (int i = 0; i < 2; i++) {
                    float radius = i == 0 ? p.z : p.w, pixel = 2 * M_PI_F * p.z / (2 * weaveLevel(p.z, look).strands) / 400;
                    Weave w = weave({ float2(cos(p.x), sin(p.x)), p.y, radius }, { pixel / p.z, pixel }, float2(0), 0.3f, 12345, look);
                    float open = mix(look.gapOpenness, 1.0f, smoothstep(-0.25f, 0.5f, w.height + w.lift)) * mix(0.55f, 1.0f, w.round);
                    seen[i] = open * saturate(0.6f - 0.25f * w.slope - 0.15f * w.climb) + 0.3f * w.glint;
                }
                found = float2(seen[0], seen[1]);
                """, for: stride(from: 0, to: spots.count, by: step).map { spots[$0] })
            let changed = Float(light.filter { abs($0.x - $0.y) > 0.05 }.count) / Float(light.count)
            #expect(changed < 0.005, "\(name): \(changed) of the skin looks different at the height of a breath")
        }
        try compare("tubes", reader.read(tubes, level: 3, rows: 24, frame: frame), reader.read(tubes, level: 3, rows: 24, frame: frame, girths: girths))
        #expect(stoutest > 0.03, "nothing breathes here")
        stoutest = 0
        let collars = try reader.collars(level: 4, rows: 13, frame: frame, girths: girths)
        try compare("collars", reader.collars(level: 4, rows: 13, frame: frame), collars)
        #expect(stoutest > 0.03, "no collar breathes here")

        // On collars the skin of the host, too, stays what it is: it is another place that comes to lie under a vertex, but the girth there is that at rest.
        let ids = Dictionary(uniqueKeysWithValues: renderer.store.limbs.map { ($0.index, $0) })
        let hosts = collars.map { skin in ids[Int(skin.limb.record.host)]! }
        let rest = try reader.read(zip(collars, hosts).map { skin, host in
            let along = skin[1, 0].hostSkin.2 / host.record.spacing
            return (host, SurfacePiece(limb: UInt32(host.index), kind: SurfacePiece.tube, from: along, to: along + 0.01))
        }, level: 3, rows: 1, frame: frame)
        for (skin, ring) in zip(collars, rest) where ring[0, 0].skin.3 > 0.05 {
            let found = skin[1, 0].hostSkin.3, wanted = ring[0, 0].skin.3
            if abs(found / wanted - 1) > 1e-3 { Issue.record("a collar of \(skin.limb.id) draws its host by \(found) where it is \(wanted) at rest"); break }
        }
    }

    /// Every collar is looked for where its host has carried it, whatever the order of limbs and from the first frame on.
    @Test(.enabled(if: hasGPU, noGPU)) func cullingKnowsAllHostsAtOnce() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 200)
        try renderer.apply(SceneBuilder().delta(from: organism))
        // Hosts after what rises from them, and views that cut through the body.
        let backward = ContiguousArray(renderer.store.limbs.reversed())
        // They hold for limbs whose collar is just out of sight, so each view has one of them at its edge.
        let stout = renderer.store.limbs.filter { $0.record.host != LimbRecord.noLimb && $0.collar.girth > 0.05 }
        for limb in stout.prefix(200) {
            let collar = SIMD3<Double>(limb.collar.center), forward = -simd_normalize(collar + SIMD3(0.1, 0.2, 0.3)), aside = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
            let far = 40.0, host = renderer.store.limbs.first { $0.index == Int(limb.record.host) }!
            // 0.05 of the host's girth beyond the edge.
            let off = Double(limb.collar.reach + 0.05 * host.bounds.whole.girth) + far * tan(0.05) * 16 / 9
            let pose = CameraPose(position: collar - far * forward + off * aside, forward: forward, up: SIMD3(0, 1, 0), fovY: 0.1, focusDistance: far, aperture: 0)
            let (frame, frustum) = renderer.view(pose, simTime: organism.time, x: 0, y: 0, width: 1920, height: 1080)
            func collars(_ limbs: ContiguousArray<NodeStore.Limb>, after others: ContiguousArray<NodeStore.Limb> = []) -> Set<UInt32> {
                var culling = Culling()
                if !others.isEmpty { culling.choose(from: others, frustum: frustum, frame: frame, detail: Culling.Detail(largestTurn: 0.25)) }
                culling.choose(from: limbs, frustum: frustum, frame: frame, detail: Culling.Detail(largestTurn: 0.25))
                return Set(culling.pieces.flatMap { $0 }.filter { $0.kind == SurfacePiece.collar }.map(\.limb))
            }
            let usual = collars(renderer.store.limbs)
            #expect(collars(backward) == usual, "at the collar of \(limb.id)")
            #expect(collars(backward, after: renderer.store.limbs) == usual)
        }
    }

    /// Pieces that meet have the same ring there, to the bit, however finely each is drawn.
    @Test(.enabled(if: hasGPU, noGPU)) func neighboursShareTheirRings() throws {
        let reader = try SkinReader(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 4, to: 200), renderer = reader.renderer
        try renderer.apply(SceneBuilder().delta(from: organism))
        renderer.profile = .interactive
        let pose = CameraPose(position: SIMD3(0, 0, 60), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.6, focusDistance: 60, aperture: 0)
        let frame = renderer.view(pose, simTime: organism.time, x: 0, y: 0, width: 1920, height: 1080).0
        func ring(_ skin: SkinReader.Skin, _ row: Int) -> Set<SIMD3<Float>> { Set((0..<skin.columns).map { skin[row, $0].place }) }

        var collars: [(limb: NodeStore.Limb, piece: SurfacePiece)] = [], above = collars, below = collars, ends = collars, caps = collars
        for limb in renderer.store.limbs {
            let tip = limb.tip(at: frame), index = UInt32(limb.index)
            let middle = tip * 0.37
            below.append((limb, SurfacePiece(limb: index, kind: SurfacePiece.tube, from: 0, to: middle)))
            above.append((limb, SurfacePiece(limb: index, kind: SurfacePiece.tube, from: middle, to: tip)))
            caps.append((limb, SurfacePiece(limb: index, kind: SurfacePiece.cap, from: tip, to: tip)))
            if let collar = Culling.collar(of: limb, frame: frame) {
                collars.append((limb, collar))
                ends.append((limb, SurfacePiece(limb: index, kind: SurfacePiece.tube, from: collar.to, to: tip)))
            }
        }
        // 7 is enough for all of them, whatever the others can do beyond that is spare.
        let lower = try reader.read(below, level: 7, rows: 8, frame: frame)
        let upper = try reader.read(above, level: 7, rows: 3, frame: frame), top = try reader.read(caps, level: 7, rows: 8, frame: frame)
        for index in lower.indices {
            #expect(ring(lower[index], 8) == ring(upper[index], 0))
            #expect(ring(upper[index], 3) == ring(top[index], 0))
        }
        #expect(collars.count > 200)
        let flares = try reader.read(collars, level: 7, rows: 13, frame: frame), tubes = try reader.read(ends, level: 7, rows: 8, frame: frame)
        for index in flares.indices { #expect(ring(flares[index], 13) == ring(tubes[index], 0)) }

        // A coarser grid that is fine enough for a ring gives the same ring.
        let small = try reader.read(above, level: 6, rows: 8, frame: frame)
        var same = 0
        for index in small.indices where ring(upper[index], 0).count <= 33 {
            same += 1
            #expect(ring(small[index], 0) == ring(upper[index], 0))
        }
        #expect(same > 100)
    }

    /// Every tube that is more than a thread is closed where its limb begins: a mother may be too thin to hide it.
    @Test(.enabled(if: hasGPU, noGPU)) func tubesAreClosedAtTheirBase() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        // Fine enough for many limbs to have rings of more than eight corners.
        renderer.profile.tolerance = 0.25
        let organism = grown(seed: 4, to: 200)
        try renderer.apply(SceneBuilder().delta(from: organism))
        let pose = CameraPose(position: SIMD3(0, 0, 60), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.8, focusDistance: 60, aperture: 0)
        let (frame, frustum) = renderer.view(pose, simTime: organism.time, x: 0, y: 0, width: 1920, height: 1080)
        var culling = Culling()
        culling.choose(from: renderer.store.limbs, frustum: frustum, frame: frame, detail: Culling.Detail(largestTurn: 0.25))
        var open: Set<UInt32> = [], closed: Set<UInt32> = []
        for (grid, pieces) in zip(Culling.grids, culling.pieces) {
            for piece in pieces where piece.from == 0 {
                if piece.kind == SurfacePiece.tube, grid.level > 3 { open.insert(piece.limb) }
                if piece.kind == SurfacePiece.cap, piece.to < 0 { closed.insert(piece.limb) }
            }
        }
        #expect(open.count > 20)
        #expect(open.subtracting(closed).isEmpty)
    }
}
