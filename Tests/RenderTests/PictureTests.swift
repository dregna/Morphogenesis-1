import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

extension RenderTests {
    private func pixels(_ image: CGImage) -> [UInt8] { [UInt8](image.dataProvider!.data! as Data) }

    /// The whole organism from outside.
    private func pose(of organism: Organism) -> CameraPose {
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for form in places(of: organism) { (low, high) = (simd_min(low, form), simd_max(high, form)) }
        let middle = (low + high) / 2, distance = 1.3 * simd_length(high - low)
        return CameraPose(position: middle + SIMD3(0, 0, distance), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.8,
                          focusDistance: distance, aperture: 0)
    }

    private func places(of organism: Organism) -> [SIMD3<Double>] {
        let builder = SceneBuilder()
        _ = builder.delta(from: organism)
        return builder.forms.values.flatMap(\.positions)
    }

    private var smallProfiles: [RenderProfile] {
        RenderProfile.Kind.allCases.map {
            var profile = RenderProfile.named($0)
            (profile.width, profile.height) = (320, 180)
            return profile
        }
    }

    /// There is something to be seen, it is the same every time, and the organism is none the wiser.
    @Test(.enabled(if: hasGPU, noGPU)) func picturesAreDeterministicAndHarmless() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let organism = grown(seed: 1, to: 200), untouched = grown(seed: 1, to: 200)
        let view = pose(of: organism), builder = SceneBuilder(), digest = organism.stateDigest()
        let renderers = try (0..<2).map { _ in try Renderer(device: device) }
        let delta = builder.delta(from: organism)
        for renderer in renderers { try renderer.apply(delta) }
        for profile in smallProfiles {
            let pictures = try renderers.map { renderer -> [UInt8] in
                renderer.profile = profile
                return pixels(try Offscreen.render(renderer, pose: view, light: noon, simTime: organism.time))
            }
            #expect(pictures[0] == pictures[1])
            // Ivory is far brighter than the air ever is.
            let count = profile.width * profile.height, covered = (0..<count).filter { pictures[0][4 * $0 + 2] > 60 }.count
            #expect(covered > count / 100 && covered < count / 2, "\(covered) of \(count) pixels")
            #expect(renderers[0].stats.drawCalls <= Culling.grids.count + 1)
            // What is counted is what was drawn: more than the limbs in one pass, the same for the same picture, and not added up over frames.
            let stats = renderers.map(\.stats)
            #expect(stats[0].allDrawCalls > stats[0].drawCalls && stats[0].allTriangles > stats[0].triangles + stats[0].sheetTriangles)
            #expect(stats[0].allDrawCalls == stats[1].allDrawCalls && stats[0].allTriangles == stats[1].allTriangles)
            _ = try Offscreen.render(renderers[0], pose: view, light: noon, simTime: organism.time)
            #expect(renderers[0].stats.allDrawCalls == stats[0].allDrawCalls)
        }
        #expect(organism.stateDigest() == digest)

        // Nor does it live differently for being watched.
        for _ in 0..<20 {
            organism.advance(ticks: 10)
            try renderers[0].apply(builder.delta(from: organism))
            _ = try Offscreen.render(renderers[0], pose: view, light: noon, simTime: organism.time - 0.05)
        }
        untouched.advance(ticks: 200)
        #expect(organism.stateDigest() == untouched.stateDigest())
    }

    /// A picture put together from tiles is the picture. What a tile leaves out does not matter to
    /// it, and only at a border may rounding tip a sample over.
    @Test(.enabled(if: hasGPU, noGPU)) func tilesMakeTheSamePicture() throws {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        let organism = grown(seed: 4, to: 200)
        try renderer.apply(SceneBuilder().delta(from: organism))
        renderer.profile = smallProfiles[1]
        let view = pose(of: organism)
        let whole = pixels(try Offscreen.render(renderer, pose: view, light: noon, simTime: organism.time))
        let tiled = pixels(try Offscreen.render(renderer, pose: view, light: noon, simTime: organism.time, largestTile: 128))
        let different = zip(whole, tiled).filter { abs(Int($0) - Int($1)) > 2 }.count
        #expect(different < whole.count / 1000, "\(different) of \(whole.count)")
    }
}
