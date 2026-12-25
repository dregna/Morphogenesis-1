import Foundation
import MorphoCore

/// What to do at the start, by what is found among the saves and what is remembered of the last time.
public enum Opening {
    /// Go on with this life. `doubts` are to be told.
    case goOn(SaveStore.Recovery, doubts: [Doubt])
    /// There has never been a life here: begin one.
    case begin
    /// There was one, and it is not to be had. Only the user can say what now.
    case ask(Reason)

    public enum Doubt: Equatable {
        /// These saves cannot be loaded.
        case damaged([String: SaveError])
        /// What was saved last is gone. The life goes on from this many steps before.
        case older(steps: Int)
    }

    public enum Reason: Equatable {
        /// Nothing at all is there any more.
        case vanished(AppSettings.KnownLife)
        /// The saves that are there belong to other lives.
        case otherLife(known: AppSettings.KnownLife, found: URL)
        /// None can be loaded, or it cannot be seen whether there are any.
        case unreadable(SaveError)
    }

    public init(recovery: Result<SaveStore.Recovery?, SaveError>, settings: AppSettings) {
        switch recovery {
        case .failure(let error): self = .ask(.unreadable(error))
        case .success(nil): self = settings.knownLife.map { .ask(.vanished($0)) } ?? .begin
        case .success(let found?):
            var doubts: [Doubt] = []
            let news = found.skipped.filter { !settings.toldOf.contains($0.name) }
            if !news.isEmpty { doubts.append(.damaged(Dictionary(news.map { ($0.name, $0.error) }) { first, _ in first })) }
            if let known = settings.knownLife {
                guard known.life == found.file.life else {
                    self = .ask(.otherLife(known: known, found: found.entry.url))
                    return
                }
                if found.file.organism.tick < known.tick { doubts.append(.older(steps: known.tick - found.file.organism.tick)) }
            }
            self = .goOn(found, doubts: doubts)
        }
    }
}

/// Lives in the dark: what happens to an organism before it is shown.
public enum Nursery {
    /// The age in simulated seconds at which a new life is first shown in continuum mode.
    public static let shownAt = 900.0
    /// The most that is caught up with, in simulated seconds.
    public static let mostCaughtUp = 1200.0

    /// The steps that would have been taken since a life was saved, at the natural pace. None if the clock on the wall went backward.
    public static func missedSteps(savedAt: Date, now: Date, timeStep: Double) -> Int {
        let seconds = min(max(now.timeIntervalSince(savedAt), 0), mostCaughtUp)
        return Int(seconds / timeStep)
    }

    /// Lets an organism live on by `steps`, as fast as it can and exactly as it would have in its own time. `goesOn` is asked every few
    /// steps; with false it ends there. Returns the records of branches that have retired on the way.
    public static func raise(_ organism: Organism, steps: Int, goesOn: @escaping () -> Bool = { true }) -> [ArchivedBranch] {
        var records: [ArchivedBranch] = []
        organism.catchUp(ticks: steps) { _, _ in
            records += organism.drainArchive()
            return goesOn()
        }
        return records
    }

    /// A new life at the age at which it is to be shown. `config` is what it is born with; the seed in it does not count.
    public static func begin(seed: UInt64, config: SimConfig = .forNewLives, _ beginning: LaunchOptions.Beginning, goesOn: @escaping () -> Bool = { true }) -> (organism: Organism, records: [ArchivedBranch]) {
        let organism = Organism(seed: seed, config: config)
        guard beginning == .continuum else { return (organism, []) }
        return (organism, raise(organism, steps: Int((shownAt / organism.config.timeStep).rounded()), goesOn: goesOn))
    }

    /// For a life that nobody has chosen a seed for. Short enough to be written down.
    public static func anySeed() -> UInt64 { .random(in: 1...999_999_999) }
}
