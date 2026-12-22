import Foundation
import Testing
@testable import MorphoCore

@Suite struct FibonacciClockTests {
    @Test func startsBeforeFive() {
        let clock = FibonacciClock(unit: 1)
        #expect(clock.previousThreshold == 0)
        #expect(clock.nextThreshold == 5)
        #expect(clock.eventCount == 0)
    }

    @Test func unitScalesThresholds() {
        var clock = FibonacciClock(unit: 0.5)
        #expect(clock.crossings(from: 0, to: 11).map(\.length) == [2.5, 4, 6.5, 10.5])
        #expect(clock.previousThreshold == 10.5)
        #expect(clock.nextThreshold == 17)
    }

    @Test func intervalIsOpenBelowAndClosedAbove() {
        var clock = FibonacciClock(unit: 1)
        #expect(clock.crossings(from: 0, to: 5.0.nextDown).isEmpty)
        #expect(clock.crossings(from: 5.0.nextDown, to: 5) == [Crossing(ordinal: 0, length: 5)])
        #expect(clock.crossings(from: 5, to: 5).isEmpty)
        #expect(clock.crossings(from: 5, to: 8) == [Crossing(ordinal: 1, length: 8)])
    }

    @Test func oneHugeStepEqualsManyTinySteps() {
        var huge = FibonacciClock(unit: 0.37)
        let once = huge.crossings(from: 0, to: 100_000)

        var tiny = FibonacciClock(unit: 0.37)
        var many: [Crossing] = []
        var length = 0.0
        while length < 100_000 {
            let next = min(length + 0.83, 100_000)
            many += tiny.crossings(from: length, to: next)
            length = next
        }
        #expect(once == many)
        #expect(huge == tiny)
        #expect(once.map(\.ordinal) == Array(0..<once.count))
        #expect(once.map(\.length) == (0..<once.count).map { 0.37 * Fibonacci.value(5 + $0) })
        #expect(once.count > 15)
    }

    @Test func neverRepeatsWhenLengthShrinksAndRegrows() {
        var clock = FibonacciClock(unit: 1)
        _ = clock.crossings(from: 0, to: 14)
        #expect(clock.crossings(from: 14, to: 3).isEmpty)
        #expect(clock.crossings(from: 3, to: 14).isEmpty)
        #expect(clock.crossings(from: 14, to: 21).map(\.length) == [21])
    }

    @Test func neverSkipsWhenCallerLeavesAGap() {
        var clock = FibonacciClock(unit: 1)
        #expect(clock.crossings(from: 10, to: 14).map(\.length) == [5, 8, 13])
    }

    @Test func firstThresholdIndexIsAdjustable() {
        var clock = FibonacciClock(unit: 1, firstIndex: 6)
        #expect(clock.crossings(from: 0, to: 21).map(\.length) == [8, 13, 21])
    }

    @Test func codableRoundTripKeepsProgress() throws {
        var clock = FibonacciClock(unit: 1.3, firstIndex: 6)
        _ = clock.crossings(from: 0, to: 40)
        var copy = try JSONDecoder().decode(FibonacciClock.self, from: JSONEncoder().encode(clock))
        #expect(copy == clock)
        #expect(copy.crossings(from: 40, to: 500) == clock.crossings(from: 40, to: 500))
    }
}
