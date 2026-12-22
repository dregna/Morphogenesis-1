/// How much a frame may cost. Never bears on the organism.
public struct RenderProfile: Equatable {
    public enum Kind: String, CaseIterable { case development, interactive, exhibition }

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

    /// 1280 × 720.
    public static let development = RenderProfile(kind: .development, width: 1280, height: 720, tolerance: 0.4,
                                                  largestTurn: 0.35, minimumRadius: 0.6)
    /// 1920 × 1080.
    public static let interactive = RenderProfile(kind: .interactive, width: 1920, height: 1080, tolerance: 0.25,
                                                  largestTurn: 0.25, minimumRadius: 0.6)
    /// Any size up to 5120 × 2880.
    public static func exhibition(width: Int = 3840, height: Int = 2160) -> RenderProfile {
        RenderProfile(kind: .exhibition, width: min(max(width, 1), 5120), height: min(max(height, 1), 2880),
                      tolerance: 0.15, largestTurn: 0.15, minimumRadius: 0.6)
    }

    public static func named(_ kind: Kind) -> RenderProfile {
        switch kind {
        case .development: return .development
        case .interactive: return .interactive
        case .exhibition: return .exhibition()
        }
    }
}
