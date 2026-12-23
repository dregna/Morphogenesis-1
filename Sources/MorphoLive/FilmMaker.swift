import Dispatch
import Foundation
import Metal
import MorphoCamera
import MorphoCore
import MorphoRender

extension LifeKeeper {
    /// A copy of the organism of a runner as it is at this moment, by way of what would be saved. What the runner has to say of retired branches is kept for the log.
    public func copy(_ runner: SimulationRunner, camera: Data?, render: Data?, then: @escaping (Result<SaveFile, SaveError>) -> Void) {
        runner.freeze(camera: camera, render: render) { [self] frozen, retired in
            note(retired, life: runner.life)
            DispatchQueue.global(qos: .userInitiated).async {
                then(Result { try SaveFile.decode(frozen.encode()) }.mapError { $0 as? SaveError ?? .unreadable("\($0)") })
            }
        }
    }
}

/// Makes a film of what is to come, frame by frame and each in full quality, however long one takes.
///
/// It is of a copy of the life. The copy lives on in the film just as the other will, only that the camera may choose its ways differently; the
/// living one has no part in it. The same life, plan and camera always give the same film.
public final class FilmMaker: @unchecked Sendable {
    public struct Progress: Equatable, Sendable {
        public var done = 0, total = 0
        /// Real seconds for a frame, on average so far. Nil before the first.
        public var perFrame: Double?
        public init() {}
        public var remaining: Double? { perFrame.map { $0 * Double(total - done) } }
    }

    /// What has become of it.
    public struct Outcome: Sendable {
        /// Nil if there is nothing that could be played, or if it has no name yet.
        public let url: URL?
        public let frames: Int, seconds: Double
        /// Real seconds that it took.
        public let took: Double
        public let codec: FilmFile.Codec, size: SIMD2<Int>
        /// Why it ended early, if not by the wish of the user.
        public let problem: String?
    }

    private let stage: Stage, plan: FilmPlan, film: FilmFile, renderer: Renderer, presenter: Presenter
    private let lock = NSLock()
    private var isStopped = false
    /// Pictures take turns, so that one can be looked at while the next is drawn.
    private var pictures: [MTLTexture] = []
    /// For trials: a fault to be found.
    public var losesFrames = false

    /// `life` is a copy that nobody else uses. Takes a second or so.
    public init(of life: SaveFile, plan: FilmPlan, aspect: Double, look: LookConfig, speeds: DialPositions, folder: URL, name: String, device: MTLDevice, makeFilm: ((SIMD2<Int>) throws -> FilmFile)? = nil) throws {
        let size = plan.size(aspect: aspect)
        film = try makeFilm?(size) ?? FilmFile(in: folder, named: name, size: size, framesPerSecond: plan.framesPerSecond, device: device)
        renderer = try Renderer(device: device)
        presenter = try renderer.presenter()
        (renderer.profile, renderer.look) = (.exhibition(width: size.x, height: size.y), look)
        stage = Stage(SimulationRunner(organism: life.organism, life: life.life).arrive(), camera: life.camera, render: life.render)
        (stage.speed, stage.cameraSpeed, stage.aspect) = (speeds.value(of: SpeedDial.life), speeds.value(of: SpeedDial.camera), Double(size.x) / Double(size.y))
        self.plan = plan
    }

    public var size: SIMD2<Int> { film.size }
    public var codec: FilmFile.Codec { film.codec }
    /// How the copy has lived, for whoever wants to compare.
    public var runner: SimulationRunner { stage.runner }

    /// Ends it after the present frame. What there is by then is kept.
    public func stop() { lock.withLock { isStopped = true } }

    /// Begins on a thread of its own. `onFrame` is given every finished picture, which stays as it is for the next two; `then` comes last. Both on that thread.
    public func start(onFrame: @escaping (Progress, MTLTexture) -> Void, then: @escaping (Outcome) -> Void) {
        let thread = Thread { [self] in then(work(onFrame)) }
        (thread.name, thread.qualityOfService) = ("morphogenesis.film", .userInitiated)
        thread.start()
    }

    private func work(_ onFrame: (Progress, MTLTexture) -> Void) -> Outcome {
        let begun = Date(), dt = 1 / Double(plan.framesPerSecond)
        var progress = Progress(), problem: String?
        progress.total = plan.frames
        do {
            while progress.done < progress.total, !lock.withLock({ isStopped }) {
                try autoreleasepool {
                    let picture = try draw(dt: dt, frame: progress.done)
                    progress.done += 1
                    progress.perFrame = Date().timeIntervalSince(begun) / Double(progress.done)
                    onFrame(progress, picture)
                }
            }
        } catch {
            problem = "\(error)"
        }
        stage.runner.stop()
        let seconds = Double(progress.done) * dt, url = film.finish(at: seconds)
        if url == nil, progress.done > 0 { problem = [problem, film.trouble ?? (problem == nil ? "there is nothing in it that can be played" : nil)].compactMap { $0 }.joined(separator: ". Besides, ") }
        return Outcome(url: url, frames: film.count, seconds: seconds, took: Date().timeIntervalSince(begun), codec: film.codec, size: film.size, problem: problem)
    }

