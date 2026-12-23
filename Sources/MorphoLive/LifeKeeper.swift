import Dispatch
import Foundation
import MorphoCore

/// Keeps lives safe: all that is saved, loaded, copied in and out passes through here, on a queue of its own, one after another. Every result
/// is handed to `then` on that queue. What fails leaves the living organism and all saves as they were.
///
/// `SaveError.notSecured` is no failure: the save is there. It is handed on as `doubt`.
public final class LifeKeeper: @unchecked Sendable {
    public enum Purpose: Equatable, Sendable {
        case autosave, snapshot
        /// By the wish of the user, under a name that says which life it is and how old.
        case save
    }

    /// Something was saved.
    public struct Kept: Sendable {
        public let url: URL
        public let tick: Int
        /// Why it might not survive a loss of power, if so.
        public let doubt: SaveError?
    }

    public let store: SaveStore
    public let settings: SettingsKeeper
    private let queue = DispatchQueue(label: "morphogenesis.keeper", qos: .utility)
    /// Records of retired branches that the log has not taken yet, by life.
    private var records: [(life: UUID, branches: [ArchivedBranch])] = []
    /// As many as an organism keeps by itself.
    private static let mostRecords = 1 << 16

    public init(store: SaveStore, settings: SettingsKeeper) { (self.store, self.settings) = (store, settings) }

    /// The lives of the user of this computer.
    public static var usualFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Morphogenesis", isDirectory: true)
    }

    private static func result<T>(_ body: () throws -> T) -> Result<T, SaveError> {
        Result(catching: body).mapError { $0 as? SaveError ?? .unreadable($0.localizedDescription) }
    }

    // MARK: Sessions

    /// Call at the start. Fails if another copy of the application is using these lives.
    public func open(then: @escaping (Result<Opening, SaveError>) -> Void) {
        queue.async { [self] in
            then(Self.result {
                _ = try store.beginSession()
                return Opening(recovery: Self.result { try store.recover() }, settings: settings.value)
            })
        }
    }

    /// Waits for all that is still to be saved, and ends the session.
    public func close() {
        queue.sync { try? store.endSession() }
    }

    // MARK: Saving

    /// Takes over records of retired branches, which are written with the next save.
    public func note(_ branches: [ArchivedBranch], life: UUID) {
        guard !branches.isEmpty else { return }
        queue.async { [self] in records.append((life, branches)) }
    }

    /// Saves the organism of a runner as it is at this moment.
    public func keep(_ runner: SimulationRunner, as purpose: Purpose, camera: Data?, render: Data?, then: @escaping (Result<Kept, SaveError>) -> Void) {
        runner.freeze(camera: camera, render: render) { [self] frozen, retired in
            queue.async { [self] in
                if !retired.isEmpty { records.append((runner.life, retired)) }
                then(Self.result { try keep(frozen, as: purpose) })
            }
        }
    }

    private func keep(_ frozen: FrozenSave, as purpose: Purpose) throws -> Kept {
        let newest = { [store] (kind: SaveStore.Kind) in try store.entries([kind]).first?.url }
        var url: URL?, doubt: SaveError?
        do {
            switch purpose {
            case .autosave: url = try store.autosave(frozen)
            case .snapshot: url = try store.snapshot(frozen)
            case .save:
                let name = try freeName(Self.name(of: frozen.meta))
                do { url = try store.save(frozen, named: name) } catch let error as SaveError where SaveStore.isThere(error) {
                    (url, doubt) = (store.directory.appendingPathComponent(SaveStore.Kind.manual.rawValue).appendingPathComponent(name + "." + SaveStore.fileExtension), error)
                }
            }
        } catch let error as SaveError where SaveStore.isThere(error) {
            (url, doubt) = (try newest(purpose == .autosave ? .autosave : .snapshot), error)
        }
        guard let url else { throw SaveError.notWritten("it is not there") }
        settings.change { $0.knownLife = .init(life: frozen.meta.life, seed: frozen.meta.seed, tick: frozen.meta.tick) }
        writeRecords()
        return Kept(url: url, tick: frozen.meta.tick, doubt: doubt)
    }

    /// They are history, on which no life depends. So a failure only means that they are given again with the next save.
    private func writeRecords() {
        while let next = records.first {
            do { try store.appendArchive(next.branches, life: next.life) } catch let error where !SaveStore.isThere(error) {
                while records.count > 1, records.reduce(0, { $0 + $1.branches.count }) > Self.mostRecords { records.removeFirst() }
                return
            } catch {}
            records.removeFirst()
        }
    }

    static func name(of meta: SaveFile.Meta) -> String { name(seed: meta.seed, age: meta.age) }

    /// What saves, pictures and films of a life are called.
    public static func name(seed: UInt64, age: Double) -> String {
        let seconds = Int(age)
        return "Seed \(seed) at " + (seconds >= 3600 ? "\(seconds / 3600) h " : "") + "\(seconds / 60 % 60) min \(seconds % 60) s"
    }

    private func freeName(_ wanted: String) throws -> String {
        let taken = Set(try store.entries([.manual]).map(\.name))
        guard taken.contains(wanted) else { return wanted }
        return (2...).lazy.map { "\(wanted) (\($0))" }.first { !taken.contains($0) }!
    }

    /// The records of retired branches of a life, as far as they are written. None if they cannot be read: they are history only.
    public func records(of life: UUID, then: @escaping ([ArchivedBranch]) -> Void) {
        queue.async { [self] in then((try? store.archivedBranches(life: life)) ?? []) }
    }

    // MARK: Loading, and files from elsewhere

    /// Loads a life. One from outside the store is copied in first, and the copy is loaded.
    public func load(_ url: URL, then: @escaping (Result<SaveFile, SaveError>) -> Void) {
        queue.async { [self] in then(Self.result { try SaveStore.load(isInside(url) ? url : bringIn(url)) }) }
    }

    /// Copies a life from elsewhere in, and hands on where it is.
    public func `import`(_ url: URL, then: @escaping (Result<URL, SaveError>) -> Void) {
        queue.async { [self] in then(Self.result { isInside(url) ? url : try bringIn(url) }) }
    }

    /// Before another life, or an earlier state of the same, takes the place of the one that was here last: copies this save of it to those that
    /// are kept until the user deletes them. Not if it is among them already, or if what comes, `next`, is the same life and as far.
    public func setApart(_ url: URL, next: (life: UUID, tick: Int)?, then: @escaping (Result<Void, SaveError>) -> Void) {
        queue.async { [self] in
            then(Self.result {
                guard url.deletingLastPathComponent().lastPathComponent != SaveStore.Kind.manual.rawValue else { return }
                let file = try SaveStore.load(url)
                guard let meta = file.meta else { return }
                if let next, next.life == meta.life, next.tick >= meta.tick { return }
                do { try store.import(from: url, named: freeName(Self.name(of: meta))) } catch let error where SaveStore.isThere(error) {}
            })
        }
    }

    /// The save by hand that was once made from just this file, if there is one, so that not every start with the same file adds another.
    private func copy(of url: URL) throws -> URL? {
        let file = try SaveStore.load(url)
        guard let meta = file.meta else { return nil }
        let frozen = file.frozen(savedAt: meta.savedAt, note: meta.note)
        return try store.entries([.manual]).first { entry in
            guard let known = try? entry.meta.get(), known.life == meta.life, known.tick == meta.tick, known.savedAt == meta.savedAt else { return false }
            return (try? SaveStore.verify(entry.url, against: frozen)) != nil
        }?.url
    }

    private func isInside(_ url: URL) -> Bool {
        let folder = store.directory.resolvingSymlinksInPath().standardizedFileURL.path
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(folder + "/")
    }

    private func bringIn(_ url: URL) throws -> URL {
        if let known = try copy(of: url) { return known }
        // A name that is fit for the store.
        var name = String(url.deletingPathExtension().lastPathComponent.map { "/:\0".contains($0) || $0.isNewline ? "-" : $0 }.drop { $0 == "." })
        while name.utf8.count > 180 { name.removeLast() }
        let free = try freeName(name.isEmpty ? "Imported" : name)
        do { return try store.import(from: url, named: free) } catch let error where SaveStore.isThere(error) {
            return store.directory.appendingPathComponent(SaveStore.Kind.manual.rawValue).appendingPathComponent(free + "." + SaveStore.fileExtension)
        }
    }

    /// Writes the organism of a runner, as it is at this moment, to a place outside the store. `replacing` if the user has agreed to that.
    public func export(_ runner: SimulationRunner, camera: Data?, render: Data?, to target: URL, replacing: Bool, then: @escaping (Result<Kept, SaveError>) -> Void) {
        keep(runner, as: .autosave, camera: camera, render: render) { [self] kept in
            then(kept.flatMap { kept in
                Self.result {
                    do { try store.export(kept.url, to: target, replacing: replacing) } catch let error as SaveError where SaveStore.isThere(error) {
                        return Kept(url: target, tick: kept.tick, doubt: error)
                    }
                    return Kept(url: target, tick: kept.tick, doubt: kept.doubt)
                }
            })
        }
    }
}

