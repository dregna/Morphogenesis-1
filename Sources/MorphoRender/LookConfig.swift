import Foundation
import simd

/// How the organism is presented: its material, its light, the air around it and the lens. None of
/// it bears on the organism. Colours are linear; `LookConfig.color` turns the codes of SPEC section 11 into such.
public struct LookConfig: Codable, Equatable {
    public var skin = Skin()
    public var tissue = Tissue()
    public var light = Light()
    public var glow = Glow()
    public var atmosphere = Atmosphere()
    public var film = Film()
    public var hairs = Hairs()

    public init() {}

    /// The weave of the strands, which is the detail of the surface.
    public struct Skin: Codable, Equatable {
        /// Strands around a limb of radius `strandRadius`.
        public var strandCount: Float = 64
        public var strandRadius: Float = 0.6
        /// Their number grows as this power of the radius.
        public var strandGrowth: Float = 0.4
        /// How far strands sway from the straight way, in their own widths, and over what length.
        public var swayStrands: Float = 5
        public var swayLength: Float = 110
        /// How much strands gather into bundles: 0 not at all, near 1 as far as they can.
        public var gather: Float = 0.42
        /// Pores around a limb, whatever its girth.
        public var poreCount: Float = 16
        /// Length of a pore relative to its spacing around a limb of middling girth.
        public var poreLength: Float = 1.9
        /// Radius at which pores are half as open as on the stoutest limbs.
        public var poreGirth: Float = 0.8
        /// Seconds in which pores open.
        public var poreAge: Float = 400
        /// How strongly strands stand out in the light; 0 is smooth.
        public var relief: Float = 0.75
        /// Width of the streaks that remain of the strands from afar, in pixels.
        public var streakPixels: Float = 3

        public init() {}
    }

    /// The matter that strands consist of.
    public struct Tissue: Codable, Equatable {
        /// Strands: when new, when grown, and when old.
        public var pearl = LookConfig.color(0xF8F3E7)
        public var ivory = LookConfig.color(0xF2E6CA)
        public var champagne = LookConfig.color(0xE6CDA2)
        /// What is seen between strands, and further down.
        public var gold = LookConfig.color(0xE8B967)
        public var amber = LookConfig.color(0xD98725)
        public var bronze = LookConfig.color(0x81502E)
        /// Seconds in which tissue matures, and how far it goes from ivory toward champagne.
        public var matureAge: Float = 500
        public var aging: Float = 0
        /// Difference in shade from strand to strand.
        public var strandContrast: Float = 0.14
        /// How much light from around reaches down between strands, and into pores.
        public var gapOpenness: Float = 0.3
        public var poreOpenness: Float = 0.7
        /// Strength of the soft highlight, and how narrow it is.
        public var sheen: Float = 0.05
        public var shineWidth: Float = 14
        /// How strongly the finest fibres shine toward the outline.
        public var velvet: Float = 1.2
        /// Limbs about as stout as this and finer are closed, and light shines through them.
        public var fineRadius: Float = 0.10
        /// How deep light gets into tissue, in units of the world, and what colour it takes on.
        public var scatterDepth: Float = 0.3
        public var scatter = SIMD3<Float>(0.5, 0.25, 0.08)

        public init() {}
    }

    /// Light that falls on the organism. Directions are relative to the observer: right, up, back.
    public struct Light: Codable, Equatable {
        /// Toward the warm key light, and its colour and strength.
        public var direction = SIMD3<Float>(-0.62, 0.74, 0.22)
        public var key = SIMD3<Float>(2.6, 2.36, 2.42)
        /// How far light reaches around into the shade.
        public var wrap: Float = 0.3
        /// How wide shadows become per distance from what casts them.
        public var lampSize: Float = 0.16
        /// Toward where the cool rims are lit from.
        public var rimDirection = SIMD3<Float>(0.5, 0.5, -0.7)
        public var rim = SIMD3<Float>(0.35, 0.95, 1.15)
        /// From the surroundings, from below and from above.
        public var ambientLow = SIMD3<Float>(0.07, 0.125, 0.145)
        public var ambientHigh = SIMD3<Float>(0.24, 0.35, 0.39)
        /// How dark places become that limbs close in, and how far away these may be, as a share of
        /// the height of the picture.
        public var occlusion: Float = 1.0
        public var occlusionReach: Float = 0.09

        public init() {}
    }

    /// Light that the organism makes itself.
    public struct Glow: Codable, Equatable {
        /// Strength of all of it.
        public var strength: Float = 1
        /// Its colour, and that of its brightest places.
        public var ember = SIMD3<Float>(1.0, 0.31, 0.03)
        public var core = SIMD3<Float>(1.0, 0.43, 0.07)
        /// At growing tips, and how far it reaches from there, at scale 1.
        public var tip: Float = 6
        public var reach: Float = 3
        /// How strongly it comes through strands, compared with the gaps between them.
        public var through: Float = 0.03
        /// Where a limb has just emerged, and the seconds in which that fades.
        public var birth: Float = 3
        public var birthTime: Float = 60
        /// Where wounds heal.
        public var healing: Float = 0.8
        /// Pulses of energy, and the distance from one to the next at scale 1.
        public var pulse: Float = 1.3
        public var pulseLength: Float = 34
        /// Embers in old tissue, and the share of pores that have one.
        public var embers: Float = 9
        public var emberShare: Float = 0.035
        /// Warmth of all gaps and pores, from light that came in elsewhere.
        public var innerWarmth: Float = 0.16