    private func draw(dt: Double, frame index: Int) throws -> MTLTexture {
        let moment = stage.advance(by: dt)
        // Everything it was asked for is done before the next frame, whoever is faster.
        while !stage.runner.isAtRest { usleep(100) }
        for delta in stage.takeDue() { try renderer.apply(delta) }
        guard let commands = renderer.queue.makeCommandBuffer(), let frame = try film.frame(), let target = frame.texture else { throw RenderError.outOfMemory("a frame of the film") }
        let picture = try self.picture(index)
        try renderer.encode(pose: moment.pose, light: moment.light, simTime: moment.time, into: FrameTarget(commands: commands, texture: picture), largestTile: Offscreen.largestTile)
        presenter.encode(picture, to: target, shade: 1, into: commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw RenderError.failed("the GPU gave up: \(error.localizedDescription)") }
        if !losesFrames || index % 2 == 0 { try film.add(frame, at: Double(index) * dt) }
        return picture
    }

    private func picture(_ index: Int) throws -> MTLTexture {
        if pictures.count < 3 {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.outputFormat, width: film.size.x, height: film.size.y, mipmapped: false)
            (descriptor.storageMode, descriptor.usage) = (.private, [.renderTarget, .shaderRead])
            guard let texture = renderer.device.makeTexture(descriptor: descriptor) else { throw RenderError.outOfMemory("a picture of \(film.size.x) × \(film.size.y)") }
            pictures.append(texture)
        }
        return pictures[index % 3]
    }
}

/// A film of what is seen, as it is seen, in real time.
///
/// Frames keep the time at which they were on display. If one is left out, because the picture was late or the film could not be written fast enough,
/// the one before it stays until the next: the film never runs slower or faster than the life did.
public final class LiveFilm: @unchecked Sendable {
    private let film: FilmFile
    private let lock = NSLock(), queue = DispatchQueue(label: "morphogenesis.recording", qos: .userInitiated), inFlight = DispatchGroup()
    private var first: Double?, last = 0.0, problem: String?, isOver = false, frames = 0, missed = 0
    private let onProblem: (String) -> Void
    /// For trials: a fault to be found.
    public var losesFrames = false
    private var turn = 0

    /// `onProblem` is called once, on some queue, if it cannot go on. What there is by then is still to be finished.
    public init(_ film: FilmFile, onProblem: @escaping (String) -> Void) { (self.film, self.onProblem) = (film, onProblem) }

    public var size: SIMD2<Int> { film.size }
    public var codec: FilmFile.Codec { film.codec }
    public var state: (seconds: Double, frames: Int, missed: Int) { lock.withLock { (last - (first ?? last), frames, missed) } }

    /// Draws the picture into the film as well, as it is to be on display at `time`, with the rest of `commands`.
    public func draw(_ picture: MTLTexture, with presenter: Presenter, shade: Double, at time: Double, into commands: MTLCommandBuffer) {
        // The coder may take its time, but never with the lock: whoever draws the picture must not wait for it.
        let isWanted = lock.withLock { () -> Bool in
            guard !isOver, problem == nil else { return false }
            if first == nil { first = time }
            last = max(last, time)
            turn += 1
            return !losesFrames || turn % 2 == 1
        }
        guard isWanted else { return }
        let frame: FilmFile.Frame?
        do { frame = try film.frame() } catch { return fail(error) }
        lock.withLock { missed = film.missed }
        guard let frame, let target = frame.texture else { return }
        presenter.encode(picture, to: target, shade: shade, keepsShape: true, into: commands)
        inFlight.enter()
        commands.addCompletedHandler { [self] commands in
            let isWhole = commands.error == nil
            queue.async { [self] in
                defer { inFlight.leave() }
                let (start, isWell) = lock.withLock { (first ?? time, problem == nil) }
                guard isWhole, isWell else { return }
                do { try film.add(frame, at: time - start) } catch { return fail(error) }
                lock.withLock { frames = film.count }
            }
        }
    }

    private func fail(_ error: Error) {
        let isFirst = lock.withLock { () -> Bool in
            defer { problem = problem ?? "\(error)" }
            return problem == nil
        }
        if isFirst { queue.async { [onProblem] in onProblem("\(error)") } }
    }

    /// Why there is no film, though it may still come. Only once it is finished.
    public var trouble: String? { film.trouble }

    /// Ends it. `then` is given where it is, or nil if nothing of it can be played, on some queue.
    public func finish(then: @escaping (URL?) -> Void) {
        lock.withLock { isOver = true }
        inFlight.notify(queue: queue) { [self] in
            let length = lock.withLock { last - (first ?? last) + 1.0 / 60 }
            then(film.finish(at: length))
        }
    }
}
