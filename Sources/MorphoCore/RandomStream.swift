import Foundation

/// A seeded xoshiro256** generator. Each subsystem owns a stream with its own label,
/// so that drawing from one never disturbs another.
public struct RandomStream: Codable, Equatable {
    private var s0, s1, s2, s3: UInt64

    public init(seed: UInt64, label: String) {
        var x = seed ^ Self.fnv1a(label)
        s0 = Self.splitmix64(&x)
        s1 = Self.splitmix64(&x)
        s2 = Self.splitmix64(&x)
        s3 = Self.splitmix64(&x)
    }

    /// The identity of the child in place `ordinal` of a parent with identity `parent`.
    /// A branch's identity, from which it seeds its own stream, thus depends on its
    /// ancestry alone.
    static func identity(ofChild ordinal: Int, of parent: UInt64) -> UInt64 {
        var x = parent
        x = splitmix64(&x) ^ UInt64(ordinal)
        return splitmix64(&x)
    }

    init(state: (UInt64, UInt64, UInt64, UInt64)) {
        (s0, s1, s2, s3) = state
    }

    public mutating func next() -> UInt64 {
        let result = Self.rotateLeft(s1 &* 5, 7) &* 9
        let t = s1 << 17
        s2 ^= s0
        s3 ^= s1
        s1 ^= s2
        s0 ^= s3
        s2 ^= t
        s3 = Self.rotateLeft(s3, 45)
        return result
    }

    /// Uniform in [0, 1).
    public mutating func unit() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    /// Uniform from `low` towards `high`.
    public mutating func range(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * unit()
    }

    /// Standard normal (Box–Muller). The second value is discarded, so the generator
    /// state alone describes the stream.
    public mutating func gaussian() -> Double {
        let radius = (-2 * log(1 - unit())).squareRoot()
        return radius * cos(2 * Double.pi * unit())
    }

    func digest(into digest: inout StateDigest) {
        for word in [s0, s1, s2, s3] { digest.add(word) }
    }

    func write(to writer: inout ByteWriter) {
        for word in [s0, s1, s2, s3] { writer.put(word) }
    }

    init(reading reader: inout ByteReader) throws {
        (s0, s1, s2, s3) = (try reader.uint64(), try reader.uint64(), try reader.uint64(), try reader.uint64())
        // The one state that a generator never comes to, nor leaves.
        try reader.require(s0 | s1 | s2 | s3 != 0, "random stream")
    }

    static func splitmix64(_ x: inout UInt64) -> UInt64 {
        x &+= 0x9E37_79B9_7F4A_7C15
        var z = x
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    static func fnv1a(_ string: String) -> UInt64 {
        string.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }

    private static func rotateLeft(_ x: UInt64, _ k: Int) -> UInt64 {
        (x << k) | (x >> (64 - k))
    }
}
