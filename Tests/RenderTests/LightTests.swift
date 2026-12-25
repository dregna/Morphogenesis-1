import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// Light from within: how far it is seen, and what it makes of buds and folds.
extension RenderTests {
    /// What a renderer shows of an organism, as linear light: red, green and blue of each pixel.
    private func light(of organism: Organism, _ renderer: Renderer, from pose: CameraPose, lamp: SIMD3<Double> = noon, look: LookConfig) throws -> [SIMD3<Float>] {
        renderer.look = look
        let bytes = [UInt8](try Offscreen.render(renderer, pose: pose, light: lamp, simTime: organism.time).dataProvider!.data! as Data)
        return (0..<bytes.count / 4).map { pixel -> SIMD3<Float> in
            let red = UInt32(bytes[4 * pixel + 2]), green = UInt32(bytes[4 * pixel + 1]), blue = UInt32(bytes[4 * pixel])
            return LookConfig.color(red << 16 | green << 8 | blue)
        }
    }

    private func renderer(of organism: Organism) throws -> Renderer {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        var profile = RenderProfile.interactive
        (profile.width, profile.height) = (480, 270)
        renderer.profile = profile
        try renderer.apply(SceneBuilder().delta(from: organism))
        return renderer
    }

    /// Nothing but light that the body makes itself, in clear dark.
    private var ownLight: LookConfig {
        var look = LookConfig()
        (look.light.key, look.light.rim, look.light.ambientLow, look.light.ambientHigh) = (.zero, .zero, .zero, .zero)
        (look.atmosphere.deep, look.atmosphere.haze, look.atmosphere.shaft) = (.zero, .zero, .zero)
        look.film.grain = 0
        return look
    }

    /// The largest fans, each seen broadside.
    private func fans(of organism: Organism, _ count: Int) -> [CameraPose] {
        organism.fans.filter { $0.vitality > 0.5 }.sorted { $0.reach * $0.root.length > $1.reach * $1.root.length }.prefix(count).compactMap { fan in
            guard let limb = organism.branch(id: fan.branch) else { return nil }
            func at(_ u: Double, _ v: Double) -> SIMD3<Double> { fan.point(along: u, out: v, on: limb) }
            let middle = at(0.5, 0.6), size = simd_distance(at(0.2, 0.9), at(0.8, 0.9)) + fan.reach
            let normal = simd_normalize(simd_cross(at(0.7, 0.6) - at(0.3, 0.6), at(0.5, 0.9) - at(0.5, 0.3)))
            return CameraPose(position: middle + 1.6 * size * normal, forward: -normal, up: simd_normalize(simd_cross(normal, abs(normal.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 0, 1))), fovY: 0.6,
                              focusDistance: 1.6 * size, aperture: 0)
        }
    }

