import Foundation

/// A newborn is small, and is shown so (SPEC §22, "preserve the viewer's sense of physical scale"): from as far away as if the
/// dark around it had a size of its own. As the body grows, the eye eases back from it, always by less than it grows, until it
/// fills the picture like any other. From then on nothing of this is left.
extension WorldView {
    /// At the size of a few great limbs nothing is left of it.
    private static let grown = 26.0
    /// How far the eye keeps from a point. Seen from there, the seedling is a thread.
    private static let solitude = 34.0
    /// Distance of a usual view of the whole, in radii of the body.
    private static let usualDistance = 5.0

    static func remoteness(ofRadius radius: Double) -> Double { solitude * (1 - smooth(radius / grown)) }

    /// How far the eye keeps from a body of this size, besides what it needs to see it.
    var remoteness: Double { Self.remoteness(ofRadius: radius) }

    /// Whether it is still too small to fill the picture by itself. Then it is looked at as a whole.
    public var isYoung: Bool { remoteness > 0 }

    /// Whether there is as yet hardly more than a lone limb. Then most of the picture is empty, and that is as it should be.
    var isNewborn: Bool { remoteness > 0.5 * Self.solitude }

    /// 1 for a newborn, 0 for a body that fills the picture by itself.
    static func loneliness(ofRadius radius: Double) -> Double { smooth(2 * remoteness(ofRadius: radius) / solitude) }

    /// The distance from which something is seen that would else be seen from `distance`.
    func withdrawn(_ distance: Double) -> Double { remoteness > 0 ? hypot(distance, remoteness) : distance }

    /// By how much a view of the whole body goes further off while the body grows from one radius to another.
    static func widening(from: Double, to: Double) -> Double {
        let (near, far) = (remoteness(ofRadius: from), remoteness(ofRadius: to))
        guard near > 0 || far > 0 else { return to / from }
        return hypot(usualDistance * to, far) / hypot(usualDistance * from, near)
    }

    /// The size of the body as it counts for how near something is looked at: a newborn's is that of the space around it.
    var span: Double { remoteness > 0 ? withdrawn(Self.usualDistance * radius) / Self.usualDistance : radius }
}
