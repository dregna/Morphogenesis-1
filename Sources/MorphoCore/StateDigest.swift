/// A 64-bit hash of exact bit patterns, sensitive to order.
struct StateDigest {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    mutating func add(_ word: UInt64) {
        value = (value ^ word) &* 0x9E37_79B9_7F4A_7C15
        value ^= value >> 32
    }

    mutating func add(_ number: Double) { add(number.bitPattern) }

    mutating func add(_ number: Int) { add(UInt64(bitPattern: Int64(number))) }

    mutating func add(_ vector: SIMD3<Double>) {
        add(vector.x)
        add(vector.y)
        add(vector.z)
    }
}