    /// Haze counts by the distance in focus. So the same view with the focus nearer is the same tissue farther away, pixel by pixel.
    /// The light spread out beneath the skin of limbs goes with the skin, so that limbs sink into the dark behind the films that hang from them.
    @Test(.enabled(if: hasGPU, noGPU)) func farFilmsKeepTheirLight() throws {
        let organism = grown(seed: 4, to: 700), renderer = try renderer(of: organism)
        var own = ownLight, beneath = ownLight
        (own.glow.innerWarmth, own.glow.undertow) = (0, 0)
        // Only what lies beneath the skin, and no sheet that shines before it.
        (beneath.glow.strength, beneath.glow.glimmer, beneath.film.bloom) = (0, 0, 0)
        var lit = LookConfig()
        // No light that a body makes, nor any that comes through a film from behind.
        (lit.glow.strength, lit.glow.innerWarmth, lit.glow.undertow, lit.glow.glimmer, lit.sheets.glow) = (0, 0, 0, 0, 0)
        (lit.atmosphere.deep, lit.atmosphere.haze, lit.atmosphere.shaft) = (.zero, .zero, .zero)
        func total(_ pose: CameraPose, _ times: Double, _ look: LookConfig) throws -> Float {
            var pose = pose
            pose.focusDistance /= times
            return try light(of: organism, renderer, from: pose, look: look).reduce(0) { $0 + $1.x }
        }
        let views = fans(of: organism, 4)
        #expect(views.count == 4)
        for view in views {
            let near = try total(view, 1, own), shares = try [2.0, 3, 5].map { try total(view, $0, own) / near }
            #expect(near > 50, "\(near)")
            // It fades, or there would be no depth in it, but at three times the distance the better part of what one is to see is left.
            #expect(shares[0] < 0.95 && shares[1] < shares[0] && shares[2] < shares[1], "\(shares)")
            #expect(shares[1] > 0.4 && shares[2] > 0.2, "\(shares)")
            // What is only shone upon goes into the haze as ever.
            let faded = try total(view, 3, lit) / total(view, 1, lit)
            #expect(faded < 0.4 && faded < 0.7 * shares[1], "\(faded)")
        }
        // A film with the lamp behind it is a lantern. What comes through is what it has more than one that lets nothing through.
        var shut = LookConfig()
        (shut.atmosphere.deep, shut.atmosphere.haze, shut.atmosphere.shaft) = (.zero, .zero, .zero)
        // A weak lamp and nothing else, so that the film of the picture is far from full and twice the light is twice as bright.
        shut.light.key *= 0.4
        (shut.light.rim, shut.light.ambientLow, shut.light.ambientHigh) = (.zero, .zero, .zero)
        (shut.glow.strength, shut.glow.innerWarmth, shut.glow.undertow, shut.glow.glimmer, shut.film.bloom, shut.film.grain) = (0, 0, 0, 0, 0, 0)
        let open = shut
        shut.sheets.glow = 0
        func through(_ times: Double) throws -> Float {
            try views.reduce(0) { sum, view in
                var pose = view
                pose.focusDistance /= times
                let lamp = simd_normalize(view.forward + 0.2 * view.up)
                let pictures = try [open, shut].map { try light(of: organism, renderer, from: pose, lamp: lamp, look: $0).reduce(0) { $0 + $1.x } }
                return sum + pictures[0] - pictures[1]
            }
        }
        let bare = try through(1), share = try through(3) / bare
        #expect(bare > 200, "\(bare)")
        #expect(share > 0.5 && share < 0.95, "through films: \(share)")
        renderer.profile.hasSheets = false
        let sunk = try total(views[0], 3, beneath) / total(views[0], 1, beneath)
        #expect(sunk < 0.35, "\(sunk)")
    }

    /// What shines keeps its hue, however far off it is. Distance counts by the focus, so else all that lies behind would change colour as the eye
    /// looks at something nearer.
    @Test(.enabled(if: hasGPU, noGPU)) func farLightKeepsItsHue() throws {
        var frame = FrameUniforms()
        frame.forward = SIMD4(0, 0, -1, 0)
        frame.focusDistance = 2
        let ember = LookConfig().glow.ember, places = [0.5, 5, 10, 20].map { SIMD4<Float>(0, 0, -2 * $0, 0) }
        func left(_ channel: String) throws -> [Float] {
            try work(out: "Air air = airTo(p.xyz, frame, look); found = float2((throughAir(float3(0), look.ember.rgb, air) - throughAir(float3(0), float3(0), air)).\(channel), 0);",
                     for: places, frame: frame).map(\.x)
        }
        let found = try [left("r"), left("g"), left("b")]
        for (channel, own) in zip(found, [ember.x, ember.y, ember.z]) {
            #expect(abs(channel[0] / own - 1) < 1e-3)
            for i in 1..<places.count {
                let share = channel[i] / own, red = found[0][i] / ember.x
                #expect(share > 0.08 && share < 1, "\(share)")
                #expect(abs(share / red - 1) < 0.02, "at \(places[i].z / -2) times the focus \(share) is left, and of red \(red)")
            }
        }
    }