/// When it is time to save without being asked.
public struct SaveSchedule: Equatable, Sendable {
    /// Seconds from one autosave to the next.
    public var interval: Double
    /// Simulated seconds from one snapshot to the next.
    static let snapshotAge = 1200.0
    /// Seconds after which a life that has just come is saved for the first time: by then it is the latest, wherever it is from.
    static let first = 5.0
    /// Seconds after which it is tried again if it failed.
    static let retry = 30.0

    private var wait: Double, nextSnapshot: Double

    /// For a life that is shown from this age on.
    public init(interval: Double, age: Double) {
        self.interval = interval
        wait = Self.first
        nextSnapshot = (age / Self.snapshotAge).rounded(.down) * Self.snapshotAge + Self.snapshotAge
    }

    /// `dt` seconds have passed, and the organism has this age. Returns what to save now, if anything. A snapshot stands in for an autosave.
    public mutating func pass(_ dt: Double, age: Double) -> LifeKeeper.Purpose? {
        wait = min(wait, interval) - dt
        guard wait <= 0 || age >= nextSnapshot else { return nil }
        wait = interval
        guard age >= nextSnapshot else { return .autosave }
        nextSnapshot = (age / Self.snapshotAge).rounded(.down) * Self.snapshotAge + Self.snapshotAge
        return .snapshot
    }

    public mutating func failed() { wait = min(Self.retry, interval) }
}
