/// One Fibonacci milestone reached by a growing length.
public struct Crossing: Codable, Equatable {
    /// 0 for a clock's first milestone, then 1, 2, …
    public let ordinal: Int
    /// The physical length at which the milestone lies.
    public let length: Double
}

/// A branch's independent developmental clock. Thresholds are `unit · F(n)`,
/// starting by default at F(5) = 5: 5, 8, 13, 21, …
public struct FibonacciClock: Codable, Equatable {
    public let unit: Double
    public let firstIndex: Int
    public private(set) var previousThreshold: Double
    public private(set) var nextThreshold: Double
    public private(set) var eventCount: Int

    public init(unit: Double, firstIndex: Int = 5) {
        precondition(unit > 0 && unit.isFinite && firstIndex > 0, "invalid Fibonacci clock")
        self.unit = unit
        self.firstIndex = firstIndex
        previousThreshold = 0
        nextThreshold = unit * Fibonacci.value(firstIndex)
        eventCount = 0
    }

    /// The milestones in (from, to], ascending.
    ///
    /// The clock remembers which milestones it has reported, and that memory wins over
    /// `from`: none is reported twice if a length shrinks and regrows, and none is lost
    /// if a caller leaves a gap between calls. For contiguous calls the two agree.
    public mutating func crossings(from: Double, to: Double) -> [Crossing] {
        precondition(to.isFinite, "length must be finite")
        var result: [Crossing] = []
        while nextThreshold <= to {
            result.append(Crossing(ordinal: eventCount, length: nextThreshold))
            eventCount += 1
            previousThreshold = nextThreshold
            // Recomputed from the index so that no rounding accumulates.
            nextThreshold = unit * Fibonacci.value(firstIndex + eventCount)
        }
        return result
    }

    func write(to writer: inout ByteWriter) {
        writer.put(unit)
        writer.put(firstIndex)
        writer.put(eventCount)
    }

    /// The thresholds follow from the count.
    init(reading reader: inout ByteReader) throws {
        // With a unit of zero, or thresholds that rounding keeps from rising, `crossings`
        // would never end.
        unit = try reader.double(in: 1e-6...1e6, "threshold unit")
        firstIndex = try reader.int(in: 1...SimConfig.lastThresholdIndex, "first threshold")
        eventCount = try reader.int(in: 0...SimConfig.lastThresholdIndex, "milestones")
        previousThreshold = eventCount == 0 ? 0 : unit * Fibonacci.value(firstIndex + eventCount - 1)
        nextThreshold = unit * Fibonacci.value(firstIndex + eventCount)
    }
}
