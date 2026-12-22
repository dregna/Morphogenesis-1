import Foundation

/// The saves of one installation in one directory:
///
///     Saves/      what somebody saved or imported by name; never deleted or replaced here
///                 unless that is asked for
///     Autosaves/  the latest few, in a ring
///     Snapshots/  a bounded number, spread over the whole past
///     archive.log, archive-older.log   what is left of retired branches
///     session.open   there while a session runs; found at a start, the last one broke off
///
/// Every file is written whole or not at all. All methods may be called from any thread; they
/// take their time and are best called away from the one that draws. Errors are `SaveError`s.
public final class SaveStore: @unchecked Sendable {
    public struct Limits: Equatable, Sendable {
        public var autosaves = 5
        public var snapshots = 24
        /// Of the archive log, in bytes.
        public var archive = 64 << 20

        public init() {}
    }

    public enum Kind: String, CaseIterable, Sendable {
        case manual = "Saves", autosave = "Autosaves", snapshot = "Snapshots"
    }

    /// A file in the store, and what it says about itself.
    public struct Entry: Sendable {
        public let url: URL
        public let kind: Kind
        public let meta: Result<SaveFile.Meta, SaveError>
        /// Without the extension.
        public var name: String { url.deletingPathExtension().lastPathComponent }
    }

    public struct Recovery {
        public let file: SaveFile
        public let entry: Entry
        /// Saves that could not be loaded, and why: newer ones, and those so damaged that their
        /// age cannot be told. Tell somebody.
        public let skipped: [(name: String, error: SaveError)]
    }

    public static let fileExtension = "morpho"
    public let directory: URL
    public let limits: Limits
    private let lock = NSLock()
    private let archive: ArchiveLog
    /// Lets a test break a write off.
    var watch: ((SafeFile.Moment) throws -> Void)?

    /// Touches nothing yet. The directory is made when something is saved.
    public init(directory: URL, limits: Limits = Limits()) {
        self.directory = directory
        self.limits = limits
        archive = ArchiveLog(directory: directory, limit: limits.archive)
    }

    // MARK: Saving

    /// Saves under a name of the user's choice. If there is such a save already, it stays and
    /// this throws `alreadyExists`, unless `replacing`.
    @discardableResult
    public func save(_ save: FrozenSave, named name: String, replacing: Bool = false) throws -> URL {
        let url = try manualURL(name), data = try Self.encode(save)
        try locked { try SafeFile.write(data, to: url, replacing: replacing, watch: watch) }
        return url
    }

    /// Adds an autosave and then lets the oldest go, if there are more than `limits.autosaves`.
    @discardableResult
    public func autosave(_ save: FrozenSave) throws -> URL {
        try add(Self.encode(save), to: .autosave) { names in names.dropLast(max(1, limits.autosaves)) }
    }

    /// Adds a historical snapshot. If there are more than `limits.snapshots`, one of those goes
    /// that lie closest together, but never the first or the latest: taken at even intervals,
    /// they stay spread over the whole life.
    @discardableResult
    public func snapshot(_ save: FrozenSave) throws -> URL {
        try add(Self.encode(save), to: .snapshot) { names in
            var names = names, surplus: [String] = []
            while names.count > max(2, limits.snapshots) {
                let numbers = names.map { Self.number(of: $0)! }
                func gap(_ index: Int) -> Int { numbers[index + 1] - numbers[index - 1] }
                surplus.append(names.remove(at: (1..<names.count - 1).min { gap($0) < gap($1) }!))
            }
            return surplus[...]
        }
    }

    /// Better no file, and an error at once, than one that will never load.
    private static func encode(_ save: FrozenSave) throws -> Data {
        try save.organism.validate()
        return save.encode()
    }

    /// `surplus` picks from the names of a kind, in the order in which they were saved, those to delete.
    private func add(_ data: Data, to kind: Kind, surplus: ([String]) -> ArraySlice<String>) throws -> URL {
        try locked {
            let folder = folder(kind)
            let next = (numbered(kind).last.flatMap { Self.number(of: $0) } ?? 0) + 1
            let digits = String(next), padding = String(repeating: "0", count: max(0, 8 - digits.count))
            let url = folder.appendingPathComponent("\(kind.rawValue.lowercased().dropLast())-\(padding)\(digits).\(Self.fileExtension)")
            try SafeFile.write(data, to: url, replacing: false, watch: watch)
            // Only now that the new one is safe.
            for name in surplus(numbered(kind)) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            return url
        }
    }

    // MARK: Loading

    public static func load(_ url: URL) throws -> SaveFile {
        try SaveFile.decode(SafeFile.read(url))
    }

    /// Everything there is, newest first within each kind.
    public func entries(_ kinds: [Kind] = Kind.allCases) -> [Entry] {
        kinds.flatMap { kind -> [Entry] in
            let names = kind == .manual ? files(kind) : numbered(kind)
            let entries = names.reversed().map { name -> Entry in
                let url = folder(kind).appendingPathComponent(name)
                return Entry(url: url, kind: kind, meta: Self.describe(url))
            }
            guard kind == .manual else { return entries }
            return entries.sorted { Self.date($0) > Self.date($1) }
        }
    }

