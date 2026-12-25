import Foundation
import simd

/// A complete presentation by its name: tissue, pores and what is seen in them, light, living light, films, hairs, points at the tips, and air.
/// Everything that the palettes differ in stands in this file. None of it bears on the organism.
///
/// To try other values without building, give `morpho-tool still --palette NAME` a file with `--look`: what it says acts on top of the palette.
public enum Palette: String, CaseIterable, Codable, Sendable {
    // These names stand in saves and settings: never change one.
    case ivoryAmber, moonlitPearl, deepSea, roseCopper, livingOpal

    public static let usual = Palette.ivoryAmber

    public var title: String {
        switch self {
        case .ivoryAmber: return "Ivory and Amber"
        case .moonlitPearl: return "Moonlit Pearl"
        case .deepSea: return "Deep Sea"
        case .roseCopper: return "Rose and Copper"
        case .livingOpal: return "Living Opal"
        }
    }

    public var help: String {
        switch self {
        case .ivoryAmber: return "Ivory and champagne, amber within, in deep teal"
        case .moonlitPearl: return "Cool silver and pale blue, with a faint warm core"
        case .deepSea: return "Dark teal, with soft light between green and gold"
        case .roseCopper: return "Blush, with a glow of copper"
        case .livingOpal: return "Films and moist strands that shimmer as the eye moves, and living light that changes its color on its way through the body"
        }
    }

    /// By either of its names, however they are written: `livingOpal`, `living-opal`, `Living Opal`.
    public init?(named name: String) {
        func plain(_ text: String) -> String { text.lowercased().filter { !" -_".contains($0) } }
        guard let found = Self.allCases.first(where: { [plain($0.rawValue), plain($0.title)].contains(plain(name)) }) else { return nil }
        self = found
    }

    /// The names that an option takes.
    public static let names = allCases.map(\.rawValue).joined(separator: "|")

    /// What it is told by in small: air, tissue, and living light. Linear, as all colours of a look.
    public var swatch: [SIMD3<Float>] {
        let look = look, light = look.spectrum.variety > 0 ? [look.spectrum.first, look.spectrum.second, look.spectrum.third, look.spectrum.fourth] : [look.tissue.amber]
        return [look.atmosphere.haze, look.tissue.ivory] + light
    }

    public var look: LookConfig {
        switch self {
        case .ivoryAmber: return LookConfig()
        case .moonlitPearl: return Self.moonlitPearlLook
        case .deepSea: return Self.deepSeaLook
        case .roseCopper: return Self.roseCopperLook
        case .livingOpal: return Self.livingOpalLook
        }
    }

    // MARK: The values

    private static func made(_ change: (inout LookConfig) -> Void) -> LookConfig {
        var look = LookConfig()
        change(&look)
        return look
    }

    private static let moonlitPearlLook = made { look in
        look.tissue.pearl = LookConfig.color(0xF8F9FB)
        look.tissue.ivory = LookConfig.color(0xE3E7EC)
        look.tissue.champagne = LookConfig.color(0xB4BCC8)
        look.tissue.gold = LookConfig.color(0xB0A9A8)
        look.tissue.amber = LookConfig.color(0xA9805F)
        look.tissue.bronze = LookConfig.color(0x43424E)
        look.tissue.scatter = SIMD3(0.10, 0.14, 0.22)
        look.tissue.sheen = 0.08
        look.light.key = SIMD3(2.4, 2.5, 2.72)
        look.light.rim = SIMD3(0.55, 0.85, 1.35)
        look.light.ambientLow = SIMD3(0.06, 0.08, 0.115)
        look.light.ambientHigh = SIMD3(0.25, 0.31, 0.39)
        look.glow.strength = 0.9
        look.glow.ember = SIMD3(1.0, 0.56, 0.28)
        look.glow.core = SIMD3(1.0, 0.72, 0.46)
        look.glow.innerWarmth = 0.18
        look.atmosphere.deep = SIMD3(0.004, 0.008, 0.015)
        look.atmosphere.haze = SIMD3(0.024, 0.04, 0.064)
        look.atmosphere.shaft = SIMD3(0.036, 0.055, 0.08)
        look.sheets.pearl = 2.1
        look.sheets.thin = SIMD3(0.66, 0.69, 0.72)
        look.sheets.cast = SIMD3(0.9, 1.0, 1.1)
        look.filaments.bead = SIMD3(0.55, 0.78, 1.0)
        light(of: &look)
    }

