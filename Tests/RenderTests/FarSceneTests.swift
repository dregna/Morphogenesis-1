import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import TestLives
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// What is drawn of a body that has gone three million units on its way, as it does in a year, beside the same body near the origin.
extension RenderTests {
    /// The body then lies across a corner of the blocks in which places are kept.
    private var shift: SIMD3<Double> { SIMD3(59, -27, 5) * 51_200 }

    private func pixels(_ image: CGImage) -> [UInt8] { [UInt8](image.dataProvider!.data! as Data) }

    /// The share of pixels of which a channel differs by more than 8 of 255, and the mean difference.
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> (far: Double, mean: Double) {
        var far = 0, sum = 0
        for pixel in stride(from: 0, to: a.count, by: 4) {
            let most = (0..<3).map { abs(Int(a[pixel + $0]) - Int(b[pixel + $0])) }
            sum += most.reduce(0, +)
            far += most.max()! > 8 ? 1 : 0
        }
        return (Double(far) / Double(a.count / 4), Double(sum) / Double(3 * a.count / 4))
    }

    @Test(.enabled(if: hasGPU, noGPU)) func theBodyLooksTheSameFarAway() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), shift = shift
        let lives = (0..<2).map { _ in grown(seed: 3, to: 800, config: .hastyEndless) }
        lives[1].move(by: shift)
        let builders = [SceneBuilder(), SceneBuilder()], renderers = try (0..<2).map { _ in try Renderer(device: device) }
        for renderer in renderers {
            renderer.profile = .interactive
            (renderer.profile.width, renderer.profile.height) = (640, 360)
        }
        let world = WorldView(of: lives[0]), stout = lives[0].branches.filter { $0.isLiving && $0.length > 10 }.max { $0.radius < $1.radius }!
        let middle = stout.sample(at: 0.6 * stout.length), fan = try #require(lives[0].fans.max { $0.reach < $1.reach })
        let sheet = fan.point(along: 0.5, out: 0.5, on: lives[0].branch(id: fan.branch)!)
        func pose(_ place: SIMD3<Double>, _ distance: Double) -> CameraPose {
            CameraPose(position: place + distance * simd_normalize(SIMD3(0.4, 0.3, 1)), forward: -simd_normalize(SIMD3(0.4, 0.3, 1)), up: SIMD3(0, 1, 0), fovY: 0.7, focusDistance: distance, aperture: 0.02 * distance)
        }
        let views = [("whole", pose(world.center, 2.6 * world.radius)), ("near", pose(middle.position, 5 * middle.radius)), ("sheet", pose(sheet, 3 * fan.size))]
        for round in 0..<2 {
            for index in 0..<2 {
                let delta = builders[index].delta(from: lives[index])
                #expect((delta.base == nil) == (round == 0))
                try renderers[index].apply(delta)
            }
            for (name, view) in views {
                var there = view
                there.position += shift
                let a = pixels(try Offscreen.render(renderers[0], pose: view, light: noon, simTime: lives[0].time))
                let b = pixels(try Offscreen.render(renderers[1], pose: there, light: noon, simTime: lives[1].time)), apart = difference(a, b)
                print("far picture \(name), \(round): \(100 * apart.far)% of pixels by more than 8, mean \(apart.mean)")
                #expect(apart.far < 0.0001 && apart.mean < 0.002, "\(name): \(apart)")
                #expect(a.max()! > 150)
            }
            // It grows on, and what has changed is sent alone.
            for life in lives { life.advance(ticks: 60) }
        }
    }

    /// The colours of living light go on changing however long the way through a body is, evenly, and the first stretch is as it was.
    @Test(.enabled(if: hasGPU, noGPU)) func coloursGoOnChangingHoweverLongTheWay() throws {
        let look = Palette.livingOpal.look, way = look.spectrum.way, step: Float = 5
        // A limb that is of no family, neither weak nor strong.
        let hues = try work(out: "LimbFlow limb = {}; limb.reach = 1; limb.vigor = limb.ownVigor = 0.5f; found.x = hueAt(limb, 0, p.x, look);",
                            for: (0..<2000).map { SIMD4(Float($0) * step, 0, 0, 0) }, look: look).map(\.x)
        for (index, hue) in hues.enumerated() where Float(index) * step <= 2 * way { #expect(abs(hue - (1 - exp(-Float(index) * step / way))) < 1e-6) }
        for first in stride(from: 0, to: hues.count - 200, by: 50) {
            let some = hues[first..<first + 200]
            #expect(some.max()! - some.min()! > 0.5, "from \(Float(first) * step) on")
        }
        #expect(zip(hues, hues.dropFirst()).allSatisfy { abs($0 - $1) < 1.05 * step / way } && hues.allSatisfy { (0...1).contains($0) })
    }

    /// A year on the way through the body is millions of units long. Light still goes along it evenly, and hues belong to the same places as if they were worked out
    /// from the founder on.
    @Test(.enabled(if: hasGPU, noGPU)) func lightGoesOnEvenlyAfterAYear() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), organism = grown(seed: 3, to: 500, config: .hastyEndless), look = Palette.livingOpal.look
        let beats = Double(LookUniforms(look).crestSpacing)
        var fractions: [[Float]] = [], hues: [[Float]] = [], starts: [Double] = []
        // The course of crests is uneven in a way that comes again after this.
        let turns = 500 * 2000 * Double.pi
        for path in [0, turns] {
            organism.move(by: .zero, path: path)
            let renderer = try Renderer(device: device)
            renderer.look = look
            try renderer.apply(SceneBuilder().delta(from: organism))
            let frame = renderer.view(nearPose, simTime: organism.time, x: 0, y: 0, width: 64, height: 64).0
            let places = renderer.store.limbs.prefix(200).flatMap { limb in (0..<20).map { SIMD4(Float(limb.index), Float($0) * 0.05 * limb.record.length, 0, 0) } }
            let found = try work(out: "uint i = uint(p.x); float path = flowAt(flows[i], p.y).path; found = float2(crestPhase(path, frame.beatPart, look), hueAt(flows[i], p.y, path, look));",
                                 for: places, frame: frame, of: renderer, look: look)
            fractions.append(found.map { $0.x - $0.x.rounded(.down) })
            hues.append(found.map(\.y))
            starts.append(path)
        }
        let late = Float((turns / beats).truncatingRemainder(dividingBy: 1))
        let strays = zip(fractions[0], fractions[1]).map { abs(remainder($0 - late - $1, 1)) }
        #expect(strays.max()! < 1e-3, "\(strays.max()!) of the way between two crests")
        // Along one limb they change as evenly as before.
        for limb in 0..<200 {
            let along = hues[1][20 * limb..<20 * limb + 20], before = hues[0][20 * limb..<20 * limb + 20]
            let leap = zip(along, along.dropFirst()).map { abs($0 - $1) }.max()!, usual = zip(before, before.dropFirst()).map { abs($0 - $1) }.max()!
            #expect(leap < usual + 0.02)
        }
        #expect(hues[1].max()! - hues[1].min()! > 0.2)
    }

    /// A scene's origin goes along with the body in good time, and where that begins it stays where it always was.
    @Test func theOriginOfASceneGoesAlong() {
        let organism = grown(seed: 1, to: 60), builder = SceneBuilder(), first = builder.delta(from: organism)
        #expect(first.origin == SceneOrigin())
        organism.move(by: SIMD3(3800, 0, 0), path: 12_000)
        #expect(builder.delta(from: organism).base != nil)
        organism.move(by: SIMD3(400, 0, 0))
        let next = builder.delta(from: organism)
        #expect(next.base == nil && next.origin.place == SIMD3(4096, 0, 0) && next.origin.path == SceneOrigin.turn)
        organism.move(by: .zero, path: 7000)
        #expect(builder.delta(from: organism).origin.path == 3 * SceneOrigin.turn)
        #expect(builder.forms.values.allSatisfy { form in form.bounds.leaves.allSatisfy { simd_length($0.center) < 1000 } })
    }
}
