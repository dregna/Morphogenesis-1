import AppKit
import Metal
import MorphoCore
import MorphoLive
import MorphoRender

/// Takes pictures and makes films, and sees to it that nothing of that ever stands in the way of the life. On the main queue.
final class Studio {
    private enum Work { case nothing, starting, recording(LiveFilm), making(FilmMaker), ending }

    private let session: Session, loop: FrameLoop
    /// Something has gone wrong, which the user has to know.
    private let onTrouble: (_ title: String, _ text: String, _ then: @escaping () -> Void) -> Void
    let pictures: URL, films: URL
    private var work = Work.nothing { didSet { onChange() } }
    /// Why the recording that is being finished had to end.
    private var breach: String?
    private var progress = FilmMaker.Progress(), waiting: [() -> Void] = [], photographs = 0
    private(set) var last = ""
    var onChange: () -> Void = {}
    /// For trials.
    private(set) var latestPicture: URL?, latestFilm: URL?, outcome: FilmMaker.Outcome?, stood = 0.0
    var hasSeam = false, losesFrames = false

    /// `own` is a folder for everything, if lives are not kept in the usual one.
    init(session: Session, loop: FrameLoop, own: URL?, onTrouble: @escaping (_ title: String, _ text: String, _ then: @escaping () -> Void) -> Void) {
        (self.session, self.loop, self.onTrouble) = (session, loop, onTrouble)
        let files = FileManager.default
        pictures = own?.appendingPathComponent("Pictures", isDirectory: true) ?? files.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Morphogenesis", isDirectory: true)
        films = own?.appendingPathComponent("Films", isDirectory: true) ?? files.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Morphogenesis", isDirectory: true)
        // What a crash has left there. Nobody else can be at work on it, once the lives are open.
        session.onOpen = { [films] in DispatchQueue.global(qos: .utility).async { if FileManager.default.fileExists(atPath: films.path) { FilmFile.sweep(films) } } }
        session.beforeLeaving = { [weak self] then in self?.end(then: then) ?? then() }
    }

    var isRecording: Bool { if case .recording = work { return true }; return false }
    var isMaking: Bool { if case .making = work { return true }; return false }
    var isIdle: Bool { if case .nothing = work { return true }; return false }
    var isBusy: Bool { !isIdle || photographs > 0 }

    /// What is going on, or what came of it last.
    var news: String {
        switch work {
        case .nothing: return photographs > 0 ? "The picture is being written …" : last
        case .starting: return "The film is being prepared …"
        case .ending: return "The film is being finished …"
        case .recording(let film):
            let state = film.state
            return "Recording: \(ResearchText.duration(state.seconds)), \(state.frames) frames" + (state.missed > 0 ? ", \(state.missed) left out" : "") + ", \(film.size.x) × \(film.size.y)"
        case .making(let maker):
            let rest = progress.remaining.map { ". At this pace " + ResearchText.duration($0) + " to go" } ?? ""
            return "Film: \(progress.done) of \(progress.total) frames, \(maker.size.x) × \(maker.size.y)" + rest
        }
    }

    private var name: String? { session.runner.map { LifeKeeper.name(seed: $0.seed, age: Double($0.tick) * $0.timeStep) } }

    // MARK: Pictures

    func photograph() {
        guard photographs == 0, let name, isIdle || isRecording else { return NSSound.beep() }
        photographs += 1
        onChange()
        let length = session.keeper.settings.value.pictureLength, start = Date()
        loop.perform { [self, pictures, hasSeam] loop in
            loop.photograph(length: length, hasSeam: hasSeam) { image, stood in
                let kept = Result { try PictureFile.keep(image.get(), in: pictures, named: name) }, size = (try? image.get()).map { "\($0.width) × \($0.height)" } ?? ""
                DispatchQueue.main.async { [self] in
                    photographs -= 1
                    self.stood = stood
                    switch kept {
                    case .success(let url):
                        latestPicture = url
                        last = "\(url.lastPathComponent), \(size)"
                        NSLog("Morphogenesis: %@, %@, after %.2f s, for %.2f of which the view stood", url.lastPathComponent, size, Date().timeIntervalSince(start), stood)
                    case .failure(let error):
                        last = "No picture: \(error)"
                        onTrouble("The picture could not be taken", "\(error).") {}
                    }
                    onChange()
                }
            }
        }
    }

    // MARK: Films of what is seen

    func toggleRecording() {
        switch work {
        case .recording: end()
        case .nothing: record()
        default: NSSound.beep()
        }
    }