    private static let deepSeaLook = made { look in
        look.tissue.pearl = LookConfig.color(0xD8EADF)
        look.tissue.ivory = LookConfig.color(0x6F9EA0)
        look.tissue.champagne = LookConfig.color(0x3D6A70)
        look.tissue.gold = LookConfig.color(0x5E6238)
        look.tissue.amber = LookConfig.color(0x5C5420)
        look.tissue.bronze = LookConfig.color(0x0F2A30)
        look.tissue.scatter = SIMD3(0.16, 0.16, 0.06)
        look.light.key = SIMD3(2.1, 2.35, 2.35)
        look.light.rim = SIMD3(0.15, 0.65, 0.72)
        look.light.ambientLow = SIMD3(0.03, 0.085, 0.11)
        look.light.ambientHigh = SIMD3(0.11, 0.26, 0.31)
        look.glow.ember = SIMD3(0.80, 0.66, 0.08)
        look.glow.core = SIMD3(0.95, 0.88, 0.28)
        look.atmosphere.deep = SIMD3(0.001, 0.008, 0.011)
        look.atmosphere.haze = SIMD3(0.004, 0.044, 0.050)
        look.atmosphere.shaft = SIMD3(0.018, 0.080, 0.050)
        look.sheets.thin = SIMD3(0.58, 0.70, 0.64)
        look.sheets.cast = SIMD3(0.74, 1.0, 1.02)
        look.filaments.bead = SIMD3(0.55, 1.0, 0.5)
        light(of: &look, [SIMD3(1.0, 0.6, 0.1), SIMD3(0.95, 0.7, 0.12), SIMD3(0.7, 0.78, 0.16), SIMD3(0.42, 0.8, 0.26)])
        look.spectrum.way = 200.0
    }

    private static let roseCopperLook = made { look in
        look.tissue.pearl = LookConfig.color(0xFDF3F0)
        look.tissue.ivory = LookConfig.color(0xF3DAD5)
        look.tissue.champagne = LookConfig.color(0xD3A59B)
        look.tissue.gold = LookConfig.color(0xCE8B6A)
        look.tissue.amber = LookConfig.color(0xB5522C)
        look.tissue.bronze = LookConfig.color(0x55241F)
        look.tissue.scatter = SIMD3(0.32, 0.10, 0.07)
        look.light.key = SIMD3(2.5, 2.38, 2.5)
        look.light.rim = SIMD3(0.85, 0.65, 0.95)
        look.light.ambientLow = SIMD3(0.1, 0.078, 0.11)
        look.light.ambientHigh = SIMD3(0.3, 0.27, 0.36)
        look.glow.ember = SIMD3(1.0, 0.21, 0.045)
        look.glow.core = SIMD3(1.0, 0.37, 0.13)
        look.atmosphere.deep = SIMD3(0.01, 0.006, 0.01)
        look.atmosphere.haze = SIMD3(0.044, 0.026, 0.042)
        look.atmosphere.shaft = SIMD3(0.066, 0.038, 0.052)
        look.sheets.thin = SIMD3(0.74, 0.62, 0.62)
        look.sheets.cast = SIMD3(1.06, 0.94, 1.0)
        look.sheets.stain = SIMD3(0.82, 0.96, 1.0)
        look.filaments.bead = SIMD3(1.0, 0.52, 0.50)
        light(of: &look)
    }

    private static let livingOpalLook = made { look in
        look.tissue.pearl = LookConfig.color(0xDAD6E4)
        look.tissue.ivory = LookConfig.color(0x8F8BA8)
        look.tissue.champagne = LookConfig.color(0x57527A)
        look.tissue.gold = LookConfig.color(0x4B3D68)
        look.tissue.amber = LookConfig.color(0x5A2C52)
        look.tissue.bronze = LookConfig.color(0x171230)
        look.tissue.scatter = SIMD3(0.18, 0.09, 0.22)
        look.light.key = SIMD3(2.3, 2.3, 2.4)
        look.light.rim = SIMD3(0.22, 0.60, 0.85)
        look.light.ambientLow = SIMD3(0.05, 0.08, 0.13)
        look.light.ambientHigh = SIMD3(0.22, 0.31, 0.42)
        look.glow.ember = SIMD3(1.0, 0.26, 0.20)
        look.glow.core = SIMD3(1.0, 0.48, 0.40)
        look.atmosphere.deep = SIMD3(0.003, 0.006, 0.018)
        look.atmosphere.haze = SIMD3(0.018, 0.03, 0.07)
        look.atmosphere.shaft = SIMD3(0.012, 0.07, 0.08)
        look.sheets.pearl = 2.8
        look.sheets.iridescence = 0.68
        look.sheets.thin = SIMD3(0.60, 0.62, 0.70)
        look.sheets.cast = SIMD3(0.88, 1.0, 1.10)
        look.filaments.bead = SIMD3(0.20, 0.80, 1.0)
        light(of: &look, [SIMD3(1.0, 0.33, 0.07), SIMD3(0.95, 0.13, 0.38), SIMD3(0.42, 0.20, 1.0), SIMD3(0.05, 0.72, 0.82)])
        look.spectrum.wet = 2.2
        look.spectrum.way = 200.0
        look.spectrum.lineage = 0.8
    }

    /// The colours that living light takes on its way through the body, or its own all the way.
    private static func light(of look: inout LookConfig, _ colors: [SIMD3<Float>] = []) {
        look.spectrum.variety = colors.isEmpty ? 0 : 1
        let all = colors.isEmpty ? Array(repeating: look.glow.ember, count: 4) : colors
        (look.spectrum.first, look.spectrum.second, look.spectrum.third, look.spectrum.fourth) = (all[0], all[1], all[2], all[3])
    }
}

