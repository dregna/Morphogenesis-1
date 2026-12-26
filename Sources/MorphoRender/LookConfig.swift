import Foundation
import simd

/// How the organism is presented: its material, its light, the air around it and the lens. None of
/// it bears on the organism. Colours are linear; `LookConfig.color` turns the codes of SPEC section 11 into such.
///
/// What stands here is `Palette.ivoryAmber`, the usual one. The other palettes are in `Palette.swift`.
///
/// Of a saved look, what is missing has its default. What is not known is an error.
public struct LookConfig: Codable, Equatable {
    public var skin = Skin()
    public var tissue = Tissue()
    public var light = Light()
    public var glow = Glow()
    public var atmosphere = Atmosphere()
    public var film = Film()
    public var hairs = Hairs()
    public var sheets = Sheets()
    public var filaments = Filaments()
    public var spectrum = Spectrum()

    public init() {}

    public init(from decoder: Decoder) throws {
        self = try LookConfig().changed(by: decoder.singleValueContainer().decode([String: [String: Setting]].self), at: decoder.codingPath)
    }

    /// This look with what a file of a look says. What that leaves out stays as it is here.
    public func changed(by file: Data) throws -> LookConfig { try changed(by: JSONDecoder().decode([String: [String: Setting]].self, from: file), at: []) }