    private func record() {
        guard let name, !session.isChanging else { return NSSound.beep() }
        work = .starting
        let (window, device) = loop.ask { ($0.windowSize, $0.renderer.device) }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let size = FilmPlan.size(height: window.y, aspect: Double(window.x) / Double(window.y)), film = Result { try FilmFile(in: films, named: name, size: size, isLive: true, device: device) }
            DispatchQueue.main.async { [self] in
                switch film {
                case .failure(let error): give(up: error)
                case .success(let film):
                    let live = LiveFilm(film) { problem in DispatchQueue.main.async { [weak self] in self?.brokeOff(problem) } }
                    live.losesFrames = losesFrames
                    work = .recording(live)
                    loop.perform { $0.record(live) }
                    // Somebody may have wanted to leave meanwhile.
                    if !waiting.isEmpty { end() }
                }
            }
        }
    }

    private func give(up error: Error) {
        last = "No film: \(error)"
        done(("The film could not be begun", "\(error)."))
    }

    private func brokeOff(_ problem: String) {
        guard isRecording else { return }
        breach = problem
        end()
    }

    // MARK: Films of what is to come

    func toggleMaking() {
        switch work {
        case .making: end()
        case .nothing: make()
        default: NSSound.beep()
        }
    }

    private func make() {
        guard let name, let runner = session.runner, !session.isChanging else { return NSSound.beep() }
        work = .starting
        let settings = session.keeper.settings.value, (aspect, device) = loop.ask { (Double($0.windowSize.x) / Double($0.windowSize.y), $0.renderer.device) }
        loop.presentation { [self] camera, render in
            session.keeper.copy(runner, camera: camera, render: render) { [self] copy in
                let maker = Result { try FilmMaker(of: copy.get(), plan: settings.film, aspect: aspect, look: settings.presentation, speeds: settings.speeds, folder: films, name: name + ", what came next", device: device) }
                DispatchQueue.main.async { [self] in
                    switch maker {
                    case .failure(let error): give(up: error)
                    case .success(let maker): start(maker)
                    }
                }
            }
        }
    }

    private func start(_ maker: FilmMaker) {
        maker.losesFrames = losesFrames
        progress = .init()
        work = .making(maker)
        maker.start { [weak self] progress, picture in
            self?.loop.perform { $0.show(guest: picture) }
            DispatchQueue.main.async { self?.progress = progress }
        } then: { [self] outcome in
            loop.perform { $0.show(guest: nil) }
            DispatchQueue.main.async { [self] in
                (self.outcome, latestFilm) = (outcome, outcome.url)
                last = outcome.url.map { "\($0.lastPathComponent): \(outcome.frames) frames, \(ResearchText.duration(outcome.seconds)), \(outcome.codec.name)" } ?? "No film."
                NSLog("Morphogenesis: %@ took %.1f s", last, outcome.took)
                done(outcome.problem.map { (outcome.url == nil ? "There is no film" : "The film has ended early", "\($0)." + Self.rest(outcome.url)) })
            }
        }
        if !waiting.isEmpty { maker.stop() }
    }

    // MARK: The end

    /// Ends whatever is going on, keeps what there is of it, and then does `then`.
    func end(then: (() -> Void)? = nil) {
        if let then { waiting.append(then) }
        switch work {
        case .nothing: done()
        // They look by themselves whether somebody waits.
        case .starting, .ending: break
        case .making(let maker): maker.stop()
        case .recording(let film):
            work = .ending
            loop.perform { loop in
                loop.record(nil)
                film.finish { url in
                    DispatchQueue.main.async { [self] in
                        latestFilm = url
                        let state = film.state
                        last = url.map { "\($0.lastPathComponent): \(ResearchText.duration(state.seconds)), \(state.frames) frames, \(film.codec.name)" + (state.missed > 0 ? ", \(state.missed) left out" : "") } ?? "No film: \(film.trouble ?? "nothing of it can be played")"
                        let breach = breach
                        self.breach = nil
                        done(film.trouble.map { ("There is no film", "\($0). The life goes on.") } ?? breach.map { ("The recording has ended", "\($0)." + Self.rest(url)) })
                    }
                }
            }
        }
    }

    private static func rest(_ film: URL?) -> String { (film.map { " What there was until then is in \($0.lastPathComponent)." } ?? "") + " The life goes on." }

    /// If something went wrong, whoever waits to leave the life or to quit has to wait until that is told: nobody would be there to hear it afterwards.
    private func done(_ trouble: (title: String, text: String)? = nil) {
        if let trouble, !waiting.isEmpty { return onTrouble(trouble.title, trouble.text) { [self] in done() } }
        work = .nothing
        if let trouble { return onTrouble(trouble.title, trouble.text) {} }
        let waiting = waiting
        self.waiting = []
        for then in waiting { then() }
    }

    func showFiles() {
        for folder in [pictures, films] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        NSWorkspace.shared.activateFileViewerSelecting([latestFilm, latestPicture].compactMap { $0 }.isEmpty ? [pictures, films] : [latestFilm, latestPicture].compactMap { $0 })
    }
}
