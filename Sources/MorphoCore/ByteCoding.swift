import simd

/// Lays values out one after the other: little-endian, exact to the bit, without names or
/// padding. What is written must be read back by `ByteReader` in the same order.
struct ByteWriter {
    private(set) var bytes: [UInt8] = []

    mutating func reserve(_ count: Int) { bytes.reserveCapacity(bytes.count + count) }

    private mutating func putWord<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func put(_ value: UInt8) { bytes.append(value) }
    mutating func put(_ value: UInt32) { putWord(value) }
    mutating func put(_ value: UInt64) { putWord(value) }
    mutating func put(_ value: Int) { putWord(Int64(value)) }
    mutating func put(_ value: Bool) { bytes.append(value ? 1 : 0) }
    mutating func put(_ value: Float) { putWord(value.bitPattern) }
    mutating func put(_ value: Double) { putWord(value.bitPattern) }

    mutating func put(_ value: SIMD2<Double>) {
        put(value.x)
        put(value.y)
    }

    mutating func put(_ value: SIMD3<Double>) {
        put(value.x)
        put(value.y)
        put(value.z)
    }

    mutating func put(_ value: SIMD8<Float>) {
        for index in value.indices { put(value[index]) }
    }

    mutating func put(_ value: Int?) {
        put(value != nil)
        if let value { put(value) }
    }

    mutating func put(_ value: Double?) {
        put(value != nil)
        if let value { put(value) }
    }

    /// Without their number.
    mutating func put(raw content: [UInt8]) { bytes.append(contentsOf: content) }

    /// With their number.
    mutating func put(block content: [UInt8]) {
        put(content.count)
        put(raw: content)
    }
}

/// Reads what a `ByteWriter` wrote. It trusts nothing: whatever cannot be is refused with
/// `SaveError.corrupt`, and nothing is allocated before the bytes for it have been seen.
struct ByteReader {
    /// The format version of the file, for types that have changed since.
    let version: Int
    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ bytes: [UInt8], version: Int) {
        self.bytes = bytes
        self.version = version
    }

    var remaining: Int { bytes.count - offset }

    /// No quantity in a life comes near this. Numbers up to here can be multiplied with one
    /// another without ever becoming infinite.
    static let largest = 1e12

    private mutating func word<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard remaining >= size else { throw SaveError.corrupt("content ends early") }
        defer { offset += size }
        return bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    func require(_ holds: Bool, _ what: @autoclosure () -> String) throws {
        if !holds { throw SaveError.corrupt(what()) }
    }

    mutating func byte() throws -> UInt8 { try word(UInt8.self) }
    mutating func uint32() throws -> UInt32 { try word(UInt32.self) }
    mutating func uint64() throws -> UInt64 { try word(UInt64.self) }

    mutating func bool() throws -> Bool {
        let value = try byte()
        try require(value <= 1, "neither true nor false")
        return value == 1
    }

    mutating func int(in range: ClosedRange<Int>, _ what: String) throws -> Int {
        let value = Int(try word(Int64.self))
        try require(range.contains(value), "\(what) \(value)")
        return value
    }

    /// A count of things that take at least `size` bytes each.
    mutating func count(ofSize size: Int, _ what: String) throws -> Int {
        let value = try int(in: 0...Int.max, "number of \(what)")
        try require(value <= remaining / size, "number of \(what) \(value)")
        return value
    }

    mutating func float() throws -> Float {
        let value = Float(bitPattern: try word(UInt32.self))
        try require(abs(value) <= Float(Self.largest), "number \(value)")
        return value
    }

    mutating func double() throws -> Double {
        let value = Double(bitPattern: try word(UInt64.self))
        try require(abs(value) <= Self.largest, "number \(value)")
        return value
    }

    mutating func double(in range: ClosedRange<Double>, _ what: String) throws -> Double {
        let value = Double(bitPattern: try word(UInt64.self))
        try require(range.contains(value), "\(what) \(value)")
        return value
    }

    mutating func vector2() throws -> SIMD2<Double> { SIMD2(try double(), try double()) }

    mutating func vector3() throws -> SIMD3<Double> { SIMD3(try double(), try double(), try double()) }

    mutating func vector8() throws -> SIMD8<Float> {
        var value = SIMD8<Float>.zero
        for index in value.indices { value[index] = try float() }
        return value
    }

    mutating func optionalInt(in range: ClosedRange<Int>, _ what: String) throws -> Int? {
        try bool() ? try int(in: range, what) : nil
    }

    mutating func optionalDouble() throws -> Double? { try bool() ? try double() : nil }

    mutating func raw(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= remaining else { throw SaveError.corrupt("content ends early") }
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }

    mutating func block() throws -> [UInt8] { try raw(try count(ofSize: 1, "bytes")) }

    func finish() throws { try require(remaining == 0, "\(remaining) bytes left over") }
}

/// Limits within which what is loaded can live on safely. They lie far beyond anything that
/// grows; between them and the truth only the checksum decides.
enum Plausible {
    /// Of lengths along a branch.
    static let extent = 1e6
    /// Of positions. A life without a centre moves on for as long as it lasts, by less than a length per second.
    static let distance = 1e9
    /// Of limbs that hang one from another. A longer chain could not even be let go of.
    static let chain = 4096
    /// Of limbs, sheets and what is sensed of them.
    static let radius = 1000.0
    static let count = 1 << 43
    /// Of a limb. The longest that have been seen have some thousand.
    static let nodes = 1 << 20
    /// Of limbs and sheets, for two hundred years at ten times the usual rate of births. `SpatialHash` has room for twice as many, and so for what is yet to come.
    static let ids = 0...(1 << 39)
}
