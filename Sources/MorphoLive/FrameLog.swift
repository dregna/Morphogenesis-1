import Foundation

/// The times of frames, and what they say.
public struct FrameLog: Sendable {
    /// Seconds from each frame to the next.
    public private(set) var intervals: [Double] = []
    /// Refreshes that a frame stayed longer than it was meant to.
    public private(set) var dropped = 0
    private var last: Double?

    public init() {}

    /// A frame was on display from `time` on, in seconds of any clock, and was meant to be `interval` after the last.
    public mutating func add(at time: Double, meant interval: Double, refresh: Double) {
        defer { last = time }
        guard let last, time > last else { return }
        intervals.append(time - last)
        dropped += max(Int(((time - last - interval) / refresh).rounded()), 0)
    }

    /// There was a break that is nobody's fault.
    public mutating func pause() { last = nil }

    public struct Summary: Codable, Equatable, Sendable {
        public var frames = 0, dropped = 0
        /// In milliseconds.
        public var mean = 0.0, p95 = 0.0, p99 = 0.0, worst = 0.0

        public init() {}
    }

    public var summary: Summary { Summary(of: intervals, dropped: dropped) }
}

extension FrameLog.Summary {
    /// Of times in seconds.
    public init(of times: [Double], dropped: Int = 0) {
        self.init()
        guard !times.isEmpty else { return }
        let sorted = times.sorted()
        func share(_ q: Double) -> Double { sorted[min(Int((q * Double(sorted.count)).rounded(.up)) - 1, sorted.count - 1)] * 1e3 }
        (frames, self.dropped, mean) = (times.count, dropped, times.reduce(0, +) / Double(times.count) * 1e3)
        (p95, p99, worst) = (share(0.95), share(0.99), sorted.last! * 1e3)
    }

    public var text: String { String(format: "mean %.2f ms, p95 %.2f, p99 %.2f, worst %.2f, dropped %d, of %d", mean, p95, p99, worst, dropped, frames) }
}
