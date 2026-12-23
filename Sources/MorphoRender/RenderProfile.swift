/// How much a frame may cost. Never bears on the organism.
public struct RenderProfile: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable { case development, interactive, exhibition }

    public let kind: Kind
    /// Internal resolution.
    public var width: Int
    public var height: Int
    /// Largest distance in pixels between a limb's true outline and the drawn one.
    public var tolerance: Float
    /// Largest turn in radians from one ring of vertices to the next.
    public var largestTurn: Float
    /// In pixels. Finer limbs keep this radius and fade.
    public var minimumRadius: Float

    /// Texels on a side of the finer map of shadows, and looks at it for each of the two questions
    /// of what is in the way and how much. No shadows if 0.
    public var shadowSize = 0
    public var shadowTaps = 0
    /// Looks around each place for what closes it in. None if 0.
    public var occlusionTaps = 0
    /// Points that make up what is out of focus. If 0 everything is sharp.
    public var lensTaps = 0
    public var hasBloom = false
    /// Loose hairs along outlines.
    public var hasHairs = false
    /// Webs and fans, with their ribs and margins.
    public var hasSheets = true
    /// Hairs at tips, threads and buds.
    public var hasFilaments = true

    /// 1280 × 720.
    public static let development = RenderProfile(kind: .development, width: 1280, height: 720, tolerance: 0.4,
                                                  largestTurn: 0.35, minimumRadius: 0.6, shadowSize: 1024, shadowTaps: 6,
                                                  occlusionTaps: 6, lensTaps: 0, hasBloom: true, hasHairs: false)
    /// 1920 × 1080.
    public static let interactive = RenderProfile(kind: .interactive, width: 1920, height: 1080, tolerance: 0.4,
                                                  largestTurn: 0.35, minimumRadius: 0.6, shadowSize: 2048, shadowTaps: 8,
                                                  occlusionTaps: 12, lensTaps: 40, hasBloom: true, hasHairs: true)
    /// Any size up to 5120 × 2880.
    public static func exhibition(width: Int = 3840, height: Int = 2160) -> RenderProfile {
        RenderProfile(kind: .exhibition, width: min(max(width, 1), 5120), height: min(max(height, 1), 2880),
                      tolerance: 0.15, largestTurn: 0.15, minimumRadius: 0.6, shadowSize: 4096, shadowTaps: 24,
                      occlusionTaps: 24, lensTaps: 128, hasBloom: true, hasHairs: true)
    }

    public static func named(_ kind: Kind) -> RenderProfile {
        switch kind {
        case .development: return .development
        case .interactive: return .interactive
        case .exhibition: return .exhibition()
        }
    }
}
