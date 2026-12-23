import Darwin
import Foundation

/// The records of retired branches on disk, for as far back as there is room.
///
/// New ones are only ever added at the end, in batches that can be told by a mark and a
/// checksum, so one that was cut off or damaged costs nothing but itself. Once the file has
/// half the permitted size it becomes the older of two, in place of the one before it.
///
///     batch: mark (4) · length (4) · checksum (8) · format version (4) · life (16) · records
final class ArchiveLog {
    private let directory: URL
    private let limit: Int

    private var current: URL { directory.appendingPathComponent("archive.log") }
    private var older: URL { directory.appendingPathComponent("archive-older.log") }
    private static let mark: [UInt8] = [0x89, 0x52, 0x45, 0x43], prefix = 16
    /// What comes after these sixteen bytes is no longer than this, so that a damaged length
    /// is of little consequence. The records of a batch take at most half of it.
    private static let longest = 1 << 20, records = 1000

    /// `limit` in bytes, for both files together.
    init(directory: URL, limit: Int) {
        self.directory = directory
        self.limit = limit
    }

    func append(_ records: [ArchivedBranch], life: UUID) throws {
        for start in stride(from: 0, to: records.count, by: Self.records) {
            try add(Array(records[start..<min(start + Self.records, records.count)]), life: life)
        }
    }

    private func add(_ records: [ArchivedBranch], life: UUID) throws {
        var content = ByteWriter()
        content.put(UInt32(SaveFile.formatVersion))
        content.put(raw: withUnsafeBytes(of: life.uuid) { [UInt8]($0) })
        ArchivedBranch.write(records, to: &content)
        var batch = ByteWriter()
        batch.put(raw: Self.mark)
        batch.put(UInt32(content.bytes.count))
        batch.put(SaveContainer.checksum(content.bytes))
        batch.put(raw: content.bytes)

        let changed = try SafeFile.makeDirectory(directory)
        let size = try? FileManager.default.attributesOfItem(atPath: current.path)[.size] as? Int
        let isFull = size.map { $0 > 0 && $0 + batch.bytes.count > limit / 2 } ?? false
        if isFull, rename(current.path, older.path) != 0 { throw SafeFile.failure() }
        let file = open(current.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw SafeFile.failure() }
        defer { close(file) }
        try SafeFile.append(Data(batch.bytes), to: file)
        // Not down to the disk itself: a batch that a loss of power takes is no great loss.
        guard fsync(file) == 0 else { throw SafeFile.failure() }
        if size ?? 0 == 0 || isFull { try (changed + [directory]).forEach(SafeFile.settleDirectory) }
    }

    /// All records that belong to this life, oldest first. One that was taken up from an
    /// earlier save retires the same branches again; each is told of once.
    func records(life: UUID) throws -> [ArchivedBranch] {
        let wanted = withUnsafeBytes(of: life.uuid) { [UInt8]($0) }
        var result: [ArchivedBranch] = [], known: Set<BranchID> = []
        for url in [older, current] where try SafeFile.exists(url) {
            try Self.scan([UInt8](SafeFile.read(url, most: max(limit, SaveContainer.longestFile)))) { reader in
                guard try reader.raw(16) == wanted else { return }
                for record in try ArchivedBranch.list(reading: &reader) where known.insert(record.id).inserted {
                    result.append(record)
                }
            }
        }
        return result
    }

    /// Goes through the batches, past whatever is none. Returns how many bytes it has checked,
    /// which is never more than a few times their number.
    @discardableResult
    static func scan(_ bytes: [UInt8], _ visit: (inout ByteReader) throws -> Void) throws -> Int {
        var start = 0, checked = 0
        // A batch that was cut off has sound ones within the length it gives, so these are looked
        // for from its beginning on. Only what is made to delay has this much of that.
        var patience = bytes.count + 4 * longest
        while bytes.count - start >= prefix {
            guard let size = length(at: start, in: bytes) else {
                start += 1
                continue
            }
            let content = Array(bytes[start + prefix..<start + prefix + size])
            checked += size
            guard SaveContainer.checksum(content) == checksum(at: start, in: bytes) else {
                patience -= size
                start += patience > 0 ? 1 : prefix + size
                continue
            }
            var reader = ByteReader(content, version: 0)
            let version = Int(try reader.uint32())
            guard version <= SaveFile.formatVersion else { throw SaveError.newerVersion(version) }
            reader = ByteReader(Array(content.dropFirst(4)), version: version)
            try visit(&reader)
            start += prefix + size
        }
        return checked
    }

    /// Of the content of a batch that seems to begin here.
    private static func length(at start: Int, in bytes: [UInt8]) -> Int? {
        guard bytes[start] == mark[0], bytes[start..<start + mark.count].elementsEqual(mark) else { return nil }
        let size = (0..<4).reduce(0) { $0 | Int(bytes[start + 4 + $1]) << (8 * $1) }
        return size <= min(longest, bytes.count - start - prefix) ? size : nil
    }

    private static func checksum(at start: Int, in bytes: [UInt8]) -> UInt64 {
        (0..<8).reduce(0) { $0 | UInt64(bytes[start + 8 + $1]) << UInt64(8 * $1) }
    }
}