        public init() {}
    }

    /// What is around the organism. Distances count by the distance in focus.
    public struct Atmosphere: Codable, Equatable {
        /// The background at its darkest, and the haze.
        public var deep = SIMD3<Float>(0.005, 0.018, 0.022)
        public var haze = SIMD3<Float>(0.015, 0.078, 0.084)
        /// Where haze begins to veil, how fast it thickens, and how much it may hide.
        public var hazeStart: Float = 0.92
        public var hazeDensity: Float = 1.1
        public var hazeLimit: Float = 0.9
        /// Faint light from above.
        public var shafts: Float = 1.4

        public init() {}
    }

    /// The lens and the film.
    public struct Film: Codable, Equatable {
        public var exposure: Float = 1
        /// Glow around bright light, and how bright that has to be.
        public var bloom: Float = 0.6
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
        public var brightness: Float = 0.8

        public init() {}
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
    var ember, emberCore, deep, haze: SIMD4<Float>
    var strandCount, strandRadius, strandGrowth, swayStrands: Float
    var swayLength, gather, poreCount, poreLength: Float
    var poreGirth, poreAge, relief, streakPixels: Float
    var strandContrast, gapOpenness, poreOpenness, matureAge: Float
    var aging, sheen, shineWidth, wrap: Float
    var scatterDepth, innerWarmth, glow, glowReach: Float
    var glowThrough, birthGlow, birthGlowTime, healingGlow: Float
    var pulseGlow, pulseLength, emberGlow, emberShare: Float
    var hazeStart, hazeDensity, hazeLimit, shafts: Float
    var exposure, bloom, bloomThreshold, vignette: Float
    var grain, hairLength, hairDensity, hairLight: Float
    var tipGlow, fineRadius, velvet: Float

    init(_ look: LookConfig) {
        func color(_ value: SIMD3<Float>) -> SIMD4<Float> { SIMD4(value, 1) }
        let (skin, tissue, light, glow) = (look.skin, look.tissue, look.light, look.glow)
        (pearl, ivory, champagne) = (color(tissue.pearl), color(tissue.ivory), color(tissue.champagne))
        (gold, amber, bronze, scatter) = (color(tissue.gold), color(tissue.amber), color(tissue.bronze), color(tissue.scatter))
        (key, rim, ambientLow, ambientHigh) = (color(light.key), color(light.rim), color(light.ambientLow), color(light.ambientHigh))
        (ember, emberCore) = (color(glow.ember), color(glow.core))
        (deep, haze) = (color(look.atmosphere.deep), color(look.atmosphere.haze))
        // There have to be some, and whole numbers of them, or the pattern would not close around the limb.
        strandCount = max(skin.strandCount.rounded(), 4)
        poreCount = max(skin.poreCount.rounded(), 1)
        (strandRadius, strandGrowth) = (max(skin.strandRadius, 1e-6), max(skin.strandGrowth, 0.05))
        (swayStrands, swayLength, gather) = (skin.swayStrands, skin.swayLength, skin.gather)
        (poreLength, poreGirth, poreAge) = (skin.poreLength, skin.poreGirth, skin.poreAge)
        (relief, streakPixels) = (skin.relief, skin.streakPixels)
        (strandContrast, gapOpenness, poreOpenness) = (tissue.strandContrast, tissue.gapOpenness, tissue.poreOpenness)
        (matureAge, aging, sheen, shineWidth) = (tissue.matureAge, tissue.aging, tissue.sheen, tissue.shineWidth)
        (wrap, scatterDepth, innerWarmth) = (light.wrap, tissue.scatterDepth, glow.innerWarmth)
        (self.glow, glowReach, glowThrough) = (glow.strength, glow.reach, glow.through)
        (birthGlow, birthGlowTime, healingGlow) = (glow.birth, glow.birthTime, glow.healing)
        (pulseGlow, pulseLength, emberGlow, emberShare) = (glow.pulse, glow.pulseLength, glow.embers * glow.strength, glow.emberShare)
        (hazeStart, hazeDensity) = (look.atmosphere.hazeStart, look.atmosphere.hazeDensity)
        (hazeLimit, shafts) = (look.atmosphere.hazeLimit, look.atmosphere.shafts)
        (exposure, bloom, bloomThreshold) = (look.film.exposure, look.film.bloom, look.film.bloomThreshold)
        (vignette, grain) = (look.film.vignette, look.film.grain)
        (tipGlow, fineRadius, velvet) = (glow.tip, max(tissue.fineRadius, 1e-6), tissue.velvet)
        (hairLength, hairDensity, hairLight) = (look.hairs.length, look.hairs.density, look.hairs.brightness)
    }
}
