import Darwin
import Foundation

/// Keeps other processes, and other stores in this one, out of a directory for as long as it
/// exists. The system takes it back when the process ends, in whatever way.
final class FileLock {
    private let file: Int32
    /// The directories that got a new entry when that of the lock was made, and are not yet seen on the disk.
    private var unsettled: [URL]

    /// Throws `SaveError.inUse` if somebody else has it, and still has it after so many seconds of `patience`: a child of a process that has just let go of it
    /// may hold it for a moment longer, until it becomes the program it is to be. The file stays behind, empty: if it
    /// were deleted, two could hold a lock on two files of that name.
    init(_ url: URL, patience: Double = 0.05) throws {
        unsettled = try SafeFile.makeDirectory(url.deletingLastPathComponent())
        // Not to be inherited by programs that are started, which would keep it.
        let file = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw SafeFile.failure() }
        let clock = ContinuousClock(), end = clock.now + .seconds(patience)
        while flock(file, LOCK_EX | LOCK_NB) != 0 {
            if errno == EINTR { continue }
            let isHeld = errno == EWOULDBLOCK, error = isHeld ? SaveError.inUse : SafeFile.failure()
            if isHeld, clock.now < end {
                usleep(2000)
                continue
            }
            close(file)
            throw error
        }
        self.file = file
    }

    /// Call after something was written there. Throws `notSecured` if the directory itself might not survive a loss of power.
    func settle() throws {
        while let next = unsettled.first {
            try SafeFile.settleDirectory(next)
            unsettled.removeFirst()
        }
    }

    deinit { close(file) }
}
