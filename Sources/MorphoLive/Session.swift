import Foundation
import MorphoCamera
import MorphoCore
import MorphoRender

/// Where a life is shown. Called on the queue of the session; what it is given to do afterwards it may do on any thread.
public protocol Theatre: AnyObject {
    /// Shows a life, out of the dark, in place of any other.
    func show(_ stage: Stage, byHand: Bool)
    /// Goes dark, and then does `then`.
    func darken(over seconds: Double, then: @escaping () -> Void)
    func lighten()
    /// Hands over what is to be saved about the way in which the present life is shown.
    func presentation(then: @escaping (_ camera: Data?, _ render: Data?) -> Void)
    func choose(_ quality: RenderProfile.Kind)
    /// Presents every life so from now on. The first time at once, and then without a jump.
    func tune(_ look: LookConfig)
    /// Changes something about the present life, if there is one.
    func change(_ body: @escaping (Stage) -> Void)
}

/// Whoever speaks with the user. Called on the queue of the session, and answers there.
public protocol Dialogue: AnyObject {
    /// Tells something, or asks: a title, what there is to say, and answers, of which `then` is given the index.
    func speak(_ title: String, _ text: String, _ answers: [String], then: @escaping (Int) -> Void)
    /// Lets the user choose a save. Nil if they have changed their mind.
    func chooseSave(_ prompt: String, then: @escaping (URL?) -> Void)
    func quit()
}

/// The life that goes on, from the first start of the application to the last: where it comes from, when it is saved, and
/// how another takes its place. It knows neither windows nor frames. Everything about it happens on `queue`, and all that takes
/// time is done elsewhere.
public final class Session {
    public let keeper: LifeKeeper
    private let options: LaunchOptions, queue: DispatchQueue
    private unowned let theatre: Theatre, dialogue: Dialogue

    /// The life on display. Nil before the first.
    public private(set) var runner: SimulationRunner?
    /// While another life is on its way. Nothing else can be begun then.
    public private(set) var isChanging = false
    public private(set) var isPaused = false { didSet { if isPaused != oldValue { onPause() } } }
    public private(set) var isManual = false
    public private(set) var quality: RenderProfile.Kind
    public private(set) var timeMode: TemporalDirector.Mode
    /// When it has been paused or goes on again, in whatever way.
    public var onPause: () -> Void = {}
    /// When the lives have been opened, and nobody else can be using them.
    public var onOpen: () -> Void = {}
    /// Before the present life is left or the application ends: whatever depends on it comes to its end, and then calls what it is given,
    /// on the queue of the session.
    public var beforeLeaving: (@escaping () -> Void) -> Void = { $0() }

    /// Where that goes of which nobody needs to be told.
    var log: (String) -> Void = { NSLog("Morphogenesis: %@", $0) }
    private var schedule: SaveSchedule?
    private var timer: DispatchSourceTimer?, hasToldOfFailure = false
    /// While it saves by itself.
    private(set) var isSaving = false
    private let ending = Flag()
    /// The newest save that was found at the start, until a life is shown.
    private var former: URL?
    /// What the user has chosen while a life was on its way, which then counts more than what was saved with it.
    private var hasChosenQuality = false, hasChosenTime = false, hasChosenPalette = false

    private var presented: LookConfig

    /// When this began, and when the first life was shown.
    public let begun = Date()
    public private(set) var shown: Date?
    public private(set) var arrivalTimes: [(what: String, seconds: Double)] = []

    public init(options: LaunchOptions, keeper: LifeKeeper, theatre: Theatre, dialogue: Dialogue, queue: DispatchQueue = .main) {
        (self.options, self.keeper, self.theatre, self.dialogue, self.queue) = (options, keeper, theatre, dialogue, queue)
        quality = options.profile ?? keeper.settings.value.profile
        timeMode = options.time ?? keeper.settings.value.time
        if let palette = options.palette { keeper.settings.change { $0.palette = palette } }
        presented = keeper.settings.value.presentation
        theatre.choose(quality)
        theatre.tune(presented)
    }

    private func tell(_ title: String, _ text: String, then: @escaping () -> Void = {}) { dialogue.speak(title, text, ["OK"]) { _ in then() } }

    // MARK: Beginning