// MARK: Going over

extension LookConfig {
    /// All colours. Whatever fades from one look to another does so in these and in `strengths`.
    public static let colors: [WritableKeyPath<LookConfig, SIMD3<Float>>] = [
        \.tissue.pearl, \.tissue.ivory, \.tissue.champagne, \.tissue.gold, \.tissue.amber, \.tissue.bronze, \.tissue.scatter,
        \.light.key, \.light.rim, \.light.ambientLow, \.light.ambientHigh,
        \.glow.ember, \.glow.core, \.spectrum.first, \.spectrum.second, \.spectrum.third, \.spectrum.fourth,
        \.atmosphere.deep, \.atmosphere.haze, \.atmosphere.shaft,
        \.sheets.thin, \.sheets.cast, \.sheets.stain, \.filaments.bead,
    ]

    /// All numbers that a palette may have of its own: how strong something is, never where or what form it has.
    public static let strengths: [WritableKeyPath<LookConfig, Float>] = [
        \.tissue.aging, \.tissue.strandContrast, \.tissue.gapOpenness, \.tissue.poreOpenness, \.tissue.sheen, \.tissue.shineWidth, \.tissue.velvet, \.tissue.scatterDepth,
        \.light.wrap, \.light.occlusion, \.light.shelter,
        \.glow.strength, \.glow.tip, \.glow.through, \.glow.birth, \.glow.healing, \.glow.pulse, \.glow.embers, \.glow.innerWarmth,
        \.spectrum.variety, \.spectrum.way, \.spectrum.lineage, \.spectrum.vigor, \.spectrum.depth, \.spectrum.wet, \.spectrum.layer,
        \.atmosphere.hazeStart, \.atmosphere.hazeDensity, \.atmosphere.hazeLimit, \.atmosphere.hazeGlow, \.atmosphere.shafts,
        \.film.exposure, \.film.bloom, \.film.bloomThreshold, \.film.vignette,
        \.hairs.brightness, \.sheets.density, \.sheets.fibres, \.sheets.glow, \.sheets.pearl, \.sheets.iridescence, \.sheets.shadow, \.sheets.rimGlow,
        \.filaments.beadLight,
    ]
}

/// A colour as the eye orders them: how light it is, and in `cast` how far it is from grey and which way. After Ottosson's Oklab.
public struct Oklab: Equatable, Sendable {
    public var light: Float
    public var cast: SIMD2<Float>

    /// From a linear one.
    public init(_ color: SIMD3<Float>) {
        let cones = SIMD3(simd_dot(color, SIMD3(0.4122214708, 0.5363325363, 0.0514459929)), simd_dot(color, SIMD3(0.2119034982, 0.6806995451, 0.1073969566)),
                          simd_dot(color, SIMD3(0.0883024619, 0.2817188376, 0.6299787005)))
        let felt = SIMD3(cbrt(cones.x), cbrt(cones.y), cbrt(cones.z))
        light = simd_dot(felt, SIMD3(0.2104542553, 0.7936177850, -0.0040720468))
        cast = SIMD2(simd_dot(felt, SIMD3(1.9779984951, -2.4285922050, 0.4505937099)), simd_dot(felt, SIMD3(0.0259040371, 0.7827717662, -0.8086757660)))
    }

    private init(light: Float, cast: SIMD2<Float>) { (self.light, self.cast) = (light, cast) }

    /// Linear. What no display has loses only what is less than nothing.
    public var color: SIMD3<Float> {
        let felt = SIMD3(light + 0.3963377774 * cast.x + 0.2158037573 * cast.y, light - 0.1055613458 * cast.x - 0.0638541728 * cast.y, light - 0.0894841775 * cast.x - 1.2914855480 * cast.y)
        let cones = felt * felt * felt
        return simd_max(SIMD3(simd_dot(cones, SIMD3(4.0767416621, -3.3077115913, 0.2309699292)), simd_dot(cones, SIMD3(-1.2684380046, 2.6097574011, -0.3413193965)),
                              simd_dot(cones, SIMD3(-0.0041960863, -0.7034186147, 1.7076147010))), .zero)
    }

    /// Part of the way to another. It goes around grey and not through it, by the shorter way, so that the richness of a colour never sinks below that of both.
    public func mixed(with other: Oklab, _ share: Float) -> Oklab {
        let (rich, otherRich) = (simd_length(cast), simd_length(other.cast)), light = light + share * (other.light - light)
        // Next to grey there is no way around it.
        guard rich > 1e-4, otherRich > 1e-4 else { return Oklab(light: light, cast: cast + share * (other.cast - cast)) }
        let turn = atan2(cast.x * other.cast.y - cast.y * other.cast.x, simd_dot(cast, other.cast)) * share, way = cast / rich
        return Oklab(light: light, cast: (rich + share * (otherRich - rich)) * SIMD2(way.x * cos(turn) - way.y * sin(turn), way.x * sin(turn) + way.y * cos(turn)))
    }
}
