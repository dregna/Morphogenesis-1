import Foundation

/// The saves of one installation in one directory:
///
///     Saves/      what somebody saved or imported by name; never deleted or replaced here
///                 unless that is asked for
///     Autosaves/  the latest few, in a ring
///     Snapshots/  a bounded number, spread over the whole past
///     archive.log, archive-older.log   what is left of retired branches
///     session.open   there while a session runs; found at a start, the last one broke off
///     session.lock   locked while a session runs, or while something is written without one
///
/// Every file is written whole or not at all. Saves of all kinds are counted together, and
/// their order is that of this count: the clock on the wall may be wrong for a while.
///
/// All methods may be called from any thread; they take their time, wait for one another, and
/// are best called away from the one that draws. A directory should have one store at a time:
/// while another has a session there, whatever would write throws `inUse`. Errors are
/// `SaveError`s.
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

        /// Its place in the order in which this store has saved, if it has one that can be.
        var sequence: Int? {
            (try? meta.get())?.sequence.flatMap { (1...SaveStore.mostCounted).contains($0) ? $0 : nil }
        }

        /// The date decides only between those without a place, which count as older than all with one.
        func isNewer(than other: Entry) -> Bool {
            func key(_ entry: Entry) -> (Int, Date, String) {
                (entry.sequence ?? 0, (try? entry.meta.get())?.savedAt ?? .distantPast, entry.url.lastPathComponent)
            }
            return key(self) > key(other)
        }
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
    private var session: FileLock?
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
        let url = try manualURL(name)
        try exclusively {
            // Said before all the work.
            if !replacing, FileManager.default.fileExists(atPath: url.path) { throw SaveError.alreadyExists(url.lastPathComponent) }
            try SafeFile.write(Self.encode(save, sequence: nextSequence()), to: url, replacing: replacing, watch: watch)
        }
        return url
    }

    /// Adds an autosave and then lets the oldest go, if there are more than `limits.autosaves`; see `thin` for what never goes.
    @discardableResult
    public func autosave(_ save: FrozenSave) throws -> URL {
        try add(save, to: .autosave, limit: max(1, limits.autosaves)) { _ in 0 }
    }

    /// Adds a historical snapshot. If there are more than `limits.snapshots`, one of those goes
    /// that lie closest together, but never the first or the latest: taken at even intervals,
    /// they stay spread over the whole life. See `thin` for what never goes.
    ///
    /// It is read again and compared with `save`, bit by bit, before it counts and before another goes.
    @discardableResult
    public func snapshot(_ save: FrozenSave) throws -> URL {
        try add(save, to: .snapshot, limit: max(2, limits.snapshots)) { names in
            let numbers = names.map { number(of: $0, .snapshot)! }
            func gap(_ index: Int) -> Int { numbers[index + 1] - numbers[index - 1] }
            return (1..<names.count - 1).min { gap($0) < gap($1) }!
        }
    }

    /// Better no file, and an error at once, than one that will never load.
    private static func encode(_ save: FrozenSave, sequence: Int?) throws -> Data {
        try save.organism.validate()
        var save = save
        save.meta.sequence = sequence
        let container = save.container()
        guard container.size <= SaveContainer.longest else { throw SaveError.notWritten("\(container.size) bytes are too many") }
        return container.encode()
    }

    /// `next` picks from the names of a kind, in the order in which they were saved, the one to go first if there are more than `limit`.
    private func add(_ save: FrozenSave, to kind: Kind, limit: Int, next: ([String]) -> Int) throws -> URL {
        try exclusively {
            let folder = folder(kind), sequence = try nextSequence()
            let url = folder.appendingPathComponent(Self.name(kind, sequence))
            let doubt = Result { try SafeFile.write(Self.encode(save, sequence: sequence), to: url, replacing: false, watch: watch) }
            // One that is not secured is there, so it is looked at too.
            if case .failure(let error) = doubt, !Self.isThere(error) { throw error }
            if kind == .snapshot {
                do {
                    try Self.verify(url, against: save)
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
            }
            try doubt.get()
            // Only now that the new one is safe. It stays saved if the others cannot be looked through; the next one tries that again.
            do { try thin(kind, to: limit, next: next) } catch { NSLog("Morphogenesis: old saves were left as they are: %@", "\(error)") }
            return url
        }
    }

    /// The only place where a save is ever deleted that had once counted. Two kinds of files stay, and do not count towards `limit`, so
    /// that the others go round as ever:
    /// - what cannot be read. A later version of this program may be able to, or somebody who mends it;
    /// - the furthest state of a life. It goes only once there is another save here that can be loaded, of the same life and as old.
    private func thin(_ kind: Kind, to limit: Int, next: ([String]) -> Int) throws {
        var metas: [URL: SaveFile.Meta] = [:]
        for kind in Kind.allCases {
            for file in try files(kind) { if case .success(let meta) = entry(file, kind).meta { metas[folder(kind).appendingPathComponent(file)] = meta } }
        }
        func isSound(_ url: URL) -> Bool { (try? Self.load(url)) != nil }
        var names = try numbered(kind).filter { metas[folder(kind).appendingPathComponent($0)] != nil }
        while names.count > limit {
            let url = folder(kind).appendingPathComponent(names.remove(at: next(names))), meta = metas[url]!
            // The furthest first: that is most often what was just saved, and one is enough.
            let others = metas.filter { $0.key != url && $0.value.life == meta.life && $0.value.tick >= meta.tick }.sorted { $0.value.tick > $1.value.tick }
            guard others.contains(where: { isSound($0.key) }), isSound(url) else { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil { metas[url] = nil }
        }
    }

    /// Whether a save is in its place in spite of this error, which then only says that a loss of power might take it.
    public static func isThere(_ error: Error) -> Bool {
        if case SaveError.notSecured = error { return true }
        return false
    }

    /// One more than any save here has, by its name or by what it says itself. Looked up each
    /// time, as files may come and go by other hands.
    private func nextSequence() throws -> Int {
        var next = 1, names: Set<String> = []
        for kind in Kind.allCases {
            for file in try files(kind) {
                next = max(next, (number(of: file, kind) ?? 0) + 1, (entry(file, kind).sequence ?? 0) + 1)
                names.insert(file)
            }
        }
        // One that is damaged may have the name and be known by nothing else.
        while Kind.allCases.contains(where: { names.contains(Self.name($0, next)) }) { next += 1 }
        return next
    }

    /// Decodes a file that was stored and compares it with what was to be saved, to the last
    /// bit. Takes about as long as loading and saving together, on any thread, and touches
    /// neither the store nor the organism. Throws what is wrong.
    public static func verify(_ url: URL, against save: FrozenSave) throws {
        let file = try load(url)
        var meta = save.meta
        meta.sequence = file.meta?.sequence
        guard file.meta == meta, file.camera == save.camera, file.render == save.render,
              file.organism.frozen().encode() == save.organism.encode() else {
            throw SaveError.corrupt("not what was saved")
        }
    }

    // MARK: Loading

    public static func load(_ url: URL) throws -> SaveFile {
        try SaveFile.decode(SafeFile.read(url))
    }

    /// All saves of these kinds, newest first within each. Files that somebody else has put
    /// among the autosaves and snapshots are left out. Throws `unreadable` if there may be more.
    public func entries(_ kinds: [Kind] = Kind.allCases) throws -> [Entry] {
        try locked {
            try kinds.flatMap { kind -> [Entry] in
                if kind != .manual { return try numbered(kind).reversed().map { entry($0, kind) } }
                return try files(kind).map { entry($0, kind) }.sorted { $0.isNewer(than: $1) }
            }
        }
    }

    private func entry(_ name: String, _ kind: Kind) -> Entry {
        let url = folder(kind).appendingPathComponent(name)
        return Entry(url: url, kind: kind, meta: Self.result { try SaveFile.meta(of: SafeFile.read(url, mapped: true)) })
    }

    private static func result<T>(_ body: () throws -> T) -> Result<T, SaveError> {
        Result(catching: body).mapError { $0 as? SaveError ?? .unreadable($0.localizedDescription) }
    }

    /// The newest save of any kind that can be loaded; nil if nothing was ever saved here.
    /// Throws `nothingRecoverable` if there are saves and none can be loaded, and `unreadable`
    /// if it cannot be seen whether there are any: do not begin a new life then without asking.
    ///
    /// Files that were copied here by hand count too. Those without a place in the order, such
    /// as imports, come after all others.
    public func recover() throws -> Recovery? {
        try locked {
            let all = try Kind.allCases.flatMap { kind in try files(kind).map { entry($0, kind) } }
            var skipped: [(name: String, error: SaveError)] = []
            for entry in all {
                if case .failure(let error) = entry.meta { skipped.append((entry.url.lastPathComponent, error)) }
            }
            for entry in all.filter({ (try? $0.meta.get()) != nil }).sorted(by: { $0.isNewer(than: $1) }) {
                switch Self.result({ try Self.load(entry.url) }) {
                case .success(let file): return Recovery(file: file, entry: entry, skipped: skipped)
                case .failure(let error): skipped.append((entry.url.lastPathComponent, error))
                }
            }
            guard skipped.isEmpty else {
                throw SaveError.nothingRecoverable(Dictionary(skipped.map { ($0.name, $0.error) }) { first, _ in first })
            }
            return nil
        }
    }

    // MARK: Export and import

    /// Copies a save to a place outside the store, if it can be loaded.
    public func export(_ url: URL, to target: URL, replacing: Bool = false) throws {
        let data = try SafeFile.read(url)
        _ = try SaveFile.decode(data)
        try SafeFile.write(data, to: target, replacing: replacing, watch: watch)
    }

    /// Takes a file from elsewhere among the manual saves, if it can be loaded. It is written
    /// anew, in the present format, and without a place in the order of saves: that somebody has
    /// brought it here does not make it the latest state of the life that goes on.
    @discardableResult
    public func `import`(from source: URL, named name: String, replacing: Bool = false) throws -> URL {
        let url = try manualURL(name), file = try Self.load(source)
        let save = file.frozen(savedAt: file.meta!.savedAt, note: file.meta!.note)
        try exclusively {
            try SafeFile.write(Self.encode(save, sequence: nil), to: url, replacing: replacing, watch: watch)
        }
        return url
    }

    // MARK: Sessions

    private var marker: URL { directory.appendingPathComponent("session.open") }
    private var lockFile: URL { directory.appendingPathComponent("session.lock") }

    /// For all that writes: with the session's lock on the directory, or else with one for this time.
    private func exclusively<T>(_ body: () throws -> T) throws -> T {
        try locked {
            let lock = try session ?? FileLock(lockFile)
            return try withExtendedLifetime(lock) {
                let result = try body()
                try lock.settle()
                return result
            }
        }
    }

    /// Call at the start. Returns whether the last session broke off without `endSession`; then
    /// `recover` has the latest there is. Also clears away what broken-off writes have left.
    ///
    /// Until `endSession`, or until this store or its process is gone, no other can write here.
    /// If one already has a session this throws `inUse` and changes nothing.
    public func beginSession() throws -> Bool {
        try locked {
            guard session == nil else { throw SaveError.inUse }
            let lock = try FileLock(lockFile)
            for folder in [directory] + Kind.allCases.map(folder) {
                for name in try SafeFile.names(in: folder) where name.hasPrefix(SafeFile.unfinished) {
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                }
            }
            let brokeOff = try SafeFile.exists(marker)
            do {
                try SafeFile.write(Data(), to: marker, replacing: true, watch: watch)
            } catch SaveError.notSecured {
                // It is there. If a loss of power took it, nobody would be told that this session broke off, and no save is less for it.
            }
            session = lock
            return brokeOff
        }
    }

    /// Call at an orderly end, after the last save. Does nothing without a session.
    public func endSession() throws {
        try locked {
            guard session != nil else { return }
            defer { session = nil }
            do {
                try FileManager.default.removeItem(at: marker)
            } catch {
                throw SaveError.notWritten(error.localizedDescription)
            }
            try SafeFile.settleDirectory(directory)
        }
    }

    // MARK: Archive

    /// Adds what `Organism.drainArchive` gave to the log. `life` is that of `SaveFile`. If it throws,
    /// the records may be given again; none is told of twice.
    public func appendArchive(_ records: [ArchivedBranch], life: UUID) throws {
        try exclusively { try archive.append(records, life: life) }
    }

    /// The retired branches of a life, oldest first, as far back as the log reaches.
    public func archivedBranches(life: UUID) throws -> [ArchivedBranch] {
        try locked { try archive.records(life: life) }
    }

    // MARK: Files

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func folder(_ kind: Kind) -> URL { directory.appendingPathComponent(kind.rawValue, isDirectory: true) }

    private func files(_ kind: Kind) throws -> [String] {
        try SafeFile.names(in: folder(kind)).filter { !$0.hasPrefix(".") && $0.hasSuffix("." + Self.fileExtension) }
    }

    /// Files that this store has named, in the order of their numbers. Rotation leaves others alone.
    private func numbered(_ kind: Kind) throws -> [String] {
        try files(kind).compactMap { name in number(of: name, kind).map { ($0, name) } }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// A name may be anybody's. By itself it counts up to this number, which no store ever reaches. If one of just that number
    /// is put here the store does go on beyond it, and there it knows its files by what they say themselves.
    private static let highest = 1 << 40
    /// What a file says itself has a checksum. The bound is only for arithmetic.
    fileprivate static let mostCounted = 1 << 62

    private static func name(_ kind: Kind, _ number: Int) -> String {
        let digits = String(number), padding = String(repeating: "0", count: max(0, 8 - digits.count))
        return "\(kind.rawValue.lowercased().dropLast())-\(padding)\(digits).\(fileExtension)"
    }

    private func number(of file: String, _ kind: Kind) -> Int? {
        guard let number = file.dropLast(Self.fileExtension.count + 1).split(separator: "-").last.flatMap({ Int($0) }),
              number >= 1, Self.name(kind, number) == file, number <= Self.highest || entry(file, kind).sequence == number else { return nil }
        return number
    }

    private func manualURL(_ name: String) throws -> URL {
        guard !name.isEmpty, name.utf8.count <= 200, !name.hasPrefix("."),
              !name.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" || $0.isNewline }) else {
            throw SaveError.invalidName(name)
        }
        return folder(.manual).appendingPathComponent(name + "." + Self.fileExtension)
    }
}
