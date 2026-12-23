import AppKit
import MorphoCamera
import MorphoCore
import MorphoLive
import MorphoRender
import UniformTypeIdentifiers

/// The life that goes on, from the first start of the application to the last: where it comes from, when it is saved, and
/// how another takes its place. On the main thread; all that takes time is done elsewhere.
final class Session {
    let keeper: LifeKeeper
    let loop: FrameLoop
    private let options: LaunchOptions
    /// Tells the user something, or asks: a title, what there is to say, and answers of which the first is the usual one.
    private let speak: (_ title: String, _ text: String, _ answers: [String], _ then: @escaping (Int) -> Void) -> Void

    /// The life on display. Nil before the first.
    private(set) var runner: SimulationRunner?
    /// While another life is on its way. Nothing else can be begun then.
    private(set) var isChanging = false
    private(set) var isPaused = false, isManual = false
    private(set) var quality: RenderProfile.Kind
    private(set) var timeMode: TemporalDirector.Mode

    private var schedule: SaveSchedule?
    private var timer: Timer?, isSaving = false, hasToldOfFailure = false
    private let ending = Flag()
    /// The newest save that was found at the start, until a life is shown.
    private var former: URL?

    /// When this began, and when the first life was shown.
    let begun = Date()
    private(set) var shown: Date?
    private(set) var arrivalTimes: [(what: String, seconds: Double)] = []

    init(options: LaunchOptions, keeper: LifeKeeper, loop: FrameLoop, speak: @escaping (String, String, [String], @escaping (Int) -> Void) -> Void) {
        (self.options, self.keeper, self.loop, self.speak) = (options, keeper, loop, speak)
        quality = options.profile ?? keeper.settings.value.profile
        timeMode = options.time ?? keeper.settings.value.time
        choose(quality)
    }

    private func tell(_ title: String, _ text: String) { speak(title, text, ["OK"]) { _ in } }

    // MARK: Beginning

