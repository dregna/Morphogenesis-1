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
                try check(SaveFile.decode(Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name))).organism, with: reader)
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
