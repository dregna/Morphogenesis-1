import Darwin
import Foundation

/// The records of retired branches on disk, for as far back as there is room.
///
/// New ones are only ever added at the end, in batches that can be told by a mark and a
/// checksum, so one that was cut off or damaged costs nothing but itself. Once the file has
/// half the permitted size it becomes the older of two, in place of the one before it.
///
///     batch: mark (4) · length (4) · checksum (8) · format version (4) · seed (8) · records
final class ArchiveLog {
    private let directory: URL
    private let limit: Int

    private var current: URL { directory.appendingPathComponent("archive.log") }
    private var older: URL { directory.appendingPathComponent("archive-older.log") }
    private static let mark: [UInt8] = [0x89, 0x52, 0x45, 0x43], prefix = 16

    /// `limit` in bytes, for both files together.
    init(directory: URL, limit: Int) {
        self.directory = directory
        self.limit = limit
    }

    func append(_ records: [ArchivedBranch], seed: UInt64) throws {
        guard !records.isEmpty else { return }
        var content = ByteWriter()
        content.put(UInt32(SaveFile.formatVersion))
        content.put(seed)
        ArchivedBranch.write(records, to: &content)
        var batch = ByteWriter()
        batch.put(raw: Self.mark)
        batch.put(UInt32(content.bytes.count))
        batch.put(SaveContainer.checksum(content.bytes))
        batch.put(raw: content.bytes)

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw SaveError.notWritten(error.localizedDescription)
        }
        let size = try? FileManager.default.attributesOfItem(atPath: current.path)[.size] as? Int
        if let size, size > 0, size + batch.bytes.count > limit / 2, rename(current.path, older.path) != 0 {
            throw SafeFile.failure()
        }
        let file = open(current.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw SafeFile.failure() }
        defer { close(file) }
        try SafeFile.append(Data(batch.bytes), to: file)
        guard fsync(file) == 0 else { throw SafeFile.failure() }
    }

    /// All records that belong to a life with this seed, oldest first. A life that was taken
    /// up from an earlier save retires the same branches again; each is told of once.
    func records(seed: UInt64) throws -> [ArchivedBranch] {
        var result: [ArchivedBranch] = [], known: Set<BranchID> = []
        for url in [older, current] where FileManager.default.fileExists(atPath: url.path) {
            try Self.scan(try SafeFile.read(url)) { owner, records in
                guard owner == seed else { return }
                for record in records where known.insert(record.id).inserted { result.append(record) }
            }
        }
        return result
    }

    /// Goes through the batches, past whatever is none.
    private static func scan(_ data: Data, _ visit: (UInt64, [ArchivedBranch]) -> Void) throws {
        let bytes = [UInt8](data)
        var start = 0
        while bytes.count - start >= prefix {
            guard let content = batch(at: start, in: bytes) else {
                start += 1
                continue
            }
            var reader = ByteReader(content, version: 0)
            let version = Int(try reader.uint32())
            guard version <= SaveFile.formatVersion else { throw SaveError.newerVersion(version) }
            reader = ByteReader(Array(content.dropFirst(4)), version: version)
            visit(try reader.uint64(), try ArchivedBranch.list(reading: &reader))
            start += prefix + content.count
        }
    }

    private static func batch(at start: Int, in bytes: [UInt8]) -> [UInt8]? {
        guard bytes[start] == mark[0], bytes[start..<start + mark.count].elementsEqual(mark) else { return nil }
        var head = ByteReader(Array(bytes[start + mark.count..<start + prefix]), version: 0)
        guard let size = try? Int(head.uint32()), let sum = try? head.uint64(),
              size <= bytes.count - start - prefix else { return nil }
        let content = Array(bytes[start + prefix..<start + prefix + size])
        return SaveContainer.checksum(content) == sum ? content : nil
    }
}
