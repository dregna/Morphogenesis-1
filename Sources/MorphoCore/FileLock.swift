import Darwin
import Foundation

/// Keeps other processes, and other stores in this one, out of a directory for as long as it
/// exists. The system takes it back when the process ends, in whatever way.
final class FileLock {
    private let file: Int32

    /// Throws `SaveError.inUse` if somebody else has it. The file stays behind, empty: if it
    /// were deleted, two could hold a lock on two files of that name.
    init(_ url: URL) throws {
        try SafeFile.makeDirectory(url.deletingLastPathComponent())
        // Not to be inherited by programs that are started, which would keep it.
        let file = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw SafeFile.failure() }
        while flock(file, LOCK_EX | LOCK_NB) != 0 {
            if errno == EINTR { continue }
            let error = errno == EWOULDBLOCK ? SaveError.inUse : SafeFile.failure()
            close(file)
            throw error
        }
        self.file = file
    }

    deinit { close(file) }
}