    func start() {
        isChanging = true
        keeper.open { [self] found in
            DispatchQueue.main.async { [self] in
                switch found {
                case .failure(let error): cannotStart(error)
                case .success(let opening): begin(with: opening)
                }
            }
        }
        // Real time, by which it is saved.
        var last = Date()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            let now = Date(), dt = min(max(now.timeIntervalSince(last), 0), 5)
            last = now
            self?.pass(dt)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func cannotStart(_ error: SaveError) {
        let isInUse = error == .inUse
        speak(isInUse ? "Morphogenesis is open already" : "The lives cannot be reached",
              isInUse ? "Another copy of it is keeping the saves in \(keeper.store.directory.path)." : "\(error). Folder: \(keeper.store.directory.path)", ["Quit"]) { _ in NSApp.terminate(nil) }
    }

    private func begin(with opening: Opening) {
        switch opening {
        case .goOn(let found, _): former = found.entry.url
        case .ask(.otherLife(_, let found)): former = found
        default: break
        }
        if let file = options.load { return go(to: file, orElse: { NSApp.terminate(nil) }) }
        switch opening {
        case .begin: beginNew()
        case .goOn(let found, let doubts):
            arrive(from: found.file, catchesUp: keeper.settings.value.catchesUp)
            tell(of: doubts)
        case .ask(let reason): ask(reason)
        }
    }

    private func tell(of doubts: [Opening.Doubt]) {
        var text: [String] = []
        for doubt in doubts {
            switch doubt {
            case .damaged(let names):
                text.append("These saves cannot be loaded, and have been left as they are:\n" + names.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
                keeper.settings.change { $0.toldOf = Array(($0.toldOf + names.keys.sorted()).suffix(200)) }
            case .older(let steps):
                text.append("What was saved last is not among them. The life goes on from \(steps / 10) simulated seconds before.")
            }
        }
        if !text.isEmpty { tell("Something has happened to the saves", text.joined(separator: "\n\n")) }
    }

    /// There was a life, and it is not to be had. Nothing new begins unless the user says so.
    private func ask(_ reason: Opening.Reason) {
        let text: String
        switch reason {
        case .vanished(let known): text = "A life was here (seed \(known.seed)), but there are no saves of it any more in \(keeper.store.directory.path)."
        case .otherLife(let known, let found): text = "The life that was here last (seed \(known.seed)) is not among the saves. The newest there is belongs to another: \(found.lastPathComponent)."
        case .unreadable(let error): text = "There are saves, but \(error)."
        }
        speak("The life that was here cannot be found", text + "\n\nNothing has been changed.",
              ["Choose a Save…", "Quit", "Begin a New Life"]) { [self] answer in
            switch answer {
            case 0: chooseFile("Go On") { [self] url in
                if let url { go(to: url, orElse: { self.ask(reason) }) } else { ask(reason) }
            }
            case 2: leaveFormer(for: nil, orElse: { self.ask(reason) }) { self.beginNew() }
            default: NSApp.terminate(nil)
            }
        }
    }

    /// Makes sure that the life that was here last is kept, before another begins to be saved. All on the main thread.
    private func leaveFormer(for other: UUID?, orElse: @escaping () -> Void, then: @escaping () -> Void) {
        guard let former else { return then() }
        keeper.setApart(former, other: other) { [self] result in
            DispatchQueue.main.async { [self] in
                switch result {
                case .success: then()
                case .failure(let error): speak("The life that was here could not be set apart, so it was not left", "\(former.lastPathComponent): \(error).", ["OK"]) { _ in orElse() }
                }
            }
        }
    }

    private func beginNew() {
        let seed = options.seed ?? Nursery.anySeed(), beginning = options.beginning ?? keeper.settings.value.beginning, start = Date()
        isChanging = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let (organism, records) = Nursery.begin(seed: seed, beginning) { [ending] in !ending.isSet }
            guard !ending.isSet else { return }
            let life = UUID()
            keeper.note(records, life: life)
            let grown = Date(), arrival = SimulationRunner(organism: organism, life: life).arrive()
            let stage = Stage(arrival, time: timeMode)
            note([("growing", grown.timeIntervalSince(start)), ("scene and first look", Date().timeIntervalSince(grown))])
            DispatchQueue.main.async { self.show(stage) }
        }
    }

    /// Makes a loaded life ready, off the main thread, and shows it.
    private func arrive(from file: SaveFile, catchesUp: Bool) {
        isChanging = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let start = Date()
            if catchesUp, let savedAt = file.meta?.savedAt {
                let steps = Nursery.missedSteps(savedAt: savedAt, now: start, timeStep: file.organism.config.timeStep)
                keeper.note(Nursery.raise(file.organism, steps: steps) { [ending] in !ending.isSet }, life: file.life)
                guard !ending.isSet else { return }
            }
            let grown = Date(), stage = Stage(SimulationRunner(organism: file.organism, life: file.life).arrive(), camera: file.camera, render: file.render, time: timeMode)
            note([("catching up", grown.timeIntervalSince(start)), ("scene and first look", Date().timeIntervalSince(grown))])
            DispatchQueue.main.async { self.show(stage) }
        }
    }

    private func note(_ times: [(String, Double)]) { DispatchQueue.main.async { self.arrivalTimes = times } }

    private func show(_ stage: Stage) {
        runner = stage.runner
        // What was asked for at the start or since holds, and otherwise what was in use when it was saved.
        if shown == nil, let time = options.time { stage.timeMode = time }
        timeMode = stage.timeMode
        if let saved = stage.savedProfile, options.profile == nil || shown != nil { choose(saved) }
        let beginsByHand = shown == nil && options.mode == .manual
        (isChanging, isPaused, isManual) = (false, false, beginsByHand)
        schedule = SaveSchedule(interval: keeper.settings.value.autosaveInterval, age: Double(stage.runner.tick) * stage.runner.timeStep)
        if shown == nil { shown = Date() }
        former = nil
        loop.perform {
            $0.show(stage)
            if beginsByHand {
                // The director makes the first picture.
                _ = stage.advance(by: 1e-3)
                stage.takeInHand()
            }
        }
    }