    private func changed(by given: [String: [String: Setting]], at codingPath: [CodingKey]) throws -> LookConfig {
        var all = try JSONDecoder().decode([String: [String: Setting]].self, from: JSONEncoder().encode(self))
        for (part, settings) in given {
            for (name, setting) in settings where all[part]?[name] == nil || all[part]?[name]?.count != setting.count {
                let problem = all[part] == nil ? "there is no \"\(part)\"" : all[part]?[name] == nil ? "there is no \"\(name)\" in \"\(part)\""
                    : "\"\(name)\" in \"\(part)\" takes \(all[part]![name]!.count == 1 ? "one number" : "three numbers")"
                throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: problem))
            }
            if all[part] == nil {
                throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "there is no \"\(part)\""))
            }
            all[part]!.merge(settings) { $1 }
        }
        func part<Part: Decodable>(_ name: String) throws -> Part { try JSONDecoder().decode(Part.self, from: JSONEncoder().encode(all[name])) }
        var look = self
        look.skin = try part("skin")
        look.tissue = try part("tissue")
        look.light = try part("light")
        look.glow = try part("glow")
        look.atmosphere = try part("atmosphere")
        look.film = try part("film")
        look.hairs = try part("hairs")
        look.sheets = try part("sheets")
        look.filaments = try part("filaments")
        look.spectrum = try part("spectrum")
        return look
    }

    /// A number, or the three of a colour or direction.
    private enum Setting: Codable {
        case one(Float), three(SIMD3<Float>)

        var count: Int {
            if case .one = self { return 1 }
            return 3
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Float.self) { self = .one(number) } else { self = .three(try container.decode(SIMD3<Float>.self)) }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .one(let number): try container.encode(number)
            case .three(let numbers): try container.encode(numbers)
            }
        }
    }

    /// The weave of the strands, which is the detail of the surface.
    public struct Skin: Codable, Equatable {
        /// Strands around a limb of radius `strandRadius`.
        public var strandCount: Float = 64
        /// The radius at which `strandCount` holds.
        public var strandRadius: Float = 0.6
        /// The number of strands grows as this power of the radius.
        public var strandGrowth: Float = 0.4
        /// How far strands sway from the straight way, in their own widths.
        public var swayStrands: Float = 5
        /// Over what length they do so, in widths of a strand.
        public var swayLength: Float = 110
        /// How much strands gather into bundles: 0 not at all, 1 as far as they can.
        public var gather: Float = 0.42
        /// How far a limb swells as it breathes, as a share of its girth at the height of the deepest breath.
        public var swell: Float = 0.045
        /// Pores around a limb, whatever its girth.
        public var poreCount: Float = 16
        /// Length of a pore relative to its spacing around a limb of middling girth.
        public var poreLength: Float = 1.9
        /// Radius at which pores are half as open as on the stoutest limbs.
        public var poreGirth: Float = 0.8
        /// Seconds in which pores open.
        public var poreAge: Float = 400
        /// How far pores come in groups with whole tissue between them: 0 is evenly all over, like the pattern of a hide.
        public var poreGroups: Float = 0.92
        /// How strongly strands stand out in the light; 0 is smooth.
        public var relief: Float = 0.75
        /// Width of the streaks that remain of the strands from afar, in pixels.
        public var streakPixels: Float = 3

        public init() {}
    }

    /// The matter that strands consist of.
    public struct Tissue: Codable, Equatable {
        /// Strands when new.
        public var pearl = LookConfig.color(0xF8F3E7)
        /// Strands when grown.
        public var ivory = LookConfig.color(0xF2E6CA)
        /// Strands when old.
        public var champagne = LookConfig.color(0xE6CDA2)
        /// What is seen just below the strands.
        public var gold = LookConfig.color(0xE8B967)
        /// What is seen further down between them.
        public var amber = LookConfig.color(0xD98725)
        /// What is seen deepest, and a breath of it in the oldest strands.
        public var bronze = LookConfig.color(0x81502E)
        /// Seconds in which tissue goes from pearl to ivory, and loses its cool shimmer.
        public var matureAge: Float = 350
        /// Seconds in which it goes on toward champagne and becomes denser.
        public var oldAge: Float = 2500
        /// How far it goes there: 0 stays ivory, 1 gets to champagne.
        public var aging: Float = 0.6
        /// Difference in shade from strand to strand.
        public var strandContrast: Float = 0.14
        /// How much light from around reaches down between strands.
        public var gapOpenness: Float = 0.3
        /// How much light from around reaches down into pores.
        public var poreOpenness: Float = 0.7
        /// Strength of the soft highlight.
        public var sheen: Float = 0.05
        /// How narrow the highlight is on grown tissue; on new tissue it is narrower, on old broader.
        public var shineWidth: Float = 14
        /// How strongly the finest fibres shine toward the outline.
        public var velvet: Float = 1.2
        /// Limbs about as stout as this and finer are closed, and light shines through them.
        public var fineRadius: Float = 0.10
        /// How deep light gets into tissue, in units of the world.
        public var scatterDepth: Float = 0.3
        /// The colour that light takes on there.
        public var scatter = SIMD3<Float>(0.27, 0.15, 0.065)

        public init() {}
    }

    /// Light that falls on the organism. The direction of the
    /// key light is no matter of the look: each frame is given its own.
    public struct Light: Codable, Equatable {
        /// Colour and strength of the warm key light.
        public var key = SIMD3<Float>(2.6, 2.36, 2.42)
        /// How far the key light reaches around into the shade.
        public var wrap: Float = 0.3
        /// How wide shadows become per distance from what casts them.
        public var lampSize: Float = 0.16
        /// Toward where the cool rims are lit from, relative to the observer: right, up, back.
        public var rimDirection = SIMD3<Float>(0.5, 0.5, -0.7)
        /// Colour and strength of the cool rims.
        public var rim = SIMD3<Float>(0.35, 0.95, 1.15)
        /// Light of the surroundings from below.
        public var ambientLow = SIMD3<Float>(0.07, 0.125, 0.145)
        /// Light of the surroundings from above.
        public var ambientHigh = SIMD3<Float>(0.24, 0.35, 0.39)
        /// How dark places become that limbs close in.
        public var occlusion: Float = 1.0
        /// How far away the limbs may be that do so, as a share of the height of the picture.
        public var occlusionReach: Float = 0.09
        /// How much of the light of the surroundings is kept from places that lie far behind what shades them from the key light: a limb high above, or the
        /// lit side of the same stout limb.
        public var shelter: Float = 0.5
        /// How much two limbs that touch bend toward each other and darken where they meet; 0 is a hard line.
        public var contact: Float = 0.9
        /// How far from the line that is to be seen, as a share of the height of the picture.
        public var contactReach: Float = 0.014

        public init() {}
    }

    /// Light that the organism makes itself.
    public struct Glow: Codable, Equatable {
        /// Strength of all of it.
        public var strength: Float = 1
        /// Its colour.
        public var ember = SIMD3<Float>(1.0, 0.31, 0.03)
        /// The colour of its brightest places.
        public var core = SIMD3<Float>(1.0, 0.43, 0.07)
        /// Strength at growing tips.
        public var tip: Float = 2.2
        /// How far it reaches from there, at scale 1.
        public var reach: Float = 3
        /// Nor farther than this share of the limb. A small limb would glow as a whole.
        public var tipShare: Float = 0.09
        /// How strongly it comes through strands, compared with the gaps between them.
        public var through: Float = 0.03
        /// Strength where a limb has just emerged.
        public var birth: Float = 3
        /// Seconds in which that fades.
        public var birthTime: Float = 60
        /// Strength where wounds heal.
        public var healing: Float = 1.0
        /// Strength of the brightest crests of energy that travel out from the root.
        public var pulse: Float = 2.8
        /// Distance from one crest to the next along the body, on average.
        public var crestSpacing: Float = 42
        /// How fast they travel, in units of the world per second. A change makes them leap once.
        public var crestSpeed: Float = 1.5
        /// Length of the light that a crest trails behind it.
        public var crestLength: Float = 3.5
        /// Strength of the embers in old tissue.
        public var embers: Float = 9
        /// Share of pores that have one.
        public var emberShare: Float = 0.035
        /// Warmth of all gaps and pores, from light that came in elsewhere.
        public var innerWarmth: Float = 0.16
        /// Strength of the light that is seen from close by between the finest fibres.
        public var glimmer: Float = 0.6
        /// Strength of the slow wave of light that goes beneath the skin as a limb breathes.
        public var undertow: Float = 0.7

        public init() {}
    }

    /// What is around the organism. Distances count by the distance in focus.
    public struct Atmosphere: Codable, Equatable {
        /// The background at its darkest, which is below.
        public var deep = SIMD3<Float>(0.005, 0.018, 0.022)
        /// The haze, and the background above.
        public var haze = SIMD3<Float>(0.015, 0.078, 0.084)
        /// Where haze begins to veil.
        public var hazeStart: Float = 0.92
        /// How fast it thickens.
        public var hazeDensity: Float = 1.1
        /// How much it may hide at most.
        public var hazeLimit: Float = 0.9
        /// How fast haze thickens before what shines in the open, embers and tips and films with light behind them, as a share of how fast it does before
        /// all else.
        public var hazeGlow: Float = 0.16
        /// Faint light that falls in from above.
        public var shafts: Float = 1.4
        /// Its colour.
        public var shaft = SIMD3<Float>(0.015, 0.078, 0.084)

        public init() {}
    }

    /// The lens and the film.
    public struct Film: Codable, Equatable {
        /// Brightness of the whole picture; twice as much is one stop.
        public var exposure: Float = 1
        /// Strength of the glow around bright light.
        public var bloom: Float = 0.6
        /// How bright light has to be to have one.
        public var bloomThreshold: Float = 1.6
        /// Darkening of the corners.
        public var vignette: Float = 0.35
        /// Noise in steps of the display.
        public var grain: Float = 0.9
        /// Largest radius of a disk out of focus, as a share of the height of the picture.
        public var widestBlur: Float = 0.022

        public init() {}
    }

    /// Loose hairs along outlines.
    public struct Hairs: Codable, Equatable {
        /// How far they stand off at most, in widths of a strand.
        public var length: Float = 3
        /// Share of the places for hairs that have one.
        public var density: Float = 0.8
        /// How brightly they catch the light.
        public var brightness: Float = 0.8

        public init() {}
    }

    /// Webs between limbs, and fans. Lengths count by the size with which a sheet began, unless it says otherwise.
    public struct Sheets: Codable, Equatable {
        /// How much of the light behind it the plain film keeps back.
        public var density: Float = 0.26
        /// How much more its fibres do.
        public var fibres: Float = 1.5
        /// How brightly the key light shines through from behind.
        public var glow: Float = 1.1
        /// Strength of the pearly shimmer where one looks along it.
        public var pearl: Float = 1.7
        /// How much colour that shimmer has: 0 is none, 1 all that so thin a film can have.
        public var iridescence: Float = 0.4
        /// How far the folds of a sheet fill as a crest of energy passes in its limb.
        public var breath: Float = 1
        /// Share of the key light that film keeps from what lies behind.
        public var shadow: Float = 0.3
        /// Width of a cell of the lace.
        public var laceCell: Float = 0.20
        /// How far the leaves of a sheet lie apart, in cells of its lace. 0 for a sheet of a single skin.
        public var leafDepth: Float = 1.0
        /// How far lace reaches in from the margin.
        public var laceWidth: Float = 0.30
        /// How readily worn tissue opens all over.
        public var laceWear: Float = 0.8
        /// How far the margin hangs back between two ribs, as a share of the distance between these.
        public var scallop: Float = 0.21
        /// How deep the long soft waves of the margin go besides, as a share of the distance between two ribs.
        public var wave: Float = 0.17
        /// How strongly the film hangs in pleats between its ribs, in its light and its thickness.
        public var drape: Float = 1.0
        /// Radius of the ribs where they leave the limb, as a share of the present size of the sheet.
        public var ribGirth: Float = 0.065
        /// Radius of the cord along the margin, likewise.
        public var rimGirth: Float = 0.045
        /// How far strands of the limb run out into the film, in radii of the limb.
        public var rootReach: Float = 1.0
        /// Strength of the light in the margin.
        public var rimGlow: Float = 4.4
        /// Share of the light that so thin a tissue throws back, by colour, compared with that of a limb.
        public var thin = SIMD3<Float>(0.72, 0.68, 0.62)
        /// The cast of what the film between the walls scatters.
        public var cast = SIMD3<Float>(0.80, 1.0, 1.10)
        /// Share of the light from behind that plain film keeps back, by colour, of what it covers.
        public var stain = SIMD3<Float>(0.86, 0.93, 1.0)

        public init() {}
    }

    /// Fine hairs at growing tips, threads that hang from the margins of sheets, and buds.
    public struct Filaments: Codable, Equatable {
        /// Length of the longest threads, by the size with which their sheet began.
        public var threadLength: Float = 2.6
        /// Length of the hairs at growing tips, at scale 1.
        public var sprayLength: Float = 1.5
        /// Their radius at scale 1.
        public var sprayGirth: Float = 0.0045
        /// Radius of the bud in which a growing tip ends, where it is widest, in radii of the tip.
        public var knotSize: Float = 1.25
        /// Length of the long thin curl that goes on from there, at scale 1.
        public var curlLength: Float = 2.0
        /// Radius of the beads at their ends, in radii of the hair.
        public var beadSize: Float = 1.4
        /// How brightly the beads shine.
        public var beadLight: Float = 2.8
        /// The colour of beads.
        public var bead = SIMD3<Float>(0.22, 0.74, 1.0)
        /// Radius of buds at scale 1.
        public var budSize: Float = 0.085
        /// How slender and pointed buds are: 0 is round as a pearl.
        public var budPoint: Float = 0.5
        /// Share of the tips at rest that bear buds.
        public var budShare: Float = 0.3

        public init() {}
    }

    /// Colours that no pigment has: those of living light, which differ from place to place by what the body is there, and those of the
    /// thin film of moisture on its strands. Without `variety` and `wet` there is nothing of either.
    public struct Spectrum: Codable, Equatable {
        /// How far living light has colours of its own instead of those of `Glow`: 0 not at all, 1 altogether.
        public var variety: Float = 0
        /// These colours, from where light has just set out from the root to where it has come farthest.
        public var first = SIMD3<Float>(1.0, 0.31, 0.03)
        public var second = SIMD3<Float>(1.0, 0.31, 0.03)
        public var third = SIMD3<Float>(1.0, 0.31, 0.03)
        public var fourth = SIMD3<Float>(1.0, 0.31, 0.03)
        /// The way through the body on which most of the change from the first to the fourth takes place, in units of the world.
        public var way: Float = 70
        /// How much families of limbs differ in this. Children take after their parents.
        public var lineage: Float = 0.5
        /// How much further than a weak limb a strong one is on this way.
        public var vigor: Float = 0.2
        /// How much light from deep below falls back toward the first colour, since tissue lets that through most easily.
        public var depth: Float = 0.25
        /// How brightly the moisture on strands shimmers.
        public var wet: Float = 0
        /// How thick it is, in thousandths of a millimetre. It drains from what is above and gathers between strands.
        public var layer: Float = 0.36

        public init() {}
    }

    /// A value that is used outside of `LookUniforms`; its default if it is no number.
    func sound(_ value: KeyPath<LookConfig, Float>) -> Float {
        self[keyPath: value].isFinite ? self[keyPath: value] : LookConfig()[keyPath: value]
    }

    /// Linear from a code such as 0xF2E6CA.
    public static func color(_ code: UInt32) -> SIMD3<Float> {
        func linear(_ byte: UInt32) -> Float {
            let value = Float(byte & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return SIMD3(linear(code >> 16), linear(code >> 8), linear(code))
    }
}

/// `LookConfig` as the shaders have it.
struct LookUniforms {
    var pearl, ivory, champagne, gold, amber, bronze: SIMD4<Float>
    var key, rim, ambientLow, ambientHigh, scatter: SIMD4<Float>
    var ember, emberCore, deep, haze, bead: SIMD4<Float>
    var shaft, thin, cast, stain: SIMD4<Float>
    var first, second, third, fourth: SIMD4<Float>
    var strandCount, strandRadius, strandGrowth, swayStrands: Float
    var swayLength, gather, poreCount, poreLength: Float
    var poreGirth, poreAge, relief, streakPixels: Float
    var strandContrast, gapOpenness, poreOpenness, matureAge: Float
    var oldAge, aging, sheen, shineWidth, wrap: Float
    var scatterDepth, innerWarmth, glow, glowReach: Float
    var glowThrough, birthGlow, birthGlowTime, healingGlow: Float
    var pulseGlow, crestSpacing, crestLength, emberGlow, emberShare: Float
    var hazeStart, hazeDensity, hazeLimit, hazeGlow, shafts: Float
    var exposure, bloom, bloomThreshold, vignette: Float
    var grain, hairLength, hairDensity, hairLight: Float
    var tipGlow, fineRadius, velvet, contact: Float
    var filmDensity, fibreDensity, filmGlow, filmPearl: Float
    var filmShadow, laceCell, laceWidth, laceWear: Float
    var scallop, ribGirth, rimGirth, rootReach: Float
    var rimGlow, threadLength, sprayLength, sprayGirth: Float
    var beadSize, beadLight, budSize, budShare: Float
    var iridescence, breath, wave, drape, tipShare, knotSize, curlLength, poreGroups, budPoint, swell, glimmer, undertow, leafDepth, shelter: Float
    var variety, hueWay, hueLineage, hueVigor, hueDepth, wet, wetLayer: Float
    /// Where the scene's origin stands in the course of colours, see `measureHues`.
    var hueFade, hueSettled: Float

    /// Nothing that a look says can spoil the picture altogether: what is no number has its default, and
    /// where there has to be some of a thing there is. `path` is that of the scene's origin.
    init(_ look: LookConfig, path: Double = 0) {
        self.init(raw: look)
        let usual = LookUniforms(raw: LookConfig())
        withUnsafeMutableBytes(of: &self) { mine in
            withUnsafeBytes(of: usual) { usual in
                for (index, value) in mine.bindMemory(to: Float.self).enumerated() where !value.isFinite {
                    mine.storeBytes(of: usual.load(fromByteOffset: 4 * index, as: Float.self), toByteOffset: 4 * index, as: Float.self)
                }
            }
        }
        // Whole numbers of these, or the pattern would not close around the limb.
        strandCount = min(max(strandCount.rounded(), 4), 1024)
        poreCount = min(max(poreCount.rounded(), 1), strandCount)
        gather = min(max(gather, 0), 1)
        for divisor in [\LookUniforms.strandRadius, \.swayLength, \.poreLength, \.poreGirth, \.poreAge, \.matureAge, \.oldAge, \.scatterDepth,
                        \.fineRadius, \.glowReach, \.birthGlowTime, \.crestLength, \.streakPixels, \.hairLength, \.bloomThreshold, \.hueWay] {
            self[keyPath: divisor] = max(self[keyPath: divisor], 1e-3)
        }
        strandGrowth = max(strandGrowth, 0.05)
        // A crest has died away before the next one comes.
        crestSpacing = max(crestSpacing, 5 * crestLength)
        shineWidth = max(shineWidth, 1)
        // Beyond these a sheet is a white patch, or its threads cross the whole picture.
        for (size, most) in [(\LookUniforms.filmDensity, 3), (\.fibreDensity, 5), (\.filmGlow, 4), (\.filmPearl, 5), (\.ribGirth, 0.25), (\.rimGirth, 0.2), (\.rimGlow, 12),
                             (\.threadLength, 8), (\.sprayLength, 5), (\.sprayGirth, 0.03), (\.beadSize, 6), (\.beadLight, 12), (\.budSize, 0.5), (\.laceWear, 4), (\.wet, 4), (\.wetLayer, 2), (\.swell, 0.08), (\.glimmer, 5), (\.undertow, 5), (\.leafDepth, 4), (\.budPoint, 0.7), (\.poreGroups, 1), (\.curlLength, 5), (\.knotSize, 4), (\.tipShare, 1), (\.drape, 2), (\.wave, 1)]
            as [(WritableKeyPath<LookUniforms, Float>, Float)] {
            self[keyPath: size] = min(max(self[keyPath: size], 0), most)
        }
        for share in [\LookUniforms.filmShadow, \.shelter, \.hazeGlow, \.budShare, \.laceWidth, \.iridescence, \.variety] { self[keyPath: share] = min(max(self[keyPath: share], 0), 1) }
        laceCell = min(max(laceCell, 0.02), 2)
        rootReach = min(max(rootReach, 0.05), 5)
        // More than that would tear a sheet from what it lies against.
        breath = min(max(breath, 0), 3)
        // Beyond that scallops would reach the limb.
        scallop = min(max(scallop, 0), 1)
        measureHues(from: path)
    }

    /// Along the first stretch of a body its living light goes from the first colour to the last, and what stays behind in that is `hueFade`. A body that lives on
    /// gets longer than that by any measure. From `hueSettled` on the colours go back and forth between the ends in a slow wave, and never come to rest.
    private mutating func measureHues(from path: Double) {
        let way = Double(hueWay), settled = 2 * way, turn = 2 * Double.pi * way
        hueFade = Float(exp(-path / way))
        // Of what is long past only the part of a turn counts. One more leaves room for what lies a little behind the origin.
        hueSettled = Float(path < settled ? settled - path : -(path - settled).truncatingRemainder(dividingBy: turn) - turn)
    }

    /// Just what it says.
    init(raw look: LookConfig) {
        func color(_ value: SIMD3<Float>) -> SIMD4<Float> { SIMD4(value, 1) }
        let (skin, tissue, light, glow) = (look.skin, look.tissue, look.light, look.glow)
        (pearl, ivory, champagne) = (color(tissue.pearl), color(tissue.ivory), color(tissue.champagne))
        (gold, amber, bronze, scatter) = (color(tissue.gold), color(tissue.amber), color(tissue.bronze), color(tissue.scatter))
        (key, rim, ambientLow, ambientHigh) = (color(light.key), color(light.rim), color(light.ambientLow), color(light.ambientHigh))
        (ember, emberCore) = (color(glow.ember), color(glow.core))
        (deep, haze) = (color(look.atmosphere.deep), color(look.atmosphere.haze))
        (strandCount, poreCount, strandRadius, strandGrowth) = (skin.strandCount, skin.poreCount, skin.strandRadius, skin.strandGrowth)
        (swayStrands, swayLength, gather) = (skin.swayStrands, skin.swayLength, skin.gather)
        (poreLength, poreGirth, poreAge) = (skin.poreLength, skin.poreGirth, skin.poreAge)
        (relief, streakPixels) = (skin.relief, skin.streakPixels)
        (strandContrast, gapOpenness, poreOpenness) = (tissue.strandContrast, tissue.gapOpenness, tissue.poreOpenness)
        (matureAge, oldAge, aging, sheen, shineWidth) = (tissue.matureAge, tissue.oldAge, tissue.aging, tissue.sheen, tissue.shineWidth)
        (wrap, scatterDepth, innerWarmth) = (light.wrap, tissue.scatterDepth, glow.innerWarmth)
        (self.glow, glowReach, glowThrough) = (glow.strength, glow.reach, glow.through)
        (birthGlow, birthGlowTime, healingGlow) = (glow.birth, glow.birthTime, glow.healing)
        (pulseGlow, crestSpacing, crestLength, emberGlow, emberShare) = (glow.pulse, glow.crestSpacing, glow.crestLength, glow.embers * glow.strength, glow.emberShare)
        (hazeStart, hazeDensity) = (look.atmosphere.hazeStart, look.atmosphere.hazeDensity)
        (hazeLimit, hazeGlow, shafts) = (look.atmosphere.hazeLimit, look.atmosphere.hazeGlow, look.atmosphere.shafts)
        (exposure, bloom, bloomThreshold) = (look.film.exposure, look.film.bloom, look.film.bloomThreshold)
        (vignette, grain) = (look.film.vignette, look.film.grain)
        (tipGlow, fineRadius, velvet, contact) = (glow.tip, tissue.fineRadius, tissue.velvet, light.contact)
        let (sheets, filaments) = (look.sheets, look.filaments)
        (filmDensity, fibreDensity, filmGlow, filmPearl) = (sheets.density, sheets.fibres, sheets.glow, sheets.pearl)
        (filmShadow, laceCell, laceWidth, laceWear) = (sheets.shadow, sheets.laceCell, sheets.laceWidth, sheets.laceWear)
        (scallop, ribGirth, rimGirth, rootReach) = (sheets.scallop, sheets.ribGirth, sheets.rimGirth, sheets.rootReach)
        (rimGlow, threadLength, sprayLength, sprayGirth) = (sheets.rimGlow, filaments.threadLength, filaments.sprayLength, filaments.sprayGirth)
        (beadSize, beadLight, budSize, budShare) = (filaments.beadSize, filaments.beadLight, filaments.budSize, filaments.budShare)
        bead = color(filaments.bead)
        (iridescence, breath, wave, drape, tipShare, knotSize, curlLength, poreGroups, budPoint, swell, glimmer, undertow, leafDepth, shelter) = (sheets.iridescence, sheets.breath, sheets.wave, sheets.drape, glow.tipShare, filaments.knotSize, filaments.curlLength, skin.poreGroups, filaments.budPoint, skin.swell, glow.glimmer, glow.undertow, sheets.leafDepth, light.shelter)
        (shaft, thin, cast, stain) = (color(look.atmosphere.shaft), color(sheets.thin), color(sheets.cast), color(sheets.stain))
        let spectrum = look.spectrum
        (first, second, third, fourth) = (color(spectrum.first), color(spectrum.second), color(spectrum.third), color(spectrum.fourth))
        (variety, hueWay, hueLineage, hueVigor, hueDepth) = (spectrum.variety, spectrum.way, spectrum.lineage, spectrum.vigor, spectrum.depth)
        (wet, wetLayer) = (spectrum.wet, spectrum.layer)
        (hueFade, hueSettled) = (1, 0)
        (hairLength, hairDensity, hairLight) = (look.hairs.length, look.hairs.density, look.hairs.brightness)
        measureHues(from: 0)
    }
}
