import Testing
@testable import MorphoCore
@testable import MorphoRender

struct SlotPoolTests {
    /// Runs come and go for long, never more than so many at a time.
    @Test func churnDoesNotUseThePoolUp() {
        var pool = SlotPool(smallest: 32, capacity: 1 << 10)
        var random = SystemlessRandom(state: 7), runs: [(start: Int, count: Int)] = []
        var capacityAfterStart = 0, mostUsed = 0
        for step in 0..<60_000 {
            if runs.count < 200 || (runs.count < 300 && random.next() % 2 == 0) {
                let count = 1 + Int(random.next() % 900)
                runs.append((pool.allocate(count), count))
            } else {
                let run = runs.remove(at: Int(random.next() % UInt64(runs.count)))
                pool.release(run.start, count: run.count)
            }
            mostUsed = max(mostUsed, pool.used)
            if step == 6_000 { capacityAfterStart = pool.capacity }
            if step % 5_000 == 0 {
                let taken = runs.map { $0.start..<$0.start + pool.size(for: $0.count) }.sorted { $0.lowerBound < $1.lowerBound }
                #expect(zip(taken, taken.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound })
                #expect(taken.last!.upperBound <= pool.capacity)
                #expect(taken.reduce(0) { $0 + $1.count } == pool.used)
            }
        }
        #expect(pool.capacity == capacityAfterStart)
        #expect(pool.capacity <= 4 * mostUsed)

        // All free again, and in one piece.
        for run in runs { pool.release(run.start, count: run.count) }
        #expect(pool.used == 0)
        let capacity = pool.capacity
        #expect(pool.allocate(capacity) == 0)
        #expect(pool.capacity == capacity)
    }

    @Test func freedRunsAreGivenOutAgain() {
        var pool = SlotPool(smallest: 32, capacity: 1 << 10)
        let first = pool.allocate(100), second = pool.allocate(100)
        #expect(first != second)
        pool.release(first, count: 100)
        #expect(pool.allocate(70) == first)
    }
}

/// A plain generator, so that every run of a test is the same.
struct SystemlessRandom {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