    // MARK: Another life

    /// Goes to a saved life. The present one is saved first, as if the user had asked for it: snapshots thin out with time, and this may be all
    /// that is left of it. It stays if that or the loading fails.
    func go(to url: URL, orElse: @escaping () -> Void = {}) {
        guard !isChanging || runner == nil else { return }
        isChanging = true
        func give(up title: String, _ error: Error) {
            DispatchQueue.main.async { [self] in
                isChanging = false
                speak(title, "\(url.lastPathComponent): \(error)." + (runner == nil ? "" : " The present life goes on."), ["OK"]) { _ in orElse() }
            }
        }
        keeper.load(url) { [self] loaded in
            switch loaded {
            case .failure(let error): give(up: "This life could not be loaded", error)
            case .success(let file):
                DispatchQueue.main.async { [self] in
                    guard let runner else { return leaveFormer(for: file.life, orElse: orElse) { self.arrive(from: file, catchesUp: false) } }
                    loop.perform { [self] loop in
                        loop.darken(over: 0.8) { [self] loop in
                            guard let stage = loop.stage else { return }
                            let saved = stage.saved(profile: loop.profile.kind)
                            keeper.keep(runner, as: .save, camera: saved.camera, render: saved.render) { [self] kept in
                                switch kept {
                                case .success: DispatchQueue.main.async { self.arrive(from: file, catchesUp: false) }
                                case .failure(let error):
                                    self.loop.perform { $0.lighten() }
                                    give(up: "The present life could not be saved, so it was not left", error)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Saving

    private func pass(_ dt: Double) {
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

    /// Saves the present life as it is now. `then` is called on the main thread.
    func keep(as purpose: LifeKeeper.Purpose, then: @escaping (Result<LifeKeeper.Kept, SaveError>) -> Void) {
        guard let runner else { return }
        loop.perform { [self] loop in
            let saved = loop.stage?.saved(profile: loop.profile.kind)
            keeper.keep(runner, as: purpose, camera: saved?.camera, render: saved?.render) { kept in DispatchQueue.main.async { then(kept) } }
        }
    }

    /// Writes the present life to a place of the user's choice.
    func export(to url: URL, then: @escaping (Result<LifeKeeper.Kept, SaveError>) -> Void) {
        guard let runner else { return }
        loop.perform { [self] loop in
            let saved = loop.stage?.saved(profile: loop.profile.kind)
            // The panel has asked whether to replace what is there.
            keeper.export(runner, camera: saved?.camera, render: saved?.render, to: url, replacing: true) { kept in DispatchQueue.main.async { then(kept) } }
        }
    }

    /// Saves for the last time and lets go of the store. `then` says whether the application may end.
    func end(then: @escaping (Bool) -> Void) {
        func close() {
            ending.set()
            timer?.invalidate()
            keeper.close()
            then(true)
        }
        guard runner != nil else { return close() }
        loop.perform { $0.darken(over: 0.5) { _ in
            DispatchQueue.main.async { [self] in
                keep(as: .autosave) { [self] kept in
                    guard case .failure(let error) = kept else { return close() }
                    speak("The life could not be saved", "\(error). If you quit now, what has happened since the last save is lost.", ["Stay", "Quit Anyway"]) { [self] answer in
                        if answer == 1 { return close() }
                        loop.perform { $0.lighten() }
                        then(false)
                    }
                }
            }
        } }
    }

    // MARK: What the user asks for

    func perform(_ command: Command) {
        switch command {
        case .pause:
            guard runner != nil else { return }
            isPaused.toggle()
            loop.perform { [isPaused] in $0.stage?.isPaused = isPaused }
        case .autonomous:
            isManual = false
            loop.perform { $0.stage?.letGo() }
        case .manual:
            guard runner != nil else { return }
            isManual = true
            loop.perform { $0.stage?.takeInHand() }
        case .wholeBody: loop.perform { $0.stage?.frameWholeBody() }
        case .save:
            guard !isChanging else { return }
            keep(as: .save) { [self] kept in
                if case .failure(let error) = kept { tell("The life could not be saved", "\(error).") }
                if case .success(let kept) = kept, let doubt = kept.doubt { tell("The life is saved, with a doubt", "\(kept.url.lastPathComponent): \(doubt).") }
            }
        case .load:
            guard !isChanging else { return }
            chooseFile("Load") { [self] url in if let url { go(to: url) } }
        case .bringIn:
            chooseFile("Import", from: nil) { [self] url in if let url { bringIn(url) } }
        case .export: chooseTarget()
        case .development, .interactive, .exhibition:
            choose(command.quality!)
            keeper.settings.change { [quality] in $0.profile = quality }
        case .cinematic, .realTime:
            timeMode = command == .cinematic ? .cinematic : .realTime
            keeper.settings.change { [timeMode] in $0.time = timeMode }
            loop.perform { [timeMode] in $0.stage?.timeMode = timeMode }
        case .catchUp: keeper.settings.change { $0.catchesUp.toggle() }
        case .autosave1, .autosave3, .autosave10, .autosave30: keeper.settings.change { $0.autosaveInterval = command.autosaveInterval! }
        case .fullScreen: break
        }
    }

    /// Whether a menu item has a tick, and whether it can be chosen now.
    func state(of command: Command) -> (isOn: Bool, isEnabled: Bool) {
        let settings = keeper.settings.value, isThere = runner != nil && !isChanging
        switch command {
        case .pause: return (isPaused, runner != nil)
        case .autonomous: return (!isManual, isThere)
        case .manual: return (isManual, isThere)
        case .wholeBody, .save, .load, .export, .bringIn: return (false, isThere)
        case .development, .interactive, .exhibition: return (quality == command.quality, true)
        case .cinematic: return (timeMode == .cinematic, true)
        case .realTime: return (timeMode == .realTime, true)
        case .catchUp: return (settings.catchesUp, true)
        case .autosave1, .autosave3, .autosave10, .autosave30: return (settings.autosaveInterval == command.autosaveInterval, true)
        case .fullScreen: return (false, true)
        }
    }

    private func choose(_ quality: RenderProfile.Kind) {
        self.quality = quality
        loop.perform { $0.choose(quality) }
    }

    /// Copies a life in, and asks whether to go to it.
    private func bringIn(_ url: URL) {
        keeper.import(url) { [self] result in
            DispatchQueue.main.async { [self] in
                switch result {
                case .failure(let error): tell("This life could not be imported", "\(url.lastPathComponent): \(error).")
                case .success(let copy):
                    speak("The life has been imported", "It is among the saves as \(copy.lastPathComponent).", ["Go to It", "Stay Here"]) { [self] in if $0 == 0 { go(to: copy) } }
                }
            }
        }
    }

    // MARK: Files

    private static let type = UTType(filenameExtension: SaveStore.fileExtension) ?? .data

    /// `then` with nil if the user has changed their mind.
    private func chooseFile(_ prompt: String, from folder: URL? = nil, then: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.allowedContentTypes = [Self.type]
        let saves = keeper.store.directory.appendingPathComponent(SaveStore.Kind.manual.rawValue)
        if prompt != "Import" { panel.directoryURL = FileManager.default.fileExists(atPath: saves.path) ? saves : keeper.store.directory }
        present(panel, then)
    }

    private func chooseTarget() {
        guard let runner else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Seed \(runner.seed).\(SaveStore.fileExtension)"
        panel.allowedContentTypes = [Self.type]
        present(panel) { [self] url in
            guard let url else { return }
            export(to: url) { [self] in if case .failure(let error) = $0 { tell("The life could not be exported", "\(error).") } }
        }
    }

    private func present(_ panel: NSSavePanel, _ then: @escaping (URL?) -> Void) {
        let done = { (answer: NSApplication.ModalResponse) in then(answer == .OK ? panel.url : nil) }
        if let window = NSApp.mainWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }
}

/// Something that happens once, for several threads.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
