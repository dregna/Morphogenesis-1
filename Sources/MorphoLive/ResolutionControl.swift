import Foundation
import MorphoRender

/// Chooses how many pixels are drawn, so that the GPU keeps to its time. It bears on nothing but the sharpness of the
/// picture, and changes that in steps so small, and so seldom, that none of them is seen.
public struct ResolutionControl: Equatable, Sendable {
    /// Steps down from full size, each by `ratio` on a side.
    public private(set) var step = 0
    /// Seconds of the GPU for a frame.
    public var budget: Double
    /// Nil until there is enough to go by.
    private var time: Double?
    private var ignored = 0
    private var sinceChange = 0.0, roomFor = 0.0

    static let ratio = 0.95, lowest = 10
    /// What does not depend on the number of pixels, as a share: shadows, and working out what to draw.
    private static let fixedShare = 0.35

    public init(budget: Double) { self.budget = budget }

    /// Of the full width and height.
    public var scale: Double { pow(Self.ratio, Double(step)) }
    public var isAtLowest: Bool { step == Self.lowest }

    /// Takes note of a frame that took the GPU `gpuTime` seconds, `dt` after the one before.
    public mutating func add(gpuTime: Double, dt: Double) {
        guard gpuTime.isFinite, gpuTime > 0, dt.isFinite, dt > 0 else { return }
        // These were begun before the change, or are the first in new memory.
        if ignored > 0 {
            ignored -= 1
            return
        }
        // Quick to see that it is too much, and slow to believe that it is less.
        let before = time ?? gpuTime, ease = gpuTime > before ? 0.15 : 0.6, now = before + (gpuTime - before) * (1 - exp(-min(dt, 0.1) / ease))
        time = now
        sinceChange += dt
        if now > 0.9 * budget, step < Self.lowest, sinceChange > 0.4 {
            change(by: 1)
        } else if step > 0, now * (Self.fixedShare + (1 - Self.fixedShare) / (Self.ratio * Self.ratio)) < 0.82 * budget {
            roomFor += dt
            if roomFor > 2.5 { change(by: -1) }
        } else {
            roomFor = 0
        }
    }

    private mutating func change(by steps: Int) {
        step += steps
        (time, ignored, sinceChange, roomFor) = (nil, 4, 0, 0)
    }

    /// As at the start, for another profile or another life.
    public mutating func reset() { self = ResolutionControl(budget: budget) }

    /// The size of the picture for a window of so many pixels. A profile says how many pixels there are at most, and the
    /// window their proportions; there are never more than the window has.
    public static func size(profile: RenderProfile, window: SIMD2<Int>, scale: Double = 1) -> SIMD2<Int> {
        let width = Double(max(window.x, 1)), height = Double(max(window.y, 1)), pixels = Double(profile.width * profile.height)
        let share = min((pixels / (width * height)).squareRoot(), 1) * scale
        func even(_ value: Double) -> Int { max(Int((value / 2).rounded()) * 2, 16) }
        return SIMD2(even(width * share), even(height * share))
    }
}

/// How many refreshes of the display each frame stays. An even pace that can be kept looks better than a faster one that cannot.
public struct FramePacer: Equatable, Sendable {
    /// Seconds from one refresh to the next.
    public var refresh: Double
    /// Seconds from one frame to the next that are aimed at.
    public static let target = 1.0 / 30
    public private(set) var refreshesPerFrame: Int
    private var time: Double?, sinceChange = 0.0, roomFor = 0.0

    public init(refresh: Double) {
        self.refresh = (1.0 / 400...1.0 / 10).contains(refresh) ? refresh : 1.0 / 60
        refreshesPerFrame = 1
        refreshesPerFrame = usual
    }

    /// For what the machine can do easily.
    private var usual: Int { max(Int((Self.target / refresh).rounded()), 1) }
    /// Seconds from one frame to the next.
    public var interval: Double { Double(refreshesPerFrame) * refresh }

    /// Takes note of a frame that takes the GPU `gpuTime`. `canYield` says whether it might take less by other means.
    public mutating func add(gpuTime: Double, dt: Double, canYield: Bool) {
        guard gpuTime.isFinite, gpuTime > 0, dt.isFinite, dt > 0 else { return }
        let now = (time ?? gpuTime) + (gpuTime - (time ?? gpuTime)) * (1 - exp(-min(dt, 0.2) / 0.5))
        time = now
        sinceChange += dt
        let needed = min(max(Int((now * 1.05 / refresh).rounded(.up)), usual), 60)
        if needed > refreshesPerFrame, !canYield, sinceChange > 0.5 {
            (refreshesPerFrame, sinceChange, roomFor) = (needed, 0, 0)
        } else if refreshesPerFrame > usual, canYield || now * 1.15 < Double(refreshesPerFrame - 1) * refresh {
            roomFor += dt
            if roomFor > 2 { (refreshesPerFrame, sinceChange, roomFor) = (max(refreshesPerFrame - 1, usual), 0, 0) }
        } else {
            roomFor = 0
        }
    }
}
