import simd

/// How fast the body widens and wanders, by what has been seen of it. What the camera knows is up to some seconds old, and it takes
/// its time to go back, so that a young body would grow out of a picture made for what it was.
struct Growth: Codable, Equatable, Sendable {
    private var tick = -1
    /// Seconds since it was last seen anew.
    private var age = 0.0
    private var center = SIMD3<Double>.zero, radius = 1.0
    /// Per second.
    private var centerRate = SIMD3<Double>.zero, radiusRate = 0.0

    mutating func see(_ world: WorldView, after dt: Double) {
        age += dt
        guard world.tick != tick else {
            // It rests, or time stands still.
            if age > 4 { (centerRate, radiusRate) = (centerRate * exp(-dt), radiusRate * exp(-dt)) }
            return
        }
        // Of the same body, a moment ago.
        if tick >= 0, world.tick > tick, age < 6, world.radius < 1.6 * radius {
            let share = 0.5, span = max(age, 0.2)
            centerRate += share * ((world.center - center) / span - centerRate)
            radiusRate += share * ((world.radius - radius) / span - radiusRate)
        } else {
            (centerRate, radiusRate) = (.zero, 0)
        }
        (tick, age, center, radius) = (world.tick, 0, world.center, world.radius)
    }

    /// Whether every number is one that it could have come to by itself.
    var isSound: Bool {
        tick >= -1 && (0...1e12).contains(age) && isPlace(center) && (0.5...1e5).contains(radius) && simd_length(centerRate) < 1e4 && abs(radiusRate) < 1e4
    }

    /// By how much it will be larger than when it was last seen, and moved, so many seconds from now. Never smaller.
    func ahead(by seconds: Double) -> (factor: Double, shift: SIMD3<Double>) {
        let span = min(age, 2) + seconds
        return (1 + min(max(radiusRate * span / radius, 0), 0.6), clamped(centerRate * span, to: 0.5 * radius))
    }
}
