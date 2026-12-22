/// Why a life could not be loaded or saved. None of these leaves a half-loaded or a fresh
/// organism behind.
public enum SaveError: Error, Equatable, CustomStringConvertible {
    /// Not a save file, or damaged. Says what was found.
    case corrupt(String)
    /// The file ends before its content does.
    case truncated
    /// Written by a later version of the program, in this format.
    case newerVersion(Int)
    /// The file could not be read from the disk.
    case unreadable(String)
    /// The file could not be written. What was there before is still there.
    case notWritten(String)
    /// The file is in its place, but the system could not confirm that it would survive a loss of power.
    case notSecured(String)
    /// Another session, perhaps in another process, is using the store.
    case inUse
    /// A file of this name exists, and replacing it was not asked for.
    case alreadyExists(String)
    /// Not fit to be the name of a file.
    case invalidName(String)
    /// There are saves, but none of them can be loaded. Says why, by file name.
    case nothingRecoverable([String: SaveError])

    public var description: String {
        switch self {
        case .corrupt(let what): return "the file is damaged (\(what))"
        case .truncated: return "the file is incomplete"
        case .newerVersion(let version): return "the file has format \(version), which is newer than this program"
        case .unreadable(let why): return "the file cannot be read (\(why))"
        case .notWritten(let why): return "the file cannot be written (\(why))"
        case .notSecured(let why): return "the file is written, but perhaps not yet safely on the disk (\(why))"
        case .inUse: return "the saves are in use by another session"
        case .alreadyExists(let name): return "\(name) already exists"
        case .invalidName(let name): return "\"\(name)\" cannot be a name"
        case .nothingRecoverable(let reasons):
            return "none of the saves can be loaded: "
                + reasons.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "; ")
        }
    }
}
