import Darwin
import Foundation

/// Files that are either written completely or not at all.
enum SafeFile {
    /// Begins the names of files that are still being written.
    static let unfinished = ".unfinished-"

    /// Moments at which a test can let a write break off.
    enum Moment { case begun, halfWritten, written }

    /// Writes to a file of another name in the same directory, sees it safely on the disk, and
    /// only then gives it its name. Whatever goes wrong before, a file that has that name
    /// already remains as it was. Unless `replacing`, one that is there is never touched.
    static func write(_ data: Data, to url: URL, replacing: Bool, watch: ((Moment) throws -> Void)? = nil) throws {
        let directory = url.deletingLastPathComponent(), name = url.lastPathComponent
        // Said before all the work, and once more at the end.
        if !replacing, FileManager.default.fileExists(atPath: url.path) { throw SaveError.alreadyExists(name) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw SaveError.notWritten(error.localizedDescription)
        }
        let temporary = directory.appendingPathComponent(unfinished + UUID().uuidString)
        let file = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw failure() }
        do {
            defer { close(file) }
            try watch?(.begun)
            try append(data.prefix(data.count / 2), to: file)
            try watch?(.halfWritten)
            try append(data.dropFirst(data.count / 2), to: file)
            try settle(file)
            try watch?(.written)
        } catch {
            unlink(temporary.path)
            throw error
        }
        guard move(temporary, to: url, replacing: replacing) else {
            let reason = errno == EEXIST ? SaveError.alreadyExists(name) : failure()
            unlink(temporary.path)
            throw reason
        }
        settleDirectory(directory)
    }

    private static func move(_ source: URL, to target: URL, replacing: Bool) -> Bool {
        if replacing { return rename(source.path, target.path) == 0 }
        if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 { return true }
        // Some file systems cannot do that in one go.
        guard errno == ENOTSUP else { return false }
        guard access(target.path, F_OK) != 0 else {
            errno = EEXIST
            return false
        }
        return rename(source.path, target.path) == 0
    }

    static func append(_ data: Data, to file: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(file, buffer.baseAddress! + offset, buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw failure() }
                offset += count
            }
        }
    }

    /// Down to the disk itself where that can be asked for, not only as far as its cache.
    static func settle(_ file: Int32) throws {
        if fcntl(file, F_FULLFSYNC) == 0 { return }
        guard fsync(file) == 0 else { throw failure() }
    }

    /// So that the new name survives a loss of power as well.
    static func settleDirectory(_ directory: URL) {
        let file = open(directory.path, O_RDONLY)
        guard file >= 0 else { return }
        fsync(file)
        close(file)
    }

    static func failure() -> SaveError { .notWritten(String(cString: strerror(errno))) }

    static func read(_ url: URL, mapped: Bool = false) throws -> Data {
        do {
            return try Data(contentsOf: url, options: mapped ? .mappedIfSafe : [])
        } catch {
            throw SaveError.unreadable(error.localizedDescription)
        }
    }

    /// The names in a directory, sorted; none if there is no such directory.
    static func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }
}
