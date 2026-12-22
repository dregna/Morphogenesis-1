import Foundation
import Testing
@testable import MorphoCore

@Suite struct RandomStreamTests {
    private func draw(_ stream: inout RandomStream, _ count: Int) -> [UInt64] {
        (0..<count).map { _ in stream.next() }
    }

    // Published reference outputs of the three algorithms.
    @Test func xoshiroMatchesReferenceVector() {
        var stream = RandomStream(state: (1, 2, 3, 4))
        #expect(draw(&stream, 5) == [11520, 0, 1509978240, 1215971899390074240, 1216172134540287360])
    }

    @Test func splitmixMatchesReferenceVector() {
        var x: UInt64 = 1234567
        let out = (0..<3).map { _ in RandomStream.splitmix64(&x) }
        #expect(out == [6457827717110365317, 3203168211198807973, 9817491932198370423])
    }

    @Test func labelHashIsFNV1a() {
        #expect(RandomStream.fnv1a("") == 0xcbf29ce484222325)
        #expect(RandomStream.fnv1a("a") == 0xaf63dc4c8601ec8c)
    }

    @Test func sameSeedAndLabelReproduce() {
        var a = RandomStream(seed: 42, label: "growth")
        var b = RandomStream(seed: 42, label: "growth")
        #expect(draw(&a, 1000) == draw(&b, 1000))
    }

    @Test func labelsAndSeedsGiveIndependentStreams() {
        var seen = Set<UInt64>()
        for seed: UInt64 in [0, 1, 42] {
            for label in ["growth", "environment", "camera", "decoration"] {
                var s = RandomStream(seed: seed, label: label)
                seen.formUnion(draw(&s, 100))
            }
        }
        #expect(seen.count == 1200)
    }

    @Test func drawingFromOneStreamDoesNotAffectAnother() {
        var growth = RandomStream(seed: 7, label: "growth")
        var camera = RandomStream(seed: 7, label: "camera")
        _ = draw(&camera, 500)
        var fresh = RandomStream(seed: 7, label: "growth")
        #expect(draw(&growth, 50) == draw(&fresh, 50))
    }

    @Test func codableRoundTripResumesMidStream() throws {
        var stream = RandomStream(seed: 9, label: "environment")
        _ = draw(&stream, 17)
        _ = stream.gaussian()
        var copy = try JSONDecoder().decode(RandomStream.self, from: JSONEncoder().encode(stream))
        #expect(copy == stream)
        #expect(copy.gaussian() == stream.gaussian())
        #expect(draw(&copy, 20) == draw(&stream, 20))
    }

    @Test func unitAndRangeStayInBoundsAndAreUniform() {
        var stream = RandomStream(seed: 3, label: "growth")
        var sum = 0.0
        for _ in 0..<100_000 {
            let u = stream.unit()
            #expect(u >= 0 && u < 1)
            sum += u
            let r = stream.range(-2, 5)
            #expect(r >= -2 && r < 5)
        }
        #expect(abs(sum / 100_000 - 0.5) < 0.005)
    }

    @Test func gaussianIsStandardNormalWithoutCache() {
        var stream = RandomStream(seed: 11, label: "growth")
        var sum = 0.0, squares = 0.0
        let n = 200_000
        for _ in 0..<n {
            let g = stream.gaussian()
            #expect(g.isFinite)
            sum += g
            squares += g * g
        }
        #expect(abs(sum / Double(n)) < 0.01)
        #expect(abs(squares / Double(n) - 1) < 0.02)

        // Each call consumes exactly two words: nothing is held back.
        var a = RandomStream(seed: 5, label: "growth")
        var b = a
        _ = a.gaussian()
        _ = b.next()
        _ = b.next()
        #expect(a == b)
    }
}