    /// A bud goes on where its limb ends: it lies along the axis of that and comes out of its skin nearly parallel to it, so that no strand has a
    /// kink there. Then it swells once and draws to a point.
    @Test(.enabled(if: hasGPU, noGPU)) func budsHaveNoRing() throws {
        let reader = try SheetReader(device: #require(MTLCreateSystemDefaultDevice())), organism = grown(seed: 4, to: 700)
        try reader.take(organism)
        let growing = Array(reader.renderer.store.limbs.filter { min($0.record.life.growing, $0.record.life.glow) > 0.8 }.prefix(40))
        #expect(growing.count > 10)
        let curls = try reader.strands(growing.map { StrandItem(owner: UInt32($0.index), kind: StrandItem.curl, index: 0, share: 1) }, points: 64)
        for (limb, curl) in zip(growing, curls) {
            let points = Array(curl), branch = organism.branch(id: limb.id)!, girth = Float(branch.tissueRadius(at: branch.length))
            let tip = points.indices.last { points[$0].along <= points[0].tone + 1e-6 }!, widest = points.indices[tip...].max { points[$0].radius < points[$1].radius }!
            #expect(points[widest].radius < 1.5 * girth, "\(points[widest].radius / girth) of \(limb.id)")
            let drawn = try reader.limbs(points.map { SIMD4(Float(limb.index), max(points[0].tone - $0.along, 0), 0, 0) })
            func turn(_ a: StrandPoint, _ b: StrandPoint) -> Double {
                let (a, b) = (SIMD3(Double(a.forth.x), Double(a.forth.y), Double(a.forth.z)), SIMD3(Double(b.forth.x), Double(b.forth.y), Double(b.forth.z)))
                return acos(min(simd_dot(simd_normalize(a), simd_normalize(b)), 1))
            }
            let neck = (tip...widest).min { points[$0].radius < points[$1].radius }!
            // Within the limb it never stands off its skin, and the slope between them is that of a kink of three and a half degrees.
            for index in 0..<tip {
                let (a, b) = (points[index], points[index + 1]), off = (b.radius - drawn[index + 1].w) - (a.radius - drawn[index].w)
                let place = SIMD3(Float(b.place.vector.x), Float(b.place.vector.y), Float(b.place.vector.z)), axis = SIMD3(drawn[index + 1].x, drawn[index + 1].y, drawn[index + 1].z)
                #expect(simd_distance(place, axis) < 0.03 * girth, "\(limb.id): \(simd_distance(place, axis) / girth)")
                #expect(abs(b.radius / drawn[index + 1].w - 1) < 0.12, "\(limb.id): \(b.radius / drawn[index + 1].w)")
                #expect(abs(off / max(b.along - a.along, 1e-6)) < 0.06, "\(limb.id): \(off / max(b.along - a.along, 1e-6))")
            }
            // Beyond that there is no corner either.
            for index in max(tip - 1, 1)..<widest {
                let (a, b, c) = (points[index - 1], points[index], points[index + 1])
                let slopes = ((b.radius - a.radius) / max(b.along - a.along, 1e-6), (c.radius - b.radius) / max(c.along - b.along, 1e-6))
                #expect(abs(slopes.1 - slopes.0) < 0.12, "\(limb.id): \(slopes)")
                #expect(turn(b, c) < 0.12, "\(limb.id): \(turn(b, c))")
            }
            // From the neck, which a limb that tapers has at its end, it rises, and from the widest place it falls.
            for index in points.indices.dropLast() {
                let (a, b) = (points[index], points[index + 1]), rise = b.radius - a.radius, slope = rise / max(b.along - a.along, 1e-6)
                if index >= neck { #expect(index < widest ? rise > -1e-6 : rise < 1e-6, "\(limb.id), \(index)") }
                // Never so steep as to be a bead on a thread.
                if index >= widest { #expect(slope > -0.8, "\(limb.id): \(slope)") }
            }
        }
    }

    /// What is white throws back as much blue as red.
    private func isWhite(_ color: SIMD3<Float>) -> Bool { color.z > 0.62 && color.z > 0.72 * color.x }

    @Test(.enabled(if: hasGPU, noGPU)) func budsAreNoWhiteBeads() throws {
        let organism = grown(seed: 4, to: 700), renderer = try renderer(of: organism)
        // Without the hairs around it, and what glows at their ends.
        var look = LookConfig()
        (look.filaments.sprayGirth, look.filaments.beadLight, look.film.bloom) = (0, 0, 0)
        let growing = organism.branches.filter { $0.state == .growing && $0.glow > 0.8 && $0.scale > 0.15 }.prefix(12)
        #expect(growing.count > 5)
        var white = 0, warm = 0
        for limb in growing {
            let end = limb.sample(at: limb.length).position, ahead = simd_normalize(end - limb.sample(at: max(limb.length - 0.3 * limb.scale, 0)).position)
            let girth = limb.tissueRadius(at: limb.length), side = simd_normalize(simd_cross(ahead, abs(ahead.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)))
            let target = end + girth * ahead, distance = 20 * girth
            // From the lamp's side.
            let out = simd_normalize(noon - simd_dot(noon, ahead) * ahead + 0.01 * side)
            let pose = CameraPose(position: target + distance * out, forward: -out, up: ahead, fovY: 0.3, focusDistance: distance, aperture: 0)
            let found = try light(of: organism, renderer, from: pose, look: look)
            // The middle of the picture, three girths high and two wide.
            for y in 65..<205 { for x in 195..<285 {
                let color = found[y * 480 + x]
                if isWhite(color) { white += 1 }
                if color.x > 0.2 && color.x > 1.8 * color.z { warm += 1 }
            } }
        }
        #expect(warm > 3000, "\(warm)")
        #expect(white < warm / 20, "\(white) white, \(warm) warm")
    }

    /// In full light, straight from in front.
    @Test(.enabled(if: hasGPU, noGPU)) func litFoldsKeepTheirWarmth() throws {
        let organism = grown(seed: 4, to: 700), renderer = try renderer(of: organism)
        var sheets = 0, white = 0, bright = 0, folds: [SIMD3<Float>] = []
        var without = renderer.profile
        without.hasSheets = false
        let with = renderer.profile
        for view in fans(of: organism, 8) {
            let lamp = simd_normalize(-view.forward + 0.3 * view.up)
            renderer.profile = without
            let bare = try light(of: organism, renderer, from: view, lamp: lamp, look: LookConfig())
            renderer.profile = with
            let full = try light(of: organism, renderer, from: view, lamp: lamp, look: LookConfig())
            for (a, b) in zip(bare, full) where simd_distance(a, b) > 0.15 {
                sheets += 1
                if isWhite(b) { white += 1 }
                if b.x > 0.45 { bright += 1 }
                folds.append(b)
            }
        }
        #expect(sheets > 20_000, "\(sheets)")
        #expect(white < sheets / 200, "\(white) white of \(sheets)")
        // Yet they are bright.
        #expect(bright > sheets / 4, "\(bright) bright of \(sheets)")
        // The brightest hundredth of all: warm, and not all alike, or there would be no structure in it.
        let best = folds.sorted { $0.sum() > $1.sum() }.prefix(folds.count / 100), mean = best.reduce(.zero, +) / Float(best.count)
        #expect(mean.z < 0.6 * mean.x, "\(mean)")
        #expect(mean.x > 0.6, "\(mean)")
    }

    /// Far behind what shades it a place is darker on all sides, but not close behind it, nor in the open.
    @Test(.enabled(if: hasGPU, noGPU)) func limbsFarAboveMakeARoof() throws {
        let found = try work(out: "found = float2(underRoof({ p.x, p.y }, look), 0);",
                             for: [SIMD4(0, 0.3, 0, 0), SIMD4(0, 4, 0, 0), SIMD4(0, 20, 0, 0), SIMD4(1, 20, 0, 0), SIMD4(1, 1e6, 0, 0), SIMD4(0.6, 1e6, 0, 0)]).map(\.x)
        #expect(found[0] == 1 && found[3] == 1 && found[4] == 1 && found[5] == 1, "\(found)")
        #expect(found[1] < 1 && found[2] < found[1] && found[2] > 0.3, "\(found)")
    }
}
