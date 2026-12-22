import Testing
@testable import MorphoCore

@Suite struct ConstantsTests {
    @Test func goldenConstants() {
        #expect(abs(Golden.phi - 1.618033988749895) < 1e-12)
        #expect(abs(Golden.phi * Golden.phi - Golden.phi - 1) < 1e-12)
        #expect(abs(Golden.goldenAngle * 180 / Double.pi - 137.50776405003785) < 1e-12)
        #expect(abs(Golden.spiralB - 0.30634896253003313) < 1e-12)
    }

    @Test func fibonacciStartsWithSpecSequence() {
        let expected: [Double] = [0, 1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233, 377, 610, 987, 1597]
        #expect((0..<expected.count).map(Fibonacci.value) == expected)
    }

    @Test func fibonacciIsGeneratedBeyondAnyTableAndStaysExact() {
        // F(78) is the last value below 2^53.
        #expect(Fibonacci.value(78) == 8_944_394_323_791_464)
        for n in 2...78 {
            #expect(Fibonacci.value(n) == Fibonacci.value(n - 1) + Fibonacci.value(n - 2))
        }
        #expect(abs(Fibonacci.value(200) / Fibonacci.value(199) - Golden.phi) < 1e-12)
    }
}
