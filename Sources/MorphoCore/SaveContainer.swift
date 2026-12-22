import Compression
import Foundation

/// The file around the content: named sections, each compressed and with a checksum.
///
///     magic (8) · format version (4) · number of sections (4) · length of the file (8)
///     for each section: name (4) · stored length (8) · length (8) · checksum (8)
///     checksum of all of the above (8)
///     the stored sections, in the same order, compressed by LZFSE a megabyte at a time
///
/// All numbers are little-endian. The first twelve bytes will be the same in every later
/// version, so that any program can tell what it has before it. The checksums guard against
/// damage, not against tampering.
struct SaveContainer {
    struct Section: Equatable {
        let name: UInt32
        var content: [UInt8]
    }

    var sections: [Section]

    /// The first byte is no text, and a transfer as text would change the last two.
    static let magic: [UInt8] = [0x89, 0x4D, 0x4F, 0x52, 0x50, 0x48, 0x0D, 0x0A]
    private static let prefix = 24, entry = 28, mostSections = 16
    /// The sections that are read are never longer than this together, uncompressed. A large
    /// life takes 15 MB.
    static let longest = 1 << 28
    /// Nothing gets much longer by being stored.
    static let longestFile = longest + 1 << 20

    /// What is compressed at a time.
    private static let piece = 1 << 20

    static func name(_ text: StaticString) -> UInt32 {
        text.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } }
    }

    subscript(name: UInt32) -> [UInt8]? { sections.first { $0.name == name }?.content }

    var size: Int { sections.reduce(0) { $0 + $1.content.count } }

    // MARK: Writing

    func encode() -> Data {
        var table = ByteWriter(), stored: [[UInt8]] = []
        for section in sections {
            let content = Self.compress(section.content)
            table.put(section.name)
            table.put(content.count)
            table.put(section.content.count)
            table.put(Self.checksum(content))
            stored.append(content)
        }
        var header = ByteWriter()
        header.put(raw: Self.magic)
        header.put(UInt32(SaveFile.formatVersion))
        header.put(UInt32(sections.count))
        header.put(Self.prefix + table.bytes.count + 8 + stored.reduce(0) { $0 + $1.count })
        header.put(raw: table.bytes)
        header.put(Self.checksum(header.bytes))
        var data = Data(header.bytes)
        stored.forEach { data.append(contentsOf: $0) }
        return data
    }

    // MARK: Reading

    /// Reads the sections that are asked for, or all, and the version of the format. Of others
    /// not even the checksum is looked at.
    static func decode(_ data: Data, only wanted: Set<UInt32>? = nil) throws -> (version: Int, container: SaveContainer) {
        func bytes(_ start: Int, _ count: Int) -> [UInt8] {
            [UInt8](data[data.startIndex + start..<data.startIndex + start + count])
        }
        guard bytes(0, min(data.count, magic.count)) == Array(magic.prefix(data.count)) else {
            throw SaveError.corrupt("not a save file")
        }
        guard data.count >= 12 else { throw SaveError.truncated }
        var start = ByteReader(bytes(8, 4), version: 0)
        let version = Int(try start.uint32())
        guard version >= 1 else { throw SaveError.corrupt("format version \(version)") }
        guard version <= SaveFile.formatVersion else { throw SaveError.newerVersion(version) }

        guard data.count >= prefix else { throw SaveError.truncated }
        var head = ByteReader(bytes(12, prefix - 12), version: version)
        let count = Int(try head.uint32()), length = try head.uint64()
        try head.require(count <= mostSections, "\(count) sections")
        let tableEnd = prefix + count * entry
        guard data.count >= tableEnd + 8 else { throw SaveError.truncated }
        var sum = ByteReader(bytes(tableEnd, 8), version: version)
        guard try sum.uint64() == checksum(bytes(0, tableEnd)) else { throw SaveError.corrupt("checksum of the header") }
        guard length <= data.count else { throw SaveError.truncated }

        var table = ByteReader(bytes(prefix, count * entry), version: version)
        var container = SaveContainer(sections: []), offset = tableEnd + 8, room = longest, names: Set<UInt32> = []
        for _ in 0..<count {
            let name = try table.uint32()
            let stored = try table.int(in: 0...data.count - offset, "stored length")
            let raw = try table.int(in: 0...Int.max, "length"), expected = try table.uint64()
            try table.require(names.insert(name).inserted, "a section twice")
            defer { offset += stored }
            if let wanted, !wanted.contains(name) { continue }
            try table.require(raw <= room, "length \(raw)")
            room -= raw
            let content = bytes(offset, stored)
            guard checksum(content) == expected else { throw SaveError.corrupt("checksum of a section") }
            container.sections.append(Section(name: name, content: try expand(content, to: raw)))
        }
        guard offset == data.count, length == data.count else { throw SaveError.corrupt("length of the file") }
        return (version, container)
    }

    // MARK: Content

    /// Any change within eight bytes changes the result, since every step can be undone.
    static func checksum(_ bytes: [UInt8]) -> UInt64 {
        func mix(_ value: UInt64, _ word: UInt64) -> UInt64 {
            let product = (value ^ word) &* 0x9E37_79B9_7F4A_7C15
            return product ^ product >> 32
        }
        return bytes.withUnsafeBytes { buffer in
            var value = mix(0xcbf2_9ce4_8422_2325, UInt64(buffer.count))
            let whole = buffer.count / 8 * 8
            for offset in stride(from: 0, to: whole, by: 8) {
                value = mix(value, UInt64(littleEndian: buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)))
            }
            var rest: UInt64 = 0
            for offset in whole..<buffer.count { rest = rest << 8 | UInt64(buffer[offset]) }
            return mix(value, rest)
        }
    }

    /// In pieces, each after its length and its stored length. These are equal where a piece
    /// would not become shorter and is stored as it is.
    private static func compress(_ content: [UInt8]) -> [UInt8] {
        var writer = ByteWriter()
        for start in stride(from: 0, to: content.count, by: piece) {
            let length = min(piece, content.count - start)
            content.withUnsafeBufferPointer { source in
                let packed = [UInt8](unsafeUninitializedCapacity: length) { buffer, count in
                    // Zero if it does not fit.
                    count = compression_encode_buffer(buffer.baseAddress!, length - 1, source.baseAddress! + start, length,
                                                      nil, COMPRESSION_LZFSE)
                }
                writer.put(UInt32(length))
                writer.put(UInt32(packed.isEmpty ? length : packed.count))
                writer.put(raw: packed.isEmpty ? Array(source[start..<start + length]) : packed)
            }
        }
        return writer.bytes
    }

    /// Never takes more than a piece of memory before it has seen what fills it.
    private static func expand(_ stored: [UInt8], to length: Int) throws -> [UInt8] {
        var reader = ByteReader(stored, version: 0), result: [UInt8] = []
        while reader.remaining > 0 {
            let whole = Int(try reader.uint32()), packed = try reader.raw(Int(try reader.uint32()))
            try reader.require(whole >= 1 && whole <= piece && packed.count <= whole && result.count + whole <= length,
                               "length of a piece")
            if packed.count == whole {
                result += packed
                continue
            }
            let content = [UInt8](unsafeUninitializedCapacity: whole) { buffer, count in
                count = compression_decode_buffer(buffer.baseAddress!, whole, packed, packed.count, nil, COMPRESSION_LZFSE)
            }
            try reader.require(content.count == whole, "compression")
            result += content
        }
        try reader.require(result.count == length, "length of a section")
        return result
    }
}
