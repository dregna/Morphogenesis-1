import CoreGraphics
import Metal
import MorphoCamera
import TestLives
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

extension RenderTests {
    /// From close by, tick by tick: while the axis withers from under its heir, and that comes free and is broken off itself, the picture goes over evenly. No tick
    /// changes much more of it than those around it do, and nothing glitters in the hollow. In the last of them a fan stands on the heir's foot.
    @Test(.enabled(if: hasGPU, noGPU), arguments: zip([1, 2, 2] as [UInt64], [true, true, false])) func anHeirComesFreeWithoutALeap(seed: UInt64, isHasty: Bool) throws {
        let width = 320, height = 180
        let organism = grown(seed: seed, to: isHasty ? 1100 : 2310, config: isHasty ? .hastyEndless : .endless)
        func coming() -> Branch? {
            organism.branches.first { $0.isHeirOfItsMother && $0.parent != nil && organism.witheringFront(on: $0) > -15 && organism.witheringFront(on: $0) < -12 }
        }
        while coming() == nil, organism.time < 2700 { organism.advance(ticks: 8) }
        let heir = try #require(coming()), renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), builder = SceneBuilder()
        builder.renewal = .max
        (renderer.profile.width, renderer.profile.height) = (width, height)
        try renderer.apply(builder.delta(from: organism))
        // From behind, and a little from the side.
        let base = heir.sample(at: 3), girth = heir.soundRadius(at: 5), out = simd_normalize(0.75 * base.frame.normal - base.frame.tangent)
        let pose = CameraPose(position: base.position + 7 * girth * out, forward: -out, up: base.frame.binormal, fovY: 0.6, focusDistance: 7 * girth, aperture: 0)

        /// Points that change strongly from one tick to the next, and those within the end that are far brighter than all around them.
        let ring = [-2 * width - 2, -2 * width, -2 * width + 2, -2, 2, 2 * width - 2, 2 * width, 2 * width + 2]
        var changes: [Int] = [], glitter: [Int] = [], last: [Float] = [], release: Int?
        while organism.witheringFront(on: heir) < 5, changes.count < 1000 {
            organism.advance(ticks: 1)
            try renderer.apply(builder.delta(from: organism))
            let bytes = [UInt8](try Offscreen.render(renderer, pose: pose, light: noon, simTime: organism.time).dataProvider!.data! as Data)
            let light: [Float] = (0..<width * height).map { (index: Int) -> Float in
                let red = Float(bytes[4 * index]), green = Float(bytes[4 * index + 1]), blue = Float(bytes[4 * index + 2])
                return 0.25 * red + 0.6 * green + 0.15 * blue
            }
            if !last.isEmpty { changes.append(zip(light, last).count { abs($0 - $1) > 30 }) }
            var bright = 0
            for y in 2..<height - 2 {
                for x in 2..<width - 2 where (x - width / 2) * (x - width / 2) + (y - height / 2) * (y - height / 2) < (height / 6) * (height / 6) {
                    let here = y * width + x
                    guard light[here] > 100 else { continue }
                    // Neither a lit edge is one nor a corner of it.
                    if light[here] > 100 + ring.reduce(0, { max($0, light[here + $1]) }) { bright += 1 }
                }
            }
            glitter.append(bright)
            if release == nil, heir.parent == nil { release = changes.count }
            last = light
        }
        #expect(release != nil && changes.count > 100)
        let shares = changes.indices.map { index -> Double in
            let around = changes[max(index - 10, 0)..<min(index + 11, changes.count)]
            // A thousandth of the picture is nothing to speak of.
            return Double(changes[index]) / max(Double(around.reduce(0, +) - changes[index]) / Double(around.count - 1), Double(width * height) / 1000)
        }
        let most = shares.indices.max { shares[$0] < shares[$1] }!
        #expect(shares[most] < 4, "tick \(most) changes \(changes[most]) points, \(shares[most]) times as many as those around it")
        #expect(glitter.max()! == 0)
    }
}
