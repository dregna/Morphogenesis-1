import Darwin
import Foundation

/// Files that are either written completely or not at all.
enum SafeFile {
    /// Begins the names of files that are still being written.
    static let unfinished = ".unfinished-"

    /// Moments at which a test can let a write break off.
    enum Moment { case begun, halfWritten, written, placed }

    /// Writes to a file of another name in the same directory, sees it safely on the disk, and
    /// only then gives it its name. Whatever goes wrong before, a file that has that name
    /// already remains as it was. Only `notSecured` comes after that. Unless `replacing`, one that is there is never touched.
    static func write(_ data: Data, to url: URL, replacing: Bool, watch: ((Moment) throws -> Void)? = nil) throws {
        let directory = url.deletingLastPathComponent(), name = url.lastPathComponent
        // Said before all the work, and once more at the end.
        if !replacing, FileManager.default.fileExists(atPath: url.path) { throw SaveError.alreadyExists(name) }
        let changed = try makeDirectory(directory)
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
        try watch?(.placed)
        // From the top down, and only now: `notSecured` is to say that the file is there.
        try (changed + [directory]).forEach(settleDirectory)
    }

    /// Makes a directory with all those above it that are missing. Returns the directories that got a new
    /// entry, from the top down. It is for the caller to settle them, once what it wants to do in there is done.
    @discardableResult
    static func makeDirectory(_ url: URL) throws -> [URL] {
        var missing: [URL] = [], place = url.standardizedFileURL
        while place.path != "/", !FileManager.default.fileExists(atPath: place.path) {
            missing.insert(place, at: 0)
            place = place.deletingLastPathComponent()
        }
        do {
            // Also where there is nothing to do, as it complains if this is no directory.
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw SaveError.notWritten(error.localizedDescription)
        }
        return missing.map { $0.deletingLastPathComponent() }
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
        guard isUnsupported(errno), fsync(file) == 0 else { throw failure() }
    }

    /// Whether this error says that a file system does not know `F_FULLFSYNC`, as those on a
    /// network may not. Any other is about the disk or the file.
    static func isUnsupported(_ error: Int32) -> Bool {
        [ENOTSUP, EOPNOTSUPP, ENOTTY, EINVAL].contains(error)
    }

    /// So that the new names in it survive a loss of power as well.
    static func settleDirectory(_ directory: URL) throws {
        let file = open(directory.path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { throw SaveError.notSecured(String(cString: strerror(errno))) }
        defer { close(file) }
        // On a file system that cannot do either for a directory there is nothing more to be done.
        if fcntl(file, F_FULLFSYNC) == 0 || isUnsupported(errno) && (fsync(file) == 0 || isUnsupported(errno)) { return }
        throw SaveError.notSecured(String(cString: strerror(errno)))
    }

    static func failure() -> SaveError { .notWritten(String(cString: strerror(errno))) }

    /// Refuses files longer than `most` before anything is read.
    static func read(_ url: URL, most: Int = SaveContainer.longestFile, mapped: Bool = false) throws -> Data {
        var info = stat()
        guard stat(url.path, &info) == 0 else { throw SaveError.unreadable(String(cString: strerror(errno))) }
        // Others, such as pipes, might never end.
        guard info.st_mode & S_IFMT == S_IFREG else { throw SaveError.unreadable("not a file") }
        guard info.st_size <= most else { throw SaveError.corrupt("\(info.st_size) bytes long") }
        do {
            return try Data(contentsOf: url, options: mapped ? .mappedIfSafe : [])
        } catch {
            throw SaveError.unreadable(error.localizedDescription)
        }
    }

    /// Whether there is a file or directory here. `FileManager` also says no where it is refused.
    static func exists(_ url: URL) throws -> Bool {
        var info = stat()
        if stat(url.path, &info) == 0 { return true }
        if errno == ENOENT { return false }
        throw SaveError.unreadable("\(url.lastPathComponent): \(String(cString: strerror(errno)))")
    }

    /// The names in a directory, sorted; none if there is no such directory. Any other reason
    /// for not finding them is an error: what cannot be looked into is not empty.
    static func names(in directory: URL) throws -> [String] {
        guard try exists(directory) else { return [] }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        } catch {
            throw SaveError.unreadable("\(directory.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
