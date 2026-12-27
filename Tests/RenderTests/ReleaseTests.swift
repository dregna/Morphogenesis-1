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
    /// changes much more of it than those around it do, and nothing glitters in the hollow.
    /// While the end opens it is dark in there, and its rim does not flicker.
    @Test(.enabled(if: hasGPU, noGPU), arguments: [(1, true, 1250), (2, true, 350), (2, false, 1250), (1, false, 300)] as [(UInt64, Bool, Int)])
    func anHeirComesFreeWithoutALeap(seed: UInt64, isHasty: Bool, mostFlashes: Int) throws {
        let width = 320, height = 180
        let organism = grown(seed: seed, to: isHasty ? 1100 : 2310, config: isHasty ? .hastyEndless : .brokenEndless)
        func coming() -> Branch? {
            organism.branches.first { $0.isHeirOfItsMother && $0.parent != nil && organism.witheringFront(on: $0) > -15 && organism.witheringFront(on: $0) < -12 }
        }
        while coming() == nil, organism.time < 4500 { organism.advance(ticks: 8) }
        let heir = try #require(coming()), renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice())), builder = SceneBuilder()
        builder.renewal = .max
        (renderer.profile.width, renderer.profile.height) = (width, height)
        // The lamps along the margins of living webs beyond the end are points of light, and are meant to be: they are lit in one life, where nothing is said of glitter.
        let hasLamps = seed == 1 && !isHasty
        if !hasLamps { renderer.look.sheets.rimGlow = 0 }
        try renderer.apply(builder.delta(from: organism))
        // From behind, and a little from the side.
        let base = heir.sample(at: 3), girth = heir.soundRadius(at: 5), out = simd_normalize(0.75 * base.frame.normal - base.frame.tangent)
        let pose = CameraPose(position: base.position + 7 * girth * out, forward: -out, up: base.frame.binormal, fovY: 0.6, focusDistance: 7 * girth, aperture: 0)

        /// Points that change strongly from one tick to the next, and those within the end that are far brighter than all around them.
        let ring = [-2 * width - 2, -2 * width, -2 * width + 2, -2, 2, 2 * width - 2, 2 * width, 2 * width + 2]
        /// While the end opens: the brightest square of 2 by 2 points near the middle of its mouth, from when it is dark there. A single point is no pane of skin.
        /// And how many points about the mouth flash up or go out for less than 6 ticks, from when the closed end has sunk in: as it does the strands on it slide by.
        var inside: Float?, flashes = 0, before: [[Float]] = []
        let right = simd_cross(pose.forward, pose.up)
        /// Where the middle of the mouth is in the picture.
        func mouth(front: Double, room: Double) -> SIMD2<Double> {
            let way = heir.sample(at: max(front + 0.6 * room, 0)).position - pose.position, ahead = simd_dot(way, pose.forward) * tan(pose.fovY / 2)
            return 0.5 * SIMD2(Double(width) + Double(height) * simd_dot(way, right) / ahead, Double(height) * (1 - simd_dot(way, pose.up) / ahead))
        }
        var changes: [Int] = [], glitter: [Int] = [], last: [Float] = [], release: Int?
        while organism.witheringFront(on: heir) < 5, changes.count < 2500 {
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
            let front = organism.witheringFront(on: heir), room = Double(EndRoom(of: heir, front: front, in: organism).values.max())
            if front > -0.75 * room, front < 0.3 * room {
                let middle = mouth(front: front, room: room)
                var brightest: Float = 0
                for y in max(Int(middle.y) - 50, 0)..<min(Int(middle.y) + 51, height) {
                    for x in max(Int(middle.x) - 50, 0)..<min(Int(middle.x) + 51, width) {
                        let here = y * width + x, now = light[here]
                        if simd_distance(SIMD2(Double(x), Double(y)), middle) < 8 {
                            for (i, j) in [(1, width), (-1, width), (1, -width), (-1, -width)] { brightest = max(brightest, min(now, light[here + i], light[here + j], light[here + i + j])) }
                        }
                        guard front > -0.375 * room, front < 0, before.count == 6, abs(now - before[0][here]) <= 12 else { continue }
                        let between = before[1...].map { $0[here] }, (low, high) = (min(now, before[0][here]), max(now, before[0][here]))
                        if between.max()! > high + 25 || between.min()! < low - 25 { flashes += 1 }
                    }
                }
                if inside != nil || brightest < 20 { inside = max(inside ?? 0, brightest) }
            }
            before = before.suffix(5) + [light]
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
        print("seed \(seed)\(isHasty ? ", hasty" : ""): most \(shares[most]) times its surroundings at tick \(most), \(inside ?? -1) within the hollow, \(flashes) flashes, release at \(release ?? -1)")
        #expect(shares[most] < 4, "tick \(most) changes \(changes[most]) points, \(shares[most]) times as many as those around it")
        #expect(hasLamps || glitter.max()! == 0)
        #expect(try #require(inside) < 28)
        #expect(flashes < mostFlashes)
    }
}