    public func start() {
        isChanging = true
        keeper.open { [self] found in
            queue.async { [self] in
                switch found {
                case .failure(let error): cannotStart(error)
                case .success(let opening):
                    onOpen()
                    begin(with: opening)
                }
            }
        }
        // Real time, by which it is saved.
        var last = Date()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            let now = Date(), dt = min(max(now.timeIntervalSince(last), 0), 5)
            last = now
            self?.pass(dt)
        }
        timer.resume()
        self.timer = timer
    }

    private func cannotStart(_ error: SaveError) {
        let isInUse = error == .inUse
        dialogue.speak(isInUse ? "Morphogenesis is open already" : "The lives cannot be reached",
                       isInUse ? "Another copy of it is keeping the saves in \(keeper.store.directory.path)." : "\(error). Folder: \(keeper.store.directory.path)", ["Quit"]) { [dialogue] _ in dialogue.quit() }
    }

    private func begin(with opening: Opening) {
        switch opening {
        case .goOn(let found, _): former = found.entry.url
        case .ask(.otherLife(_, let found)): former = found
        default: break
        }
        if let file = options.load {
            // Something else was asked for, but what is wrong here has to be known all the same.
            let next = { [self] in go(to: file, orElse: { [dialogue] in dialogue.quit() }) }
            switch opening {
            case .begin: next()
            case .goOn(_, let doubts): tell(of: doubts, goesOn: false, then: next)
            case .ask(let reason): tell("The life that was here cannot be found", words(for: reason) + "\n\nNothing has been changed.", then: next)
            }
            return
        }
        switch opening {
        case .begin: beginNew()
        case .goOn(let found, let doubts):
            // What is remembered of the same life is at least as new as its last save.
            arrive(from: found.file, catchesUp: keeper.settings.value.catchesUp, bringsPalette: keeper.settings.value.knownLife == nil)
            tell(of: doubts, goesOn: true) {}
        case .ask(let reason): ask(reason)
        }
    }

    private func tell(of doubts: [Opening.Doubt], goesOn: Bool, then: @escaping () -> Void) {
        var text: [String] = []
        for doubt in doubts {
            switch doubt {
            case .damaged(let names):
                text.append("These saves cannot be loaded, and are left as they are:\n" + names.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
                keeper.settings.change { $0.toldOf = Array(($0.toldOf + names.keys.sorted()).suffix(200)) }
            case .older(let steps):
                text.append("What was saved last is not among them. " + (goesOn ? "The life goes on from" : "The latest there is comes from") + " \(steps / 10) simulated seconds before.")
            }
        }
        if text.isEmpty { then() } else { tell("Something has happened to the saves", text.joined(separator: "\n\n"), then: then) }
    }

    private func words(for reason: Opening.Reason) -> String {
        switch reason {
        case .vanished(let known): return "A life was here (seed \(known.seed)), but there are no saves of it any more in \(keeper.store.directory.path)."
        case .otherLife(let known, let found): return "The life that was here last (seed \(known.seed)) is not among the saves. The newest there is belongs to another: \(found.lastPathComponent)."
        case .unreadable(let error): return "There are saves, but \(error)."
        }
    }

    /// There was a life, and it is not to be had. Nothing new begins unless the user says so.
    private func ask(_ reason: Opening.Reason) {
        let dials = legacy.map { "\n\nA new life would be born with what is set for the next one: \($0)." } ?? ""
        dialogue.speak("The life that was here cannot be found", words(for: reason) + "\n\nNothing has been changed." + dials, ["Choose a Save…", "Quit", "Begin a New Life"]) { [self] answer in
            switch answer {
            case 0: dialogue.chooseSave("Go On") { [self] url in
                if let url { go(to: url, orElse: { self.ask(reason) }) } else { ask(reason) }
            }
            case 2: leaveFormer(for: nil, orElse: { self.ask(reason) }) { self.beginNew() }
            default: dialogue.quit()
            }
        }
    }

    /// Makes sure that the life that was here last is kept as far as it had come, before anything else begins to be saved.
    private func leaveFormer(for next: SaveFile?, orElse: @escaping () -> Void, then: @escaping () -> Void) {
        guard let former else { return then() }
        keeper.setApart(former, next: next.map { ($0.life, $0.organism.tick) }) { [self] result in
            queue.async { [self] in
                switch result {
                case .success: then()
                case .failure(let error): tell("The life that was here could not be set apart, so it was not left", "\(former.lastPathComponent): \(error).", then: orElse)
                }
            }
        }
    }

    /// What is set for the next life, if anything of it is not as usual.
    private var legacy: String? {
        let next = keeper.settings.value.nextLife, dials = LifeDial.all.filter { next[$0.id] != nil }
        return dials.isEmpty ? nil : dials.map { "\($0.title) \($0.text(next.value(of: $0)))" }.joined(separator: ", ")
    }

    private func beginNew() {
        if let legacy { log("a life begins with what is set for the next one: \(legacy)") }
        beginNew(seed: options.seed ?? Nursery.anySeed(), options.beginning ?? keeper.settings.value.beginning)
    }

    private func beginNew(seed: UInt64, _ beginning: LaunchOptions.Beginning) {
        let config = keeper.settings.value.nextLife.config, start = Date(), time = timeMode
        isChanging = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let (organism, records) = Nursery.begin(seed: seed, config: config, beginning) { [ending] in !ending.isSet }
            guard !ending.isSet else { return }
            let life = UUID()
            keeper.note(records, life: life)
            let grown = Date(), arrival = SimulationRunner(organism: organism, life: life).arrive()
            show(Stage(arrival, time: time), [("growing", grown.timeIntervalSince(start)), ("scene and first look", Date().timeIntervalSince(grown))])
        }
    }

    /// Makes a loaded life ready and shows it.
    private func arrive(from file: SaveFile, catchesUp: Bool, bringsPalette: Bool = true) {
        let time = timeMode
        isChanging = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let start = Date()
            if catchesUp, let savedAt = file.meta?.savedAt {
                let steps = Nursery.missedSteps(savedAt: savedAt, now: start, timeStep: file.organism.config.timeStep)
                keeper.note(Nursery.raise(file.organism, steps: steps) { [ending] in !ending.isSet }, life: file.life)
                guard !ending.isSet else { return }
            }
            let grown = Date(), stage = Stage(SimulationRunner(organism: file.organism, life: file.life).arrive(), camera: file.camera, render: file.render, time: time)
            show(stage, bringsPalette: bringsPalette, [("catching up", grown.timeIntervalSince(start)), ("scene and first look", Date().timeIntervalSince(grown))])
        }
    }

    /// From any thread. `bringsPalette` if it is to be seen in the palette that it was saved with.
    private func show(_ stage: Stage, bringsPalette: Bool = false, _ times: [(String, Double)]) {
        queue.async { [self] in
            guard !ending.isSet else { return }
            arrivalTimes = times
            runner = stage.runner
            let isFirst = shown == nil
            // What was asked for at the start or since holds, and otherwise what was in use when it was saved.
            if hasChosenTime || isFirst && options.time != nil { stage.timeMode = timeMode } else { timeMode = stage.timeMode }
            if let saved = stage.savedProfile, !hasChosenQuality, !isFirst || options.profile == nil {
                quality = saved
                theatre.choose(saved)
            }
            if bringsPalette, !hasChosenPalette, !isFirst || options.palette == nil { keeper.settings.change { $0.palette = stage.palette } }
            stage.palette = keeper.settings.value.palette
            present()
            forgetChoices()
            (isChanging, isPaused, isManual) = (false, false, isFirst && options.mode == .manual)
            schedule = SaveSchedule(interval: keeper.settings.value.autosaveInterval, age: Double(stage.runner.tick) * stage.runner.timeStep)
            if isFirst { shown = Date() }
            former = nil
            setSpeeds(of: stage)
            theatre.show(stage, byHand: isManual)
            if let name = stage.unknownPalette {
                tell("The palette of this life is not known here", "It was saved in “\(name)”, and is shown in \(stage.palette.title). Nothing else about it is different.")
            }
        }
    }

    /// Has everything look as it is set, if it does not yet.
    private func present() {
        let look = keeper.settings.value.presentation
        guard look != presented else { return }
        presented = look
        theatre.tune(look)
    }

    private func forgetChoices() { (hasChosenQuality, hasChosenTime, hasChosenPalette) = (false, false, false) }

    /// No other life has come. What was chosen for it is for the present one.
    private func stay() {
        isChanging = false
        forgetChoices()
        let palette = keeper.settings.value.palette
        theatre.change { $0.palette = palette }
    }

    // MARK: Another life

    /// Goes to a saved life. The present one is saved first, as if the user had asked for it: snapshots thin out with time, and this may be all
    /// that is left of it. It stays if that or the loading fails.
    public func go(to url: URL, orElse: @escaping () -> Void = {}) {
        guard !isChanging || runner == nil else { return }
        isChanging = true
        func give(up title: String, _ error: Error) {
            queue.async { [self] in
                stay()
                tell(title, "\(url.lastPathComponent): \(error)." + (runner == nil ? "" : " The present life goes on."), then: orElse)
            }
        }
        keeper.load(url) { [self] loaded in
            switch loaded {
            case .failure(let error): give(up: "This life could not be loaded", error)
            case .success(let file):
                queue.async { [self] in
                    guard runner != nil else { return leaveFormer(for: file, orElse: orElse) { self.arrive(from: file, catchesUp: false) } }
                    leave(orElse: { give(up: "The present life could not be saved, so it was not left", $0) }) { self.arrive(from: file, catchesUp: false) }
                }
            }
        }
    }

    /// Goes dark and saves the present life by its name. Only if that has succeeded something else may take its place; otherwise it comes back.
    private func leave(orElse: @escaping (Error) -> Void, then: @escaping () -> Void) {
        guard let runner else { return then() }
        beforeLeaving { [self] in
            theatre.darken(over: 0.8) { [self] in
                theatre.presentation { [self] camera, render in
                    keeper.keep(runner, as: .save, camera: camera, render: render) { [self] kept in
                        queue.async { [self] in
                            switch kept {
                            case .success: then()
                            case .failure(let error):
                                theatre.lighten()
                                orElse(error)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Begins a new life with this seed, or any, and with what the user has set for the next one. They are asked first, and the present life is
    /// saved by its name before it goes. It stays if that fails.
    public func beginAnother(seed: UInt64? = nil, _ beginning: LaunchOptions.Beginning) {
        guard !isChanging, let runner else { return }
        let seed = seed ?? Nursery.anySeed(), age = ResearchText.duration(Double(runner.tick) * runner.timeStep)
        let words = "Seed \(seed), \(beginning == .genesis ? "from the seed on" : "already grown"), born with \(legacy ?? "the usual")."
            + "\n\nThe present life (seed \(runner.seed), \(age)) is saved first, under its own name, and you can go back to it with Load. If it cannot be saved it stays, and nothing new begins."
        // What is safe comes first.
        dialogue.speak("Begin a new life?", words, ["Stay Here", "Begin"]) { [self] answer in
            guard answer == 1, !isChanging, self.runner === runner else { return }
            isChanging = true
            leave(orElse: { [self] error in
                stay()
                tell("The present life could not be saved, so it was not left", "\(error). It goes on, and nothing new has begun.")
            }) { self.beginNew(seed: seed, beginning) }
        }
    }

    // MARK: Saving

    /// So many real seconds have gone by.
    func pass(_ dt: Double) {
        guard let runner, !isChanging, !isSaving, !ending.isSet, var schedule else { return }
        schedule.interval = keeper.settings.value.autosaveInterval
        let due = schedule.pass(dt, age: Double(runner.tick) * runner.timeStep)
        self.schedule = schedule
        guard let due else { return }
        isSaving = true
        keep(as: due) { [self] kept in
            isSaving = false
            switch kept {
            case .success(let kept):
                hasToldOfFailure = false
                if let doubt = kept.doubt { NSLog("Morphogenesis: %@: %@", kept.url.lastPathComponent, "\(doubt)") }
            case .failure(let error):
                self.schedule?.failed()
                if !hasToldOfFailure {
                    hasToldOfFailure = true
                    tell("The life could not be saved", "\(error). It goes on, and saving is tried again. Folder: \(keeper.store.directory.path)")
                }
            }
        }
    }

    /// Saves the present life as it is now.
    private func keep(as purpose: LifeKeeper.Purpose, then: @escaping (Result<LifeKeeper.Kept, SaveError>) -> Void) {
        guard let runner else { return }
        theatre.presentation { [self] camera, render in
            keeper.keep(runner, as: purpose, camera: camera, render: render) { [queue] kept in queue.async { then(kept) } }
        }
    }

    /// By the wish of the user.
    public func save() {
        guard !isChanging else { return }
        keep(as: .save) { [self] kept in
            switch kept {
            case .failure(let error): tell("The life could not be saved", "\(error).")
            case .success(let kept): if let doubt = kept.doubt { tell("The life is saved, with a doubt", "\(kept.url.lastPathComponent): \(doubt).") }
            }
        }
    }

    /// Writes the present life to a place of the user's choice, where they have agreed to replace what may be there.
    public func export(to url: URL, then: @escaping (Bool) -> Void = { _ in }) {
        guard let runner else { return then(false) }
        theatre.presentation { [self] camera, render in
            keeper.export(runner, camera: camera, render: render, to: url, replacing: true) { [self] kept in
                queue.async { [self] in
                    if case .failure(let error) = kept { tell("The life could not be exported", "\(error).") }
                    then((try? kept.get()) != nil)
                }
            }
        }
    }

    /// Copies a life in, and asks whether to go to it.
    public func bringIn(_ url: URL) {
        keeper.import(url) { [self] result in
            queue.async { [self] in
                switch result {
                case .failure(let error): tell("This life could not be imported", "\(url.lastPathComponent): \(error).")
                case .success(let copy):
                    dialogue.speak("The life has been imported", "It is among the saves as \(copy.lastPathComponent).", ["Go to It", "Stay Here"]) { [self] in if $0 == 0 { go(to: copy) } }
                }
            }
        }
    }

    /// Saves for the last time and lets go of the store. `then` says whether the application may end.
    public func end(then: @escaping (Bool) -> Void) {
        func close() {
            ending.set()
            timer?.cancel()
            keeper.close()
            then(true)
        }
        guard runner != nil else { return close() }
        beforeLeaving { [self] in
            theatre.darken(over: 0.5) { [self] in
                queue.async { [self] in
                    keep(as: .autosave) { [self] kept in
                        guard case .failure(let error) = kept else { return close() }
                        dialogue.speak("The life could not be saved", "\(error). If you quit now, what has happened since the last save is lost.", ["Stay", "Quit Anyway"]) { [self] answer in
                            if answer == 1 { return close() }
                            theatre.lighten()
                            then(false)
                        }
                    }
                }
            }
        }
    }

    // MARK: What the user asks for

    public func pause(_ isPaused: Bool) {
        guard runner != nil else { return }
        self.isPaused = isPaused
        theatre.change { $0.isPaused = isPaused }
    }

    public func lead(byHand: Bool) {
        guard runner != nil, !isChanging else { return }
        isManual = byHand
        theatre.change { byHand ? $0.takeInHand() : $0.letGo() }
    }

    public func choose(_ quality: RenderProfile.Kind) {
        self.quality = quality
        hasChosenQuality = isChanging
        keeper.settings.change { $0.profile = quality }
        theatre.choose(quality)
    }

    /// While another life is on its way it is for that one. The present one is saved in what it has been seen in.
    public func choose(_ palette: Palette) {
        hasChosenPalette = isChanging
        keeper.settings.change { $0.palette = palette }
        if !isChanging { theatre.change { $0.palette = palette } }
        present()
    }

    /// Changes what is remembered, and lets whatever of it can act at once do so: the presentation and the speeds. What a life is born with is for the next one.
    /// A palette is chosen with `choose`.
    public func adjust(_ change: (inout AppSettings) -> Void) {
        let before = keeper.settings.value
        keeper.settings.change(change)
        let now = keeper.settings.value
        assert(now.palette == before.palette)
        present()
        if now.speeds != before.speeds { theatre.change { self.setSpeeds(of: $0) } }
    }

    private func setSpeeds(of stage: Stage) {
        let speeds = keeper.settings.value.speeds
        (stage.speed, stage.cameraSpeed) = (speeds.value(of: SpeedDial.life), speeds.value(of: SpeedDial.camera))
    }

    public func choose(_ time: TemporalDirector.Mode) {
        timeMode = time
        hasChosenTime = isChanging
        keeper.settings.change { $0.time = time }
        theatre.change { $0.timeMode = time }
    }
}

/// Something that happens once, for several threads.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
