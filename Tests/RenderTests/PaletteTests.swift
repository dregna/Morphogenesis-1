import CoreGraphics
import Foundation
import Metal
import MorphoCamera
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

extension RenderTests {
    @Test func palettesAreFoundByName() {
        #expect(Palette.usual == .ivoryAmber && Palette.allCases.count == 5)
        #expect(Palette.allCases.map(\.title) == ["Ivory and Amber", "Moonlit Pearl", "Deep Sea", "Rose and Copper", "Living Opal"])
        // These stand in saves: never change one.
        #expect(Palette.allCases.map(\.rawValue) == ["ivoryAmber", "moonlitPearl", "deepSea", "roseCopper", "livingOpal"])
        for palette in Palette.allCases {
            for name in [palette.rawValue, palette.title, palette.title.lowercased().replacingOccurrences(of: " ", with: "-")] { #expect(Palette(named: name) == palette, "\(name)") }
            #expect(!palette.help.isEmpty && palette.swatch.count >= 3)
        }
        for name in ["", "neon", "ivory", "deep"] { #expect(Palette(named: name) == nil) }
    }

    /// The usual one is the look that has always been.
    @Test func theUsualPaletteIsTheUsualLook() {
        #expect(Palette.ivoryAmber.look == LookConfig())
        let uniforms = LookUniforms(LookConfig())
        #expect(uniforms.variety == 0 && uniforms.wet == 0 && uniforms.shaft == uniforms.haze)
    }

    /// Nothing in a palette is out of bounds, so that nothing has to be put right before it is drawn.
    @Test(arguments: Palette.allCases) func everyValueOfAPaletteIsSound(palette: Palette) {
        func numbers(_ uniforms: LookUniforms) -> [Float] { withUnsafeBytes(of: uniforms) { Array($0.bindMemory(to: Float.self)) } }
        let look = palette.look, given = numbers(LookUniforms(raw: look))
        #expect(given.allSatisfy(\.isFinite) && given == numbers(LookUniforms(look)))
        for path in LookConfig.colors {
            let color = look[keyPath: path]
            #expect(color.min() >= 0 && color.max() <= 4 && color.max() > 0, "\(path)")
        }
        for color in [look.tissue.pearl, look.tissue.ivory, look.tissue.champagne, look.tissue.gold, look.tissue.amber, look.tissue.bronze] { #expect(color.max() <= 1) }
        #expect(look.atmosphere.deep.max() < 0.03 && look.atmosphere.haze.max() < 0.1, "all around it is dark")
    }

    /// SPEC 11: what is old is darker than what is new, and what lies between the strands darker still. That is what tells of age and depth in any colour.
    @Test(arguments: Palette.allCases) func ageAndDepthDarkenInEveryPalette(palette: Palette) {
        let tissue = palette.look.tissue, usual = LookConfig().tissue
        func light(_ color: SIMD3<Float>) -> Float { simd_dot(color, SIMD3(0.2126, 0.7152, 0.0722)) }
        #expect(light(tissue.pearl) > 1.05 * light(tissue.ivory) && light(tissue.ivory) > 1.2 * light(tissue.champagne))
        #expect(light(tissue.champagne) > light(tissue.gold) && light(tissue.gold) > light(tissue.amber) && light(tissue.amber) > 1.5 * light(tissue.bronze))
        #expect(tissue.aging >= 0.8 * usual.aging && tissue.matureAge == usual.matureAge && tissue.oldAge == usual.oldAge)
    }

    /// They bear on colour and light only. The weave, the forms of sheets and hairs, and the beat of the crests are the organism's own, and would leap.
    @Test func palettesDifferOnlyInWhatFades() {
        for from in Palette.allCases {
            for to in Palette.allCases where from != to {
                var look = from.look
                let goal = to.look
                #expect(look != goal)
                #expect(LookConfig.colors.filter { look[keyPath: $0] != goal[keyPath: $0] }.count > 15, "\(from) and \(to)")
                for path in LookConfig.colors { look[keyPath: path] = goal[keyPath: path] }
                for path in LookConfig.strengths { look[keyPath: path] = goal[keyPath: path] }
                #expect(look == goal, "\(from) and \(to)")
                #expect(from.look.skin == goal.skin && from.look.glow.crestSpacing == goal.glow.crestSpacing && from.look.glow.crestSpeed == goal.glow.crestSpeed)
            }
        }
    }

    @Test func aFileOfALookActsOnTopOfAPalette() throws {
        let file = Data(#"{"film":{"bloom":1},"spectrum":{"second":[1,0.5,0.25]}}"#.utf8)
        var wanted = Palette.livingOpal.look
        (wanted.film.bloom, wanted.spectrum.second) = (1, SIMD3(1, 0.5, 0.25))
        #expect(try Palette.livingOpal.look.changed(by: file) == wanted)
        #expect(throws: DecodingError.self) { try Palette.livingOpal.look.changed(by: Data(#"{"spectrum":{"fifth":1}}"#.utf8)) }
        for palette in Palette.allCases { #expect(try JSONDecoder().decode(LookConfig.self, from: JSONEncoder().encode(palette.look)) == palette.look) }
    }

    @Test func colorsGoThereAndBackThroughTheEye() {
        for color in Palette.allCases.flatMap({ palette in LookConfig.colors.map { palette.look[keyPath: $0] } }) {
            #expect(simd_distance(Oklab(color).color, color) < 2e-3 * max(simd_length(color), 0.01))
        }
        #expect(abs(Oklab(SIMD3(1, 1, 1)).light - 1) < 1e-3 && simd_length(Oklab(SIMD3(1, 1, 1)).cast) < 1e-3)
    }

    // MARK: Pictures

    private func pixels(_ image: CGImage) -> [UInt8] { [UInt8](image.dataProvider!.data! as Data) }

    /// From outside, and close to the largest fan, where there is film, lace, threads, hairs and beads.
    private func views(of organism: Organism) -> [CameraPose] {
        let places = organism.branches.map { $0.sample(at: 0.5 * $0.length).position }, middle = places.reduce(.zero, +) / Double(places.count)
        let reach = places.map { simd_distance($0, middle) }.max()!
        func view(_ target: SIMD3<Double>, _ distance: Double) -> CameraPose {
            CameraPose(position: target + SIMD3(0, 0, distance), forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0), fovY: 0.8, focusDistance: distance, aperture: 0.016 * distance)
        }
        let fan = organism.fans.max { $0.reach(at: 0.5) < $1.reach(at: 0.5) }!, limb = organism.branch(id: fan.branch)!
        return [view(middle, 2.6 * reach), view(fan.point(along: 0.5, out: 0.6, on: limb), 4 * fan.reach(at: 0.5))]
    }

    private func pictures(of organism: Organism, _ palettes: [Palette], _ kinds: [RenderProfile.Kind], size: (Int, Int) = (320, 180)) throws -> [[[UInt8]]] {
        let renderer = try Renderer(device: #require(MTLCreateSystemDefaultDevice()))
        try renderer.apply(SceneBuilder().delta(from: organism))
        return try palettes.map { palette in
            renderer.look = palette.look
            return try kinds.flatMap { kind in
                renderer.profile = .named(kind)
                (renderer.profile.width, renderer.profile.height) = size
                return try views(of: organism).map { pixels(try Offscreen.render(renderer, pose: $0, light: noon, simTime: organism.time)) }
            }
        }
    }

    /// The very bytes that the program drew before there were palettes (3277d9f). They hold for one kind of GPU and one version of its driver, so
    /// elsewhere this says nothing.
    ///
    /// After an update of the system take them again from what is known to draw alike: check out the last commit that changed the prints (or a
    /// later one for which it ran and passed), into a folder of its own, set the new version of the system there in the line below, and run
    /// `scripts/test.sh --filter theUsualPictureIsWhatItHasAlwaysBeen`. If it fails, its message begins with the prints it found: copy these to
    /// here, and the version in any case. Then this must pass with the present code. Never copy what the present code itself has made,
    /// unless the usual picture was changed by intent: `docs/VISUAL-REVIEW.md` says when and why.
    static let isWhereItWasDrawn: Bool = {
        var version = [CChar](repeating: 0, count: 64), size = 64
        sysctlbyname("kern.osrelease", &version, &size, nil, 0)
        return MTLCreateSystemDefaultDevice()?.name == "AMD Radeon Pro 5300" && String(cString: version) == "25.6.0"
    }()

    @Test(.enabled(if: isWhereItWasDrawn, "the bytes were taken down on another GPU or system")) func theUsualPictureIsWhatItHasAlwaysBeen() throws {
        let organism = grown(seed: 1, to: 400)
        let prints = try pictures(of: organism, [.ivoryAmber], RenderProfile.Kind.allCases)[0].map { picture in
            String(picture.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16)
        }
        #expect(prints == ["c46aa2d52d3f7015", "5be712bdd1229a67", "95789d6e99992f92", "329360960201fdfa", "e138fa1aa700b6bb", "dcd84e9528b17c73"])
    }

    /// At a glance: over the whole picture, and in what is not background.
    @Test(.enabled(if: hasGPU, noGPU)) func palettesAreToldApartAndHarmNothing() throws {
        let organism = grown(seed: 1, to: 400), untouched = grown(seed: 1, to: 400), digest = organism.stateDigest()
        let found = try pictures(of: organism, Palette.allCases, [.interactive])
        #expect(organism.stateDigest() == digest)
        func linear(_ byte: UInt8) -> Float { LookConfig.color(UInt32(byte)).z }
        func mean(_ picture: [UInt8]) -> Oklab {
            var sum = SIMD3<Float>.zero
            for i in stride(from: 0, to: picture.count, by: 4) { sum += SIMD3(linear(picture[i + 2]), linear(picture[i + 1]), linear(picture[i])) }
            return Oklab(sum / Float(picture.count / 4))
        }
        for view in 0..<2 {
            let means = found.map { mean($0[view]) }
            for i in means.indices {
                #expect(means[i].light > 0.12 && means[i].light < 0.75, "\(Palette.allCases[i]) \(means[i])")
                for j in 0..<i {
                    let far = simd_length(SIMD3(means[i].light - means[j].light, means[i].cast.x - means[j].cast.x, means[i].cast.y - means[j].cast.y))
                    #expect(far > 0.02, "\(Palette.allCases[j]) and \(Palette.allCases[i]), view \(view): \(far)")
                }
            }
        }
        // And it lives on as if nobody had looked.
        organism.advance(ticks: 100)
        untouched.advance(ticks: 100)
        #expect(organism.stateDigest() == untouched.stateDigest())
    }
}