    private static func describe(_ url: URL) -> Result<SaveFile.Meta, SaveError> {
        do {
            return .success(try SaveFile.meta(of: SafeFile.read(url, mapped: true)))
        } catch {
            return .failure(error as? SaveError ?? .unreadable(error.localizedDescription))
        }
    }

    private static func date(_ entry: Entry) -> Date {
        (try? entry.meta.get().savedAt) ?? .distantPast
    }

    /// The newest save of any kind that can be loaded; nil if nothing was ever saved here. If
    /// there are saves and none can be loaded it throws `nothingRecoverable`: do not begin a
    /// new life over them without asking.
    public func recover() throws -> Recovery? {
        var candidates: [(date: Date, entry: Entry)] = [], skipped: [(name: String, error: SaveError)] = []
        for kind in Kind.allCases {
            var latest = Date.distantPast
            for entry in entries([kind]).reversed() {
                switch entry.meta {
                case .success(let meta):
                    // By the clock on the wall. That may have been set back in between, but numbered
                    // files are certainly in order, so none counts as older than those before it.
                    latest = kind == .manual ? meta.savedAt : max(latest, meta.savedAt)
                    candidates.append((latest, entry))
                case .failure(let error):
                    skipped.append((entry.url.lastPathComponent, error))
                }
            }
        }
        // Later in the list means newer where the dates are equal.
        let order = candidates.enumerated().sorted { ($0.element.date, $0.offset) > ($1.element.date, $1.offset) }
        for (_, candidate) in order {
            do {
                return Recovery(file: try Self.load(candidate.entry.url), entry: candidate.entry, skipped: skipped)
            } catch {
                skipped.append((candidate.entry.url.lastPathComponent,
                                error as? SaveError ?? .unreadable(error.localizedDescription)))
            }
        }
        guard skipped.isEmpty else {
            throw SaveError.nothingRecoverable(Dictionary(skipped.map { ($0.name, $0.error) }) { first, _ in first })
        }
        return nil
    }

    // MARK: Export and import

    /// Copies a save to a place outside the store, if it can be loaded.
    public func export(_ url: URL, to target: URL, replacing: Bool = false) throws {
        let data = try SafeFile.read(url)
        _ = try SaveFile.decode(data)
        try SafeFile.write(data, to: target, replacing: replacing, watch: watch)
    }

    /// Takes a file from elsewhere among the manual saves, if it can be loaded.
    @discardableResult
    public func `import`(from source: URL, named name: String, replacing: Bool = false) throws -> URL {
        let url = try manualURL(name), data = try SafeFile.read(source)
        _ = try SaveFile.decode(data)
        try locked { try SafeFile.write(data, to: url, replacing: replacing, watch: watch) }
        return url
    }

    // MARK: Sessions

    private var marker: URL { directory.appendingPathComponent("session.open") }

    /// Call at the start. Returns whether the last session broke off without `endSession`; then
    /// `recover` has the latest there is. Also clears away what broken-off writes have left.
    public func beginSession() throws -> Bool {
        try locked {
            for folder in [directory] + Kind.allCases.map(folder) {
                for name in SafeFile.names(in: folder) where name.hasPrefix(SafeFile.unfinished) {
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                }
            }
            let brokeOff = FileManager.default.fileExists(atPath: marker.path)
            try SafeFile.write(Data(), to: marker, replacing: true)
            return brokeOff
        }
    }

    /// Call at an orderly end, after the last save.
    public func endSession() throws {
        try locked {
            guard FileManager.default.fileExists(atPath: marker.path) else { return }
            do {
                try FileManager.default.removeItem(at: marker)
            } catch {
                throw SaveError.notWritten(error.localizedDescription)
            }
            SafeFile.settleDirectory(directory)
        }
    }

    // MARK: Archive

    /// Adds what `Organism.drainArchive` gave to the log. `seed` tells lives apart.
    public func appendArchive(_ records: [ArchivedBranch], seed: UInt64) throws {
        try locked { try archive.append(records, seed: seed) }
    }

    /// The retired branches of a life, oldest first, as far back as the log reaches.
    public func archivedBranches(seed: UInt64) throws -> [ArchivedBranch] {
        try locked { try archive.records(seed: seed) }
    }

    // MARK: Files

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func folder(_ kind: Kind) -> URL { directory.appendingPathComponent(kind.rawValue, isDirectory: true) }

    private func files(_ kind: Kind) -> [String] {
        SafeFile.names(in: folder(kind)).filter { !$0.hasPrefix(".") && $0.hasSuffix("." + Self.fileExtension) }
    }

    /// Files that this store has numbered, in that order. Others are left alone.
    private func numbered(_ kind: Kind) -> [String] {
        files(kind).filter { Self.number(of: $0) != nil }.sorted { Self.number(of: $0)! < Self.number(of: $1)! }
    }

    private static func number(of name: String) -> Int? {
        name.dropLast(fileExtension.count + 1).split(separator: "-").last.flatMap { Int($0) }
    }

    private func manualURL(_ name: String) throws -> URL {
        guard !name.isEmpty, name.utf8.count <= 200, !name.hasPrefix("."),
              !name.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" || $0.isNewline }) else {
            throw SaveError.invalidName(name)
        }
        return folder(.manual).appendingPathComponent(name + "." + Self.fileExtension)
    }
}
