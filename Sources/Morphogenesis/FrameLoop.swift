import CoreGraphics
import Metal
import MorphoCamera
import MorphoLive
import MorphoRender
import QuartzCore
import simd

/// Draws the stage into a window, frame by frame, on a thread of its own. While there is no window to be seen, or no
/// display to say when, it goes on without drawing, so that the life goes on as well.
///
/// All that changes the stage has to come through `perform`.
final class FrameLoop: @unchecked Sendable {
    /// What a trial wants to know about frames.
    struct Measurements {
        /// By when they were on display, if the system says so, and by when they were begun.
        var shown = FrameLog(), begun = FrameLog()
        /// Seconds of the GPU and of the processor for each frame.
        var gpu: [Double] = [], cpu: [Double] = []
        var steps: [Int] = [], sizes: [SIMD2<Int>] = []
        /// Frames of the display on which a frame was due and the GPU was not ready.
        var held = 0
        /// Frames that the GPU finished only after they should have been on display.
        var late = 0
        var mostMemory = 0

        mutating func add(begunAt time: Double, meant interval: Double, refresh: Double, cpu: Double, step: Int, size: SIMD2<Int>, memory: Int) {
            begun.add(at: time, meant: interval, refresh: refresh)
            self.cpu.append(cpu)
            steps.append(step)
            if sizes.last != size { sizes.append(size) }
            mostMemory = max(mostMemory, memory)
        }
    }

    private struct Shared {
        var jobs: [(FrameLoop) -> Void] = []
        var isSeen = false, isOver = false
        var window = SIMD2(0, 0)
        var beat: DisplayClock.Beat?
        var inFlight = 0
        var gpuTimes: [Double] = []
        var measurements: Measurements?
        var failure: String?
    }

    let renderer: Renderer
    private let presenter: Presenter
    private let layer: CAMetalLayer
    private let lock = NSLock(), wake = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
    private var shared = Shared()

    // Only for the thread that draws.
    private(set) var stage: Stage?
    private(set) var profile = RenderProfile.interactive
    private(set) var curtain = Curtain()
    private var resolution: ResolutionControl, pacer = FramePacer(refresh: 1.0 / 60)
    private var picture: MTLTexture?
    private var lastBeat: Double?, lastSignal = 0.0
    private var onDark: [(FrameLoop) -> Void] = []
    private var captures: [(size: SIMD2<Int>?, then: (Result<CGImage, Error>) -> Void)] = []
    /// In a row, and in all.
    private(set) var failures = 0, allFailures = 0
    private var nextTry = 0.0
    /// The moment drawn last.
    private(set) var moment: Stage.Moment?
    /// For trials: draws also what nobody can see, and in which size if not in that of the window.
    var drawsUnseen = false, unseenSize: SIMD2<Int>?
    /// For trials: what the latest capture shows.
    private(set) var captured: Stage.Moment?
    /// For trials: as if the GPU had so much less time.
    var squeeze = 1.0 { didSet { resolution.budget = budget } }
    /// For trials: a fault to be found.
    var isDarkened = false

    /// Something that the user has to know. On the thread that draws.
    private let onTrouble: (String) -> Void

    /// Of the time between two frames, what the GPU may take. The rest is for other windows and for what comes unforeseen.
    private static let share = 0.88
    private static let mostInFlight = 2

    init(device: MTLDevice, layer: CAMetalLayer, onTrouble: @escaping (String) -> Void) throws {
        renderer = try Renderer(device: device)
        presenter = try renderer.presenter()
        self.layer = layer
        self.onTrouble = onTrouble
        resolution = ResolutionControl(budget: Self.share * FramePacer(refresh: 1.0 / 60).interval)
        layer.device = device
        layer.pixelFormat = Presenter.format
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        layer.isOpaque = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        let thread = Thread { [self] in
            // What fails here fails again with the first picture, and is told then.
            try? renderer.prepare(for: RenderProfile.Kind.allCases.map(RenderProfile.named))
            while autoreleasepool(invoking: { goOn() }) {}
            ended.signal()
        }
        thread.name = "morphogenesis.frames"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    // MARK: From any thread

    /// Does something before the next frame, on the thread that draws.
    func perform(_ job: @escaping (FrameLoop) -> Void) {
        lock.withLock { shared.jobs.append(job) }
        wake.signal()
    }

    /// The same, and waits for it. Not from the thread that draws.
    func ask<T>(_ job: @escaping (FrameLoop) -> T) -> T {
        let done = DispatchSemaphore(value: 0)
        var result: T?
        perform {
            result = job($0)
            done.signal()
        }
        done.wait()
        return result!
    }

    /// The next refresh of the display.
    func beat(_ beat: DisplayClock.Beat) {
        lock.withLock { shared.beat = beat }
        wake.signal()
    }

    /// Whether anything of the window can be seen, and its size in pixels.
    func windowChanged(isSeen: Bool, size: SIMD2<Int>) { lock.withLock { (shared.isSeen, shared.window) = (isSeen, size) } }

    var measurements: Measurements? {
        get { lock.withLock { shared.measurements } }
        set { lock.withLock { shared.measurements = newValue } }
    }

    /// Ends the thread, once the GPU has done with everything.
    func end() {
        lock.withLock { shared.isOver = true }
        wake.signal()
        ended.wait()
    }

    // MARK: On the thread that draws

    /// Shows a life, out of the dark.
    private func show(_ stage: Stage) {
        if let old = self.stage {
            old.runner.stop()
            // It takes a while to take apart so many limbs.
            DispatchQueue.global(qos: .utility).async { withExtendedLifetime(old) {} }
        }
        self.stage = stage
        stage.aspect = aspect
        resolution.reset()
        lastBeat = nil
        curtain = Curtain()
        curtain.open(over: 4, rehearsals: 6)
        // Whoever waited for the dark, in order to save and end, would wait for ever.
        let waiting = onDark
        onDark = []
        for then in waiting { then(self) }
    }

    /// Goes dark, and then does `then`. The life stands still in the dark until `show` or until it opens again.
    private func goDark(over seconds: Double, then: @escaping (FrameLoop) -> Void) {
        guard stage != nil, !curtain.isDark else { return then(self) }
        curtain.close(over: seconds)
        onDark.append(then)
    }

    private func change(to kind: RenderProfile.Kind) {
        guard kind != profile.kind else { return }
        profile = .named(kind)
        resolution.reset()
        pacer = FramePacer(refresh: pacer.refresh)
        resolution.budget = budget
    }

    /// The next frame as an image: as large as the window and just as there, or as it was drawn, before it was enlarged for the window.
    func capture(asWindow: Bool, then: @escaping (Result<CGImage, Error>) -> Void) {
        captures.append((asWindow ? windowSize : nil, then))
    }

    /// Of the picture as it is drawn now.
    var pictureSize: SIMD2<Int> { ResolutionControl.size(profile: profile, window: windowSize, scale: scale) }

    private var budget: Double { Self.share * pacer.interval * squeeze }
    private var scale: Double { profile.kind == .exhibition ? 1 : resolution.scale }
    /// In pixels.
    var windowSize: SIMD2<Int> {
        let (size, isSeen) = lock.withLock { (shared.window, shared.isSeen) }
        if !isSeen, drawsUnseen, let unseenSize { return unseenSize }
        return size.x > 0 && size.y > 0 ? size : SIMD2(1920, 1080)
    }
    private var aspect: Double { Double(windowSize.x) / Double(windowSize.y) }

    /// One beat. Returns whether there will be another.
    private func goOn() -> Bool {
        // Without a display the time is taken from the clock: seldom, as nothing is drawn, or as often as a display would.
        let isSilent = CACurrentMediaTime() - lastSignal > 0.1
        _ = wake.wait(timeout: .now() + (isSilent && drawsUnseen ? pacer.refresh : 0.1))
        let (jobs, beat, isSeen, isOver) = lock.withLock { () -> ([(FrameLoop) -> Void], DisplayClock.Beat?, Bool, Bool) in
            defer { (shared.jobs, shared.beat) = ([], nil) }
            return (shared.jobs, shared.beat, shared.isSeen, shared.isOver)
        }
        for job in jobs { job(self) }
        guard !isOver else {
            // Frames in flight use what is about to go.
            if let commands = renderer.queue.makeCommandBuffer() {
                commands.commit()
                commands.waitUntilCompleted()
            }
            return false
        }
        let now = CACurrentMediaTime()
        if let beat {
            lastSignal = now
            if abs(beat.refresh - pacer.refresh) > 1e-4 {
                pacer = FramePacer(refresh: beat.refresh)
                resolution.budget = budget
            }
        }
        // A display that sleeps says nothing, whatever the window believes.
        let hasDisplay = isSeen && (beat != nil || now - lastSignal < 0.1)
        guard beat != nil || !hasDisplay else { return true }
        if hasDisplay || drawsUnseen {
            draw(at: beat?.time ?? now, toWindow: hasDisplay)
        } else if now - (lastBeat ?? 0) > 0.09 {
            // Nobody sees it, but it lives. The scene is kept up, so that it is there at once when somebody looks again.
            let dt = lastBeat.map { now - $0 } ?? 0.1
            lastBeat = now
            _ = advance(by: dt, isDrawing: failures == 0 || now >= nextTry)
            lock.withLock { shared.measurements?.shown.pause() }
        }
        return true
    }

    /// What the stage and the curtain do in `dt` seconds. Returns the moment to draw, if the scene is there for it.
    private func advance(by dt: Double, isDrawing: Bool = true) -> Stage.Moment? {
        guard let stage else { return nil }
        let wasDark = curtain.isDark
        curtain.advance(by: dt)
        if curtain.isDark {
            let waiting = onDark
            onDark = []
            for then in waiting { then(self) }
            // The last picture is a black one, and then there is nothing to do.
            return wasDark ? nil : moment
        }
        stage.aspect = aspect
        let moment = stage.advance(by: dt)
        self.moment = moment
        // The life goes on even if its picture has failed.
        guard isDrawing else { return nil }
        do {
            for delta in stage.takeDue() { try renderer.apply(delta) }
        } catch {
            failed(error)
            return nil
        }
        if renderer.revision == nil {
            stage.startOver()
            return nil
        }
        return moment
    }

    /// The renderer needs the whole scene again. If that does not help it is tried ever more seldom, and the user is told once.
    private func failed(_ error: Error) {
        failures += 1
        allFailures += 1
        NSLog("Morphogenesis: the picture failed (%d): %@", failures, String(describing: error))
        nextTry = CACurrentMediaTime() + min(0.25 * pow(2, Double(failures - 1)), 30)
        stage?.startOver()
        if failures == 5 { onTrouble(String(describing: error)) }
    }

    private func draw(at time: Double, toWindow: Bool) {
        let elapsed = lastBeat.map { time - $0 } ?? pacer.interval
        guard elapsed > pacer.interval - 0.5 * pacer.refresh else { return }
        let (inFlight, gpuTimes, failure) = lock.withLock { () -> (Int, [Double], String?) in
            defer { (shared.gpuTimes, shared.failure) = ([], nil) }
            if shared.inFlight >= Self.mostInFlight { shared.measurements?.held += 1 }
            return (shared.inFlight, shared.gpuTimes, shared.failure)
        }
        if let failure {
            failed(RenderError.failed(failure))
        } else if !gpuTimes.isEmpty, renderer.revision != nil {
            failures = 0
        }
        for gpuTime in gpuTimes {
            // An exhibition has one size, whatever it costs.
            if profile.kind != .exhibition { resolution.add(gpuTime: gpuTime, dt: elapsed / Double(gpuTimes.count)) }
            pacer.add(gpuTime: gpuTime, dt: elapsed / Double(gpuTimes.count), canYield: profile.kind != .exhibition && !resolution.isAtLowest)
        }
        guard inFlight < Self.mostInFlight else { return }
        lastBeat = time
        let start = CACurrentMediaTime()
        guard let moment = advance(by: elapsed, isDrawing: failures == 0 || start >= nextTry) else { return }
        do {
            try draw(moment, showAt: time + pacer.interval, toWindow: toWindow, begunAt: start, beat: time)
        } catch {
            failed(error)
        }
    }

    private func draw(_ moment: Stage.Moment, showAt time: Double, toWindow: Bool, begunAt start: Double, beat: Double) throws {
        let size = pictureSize
        renderer.profile = profile
        (renderer.profile.width, renderer.profile.height) = (size.x, size.y)
        if picture?.width != size.x || picture?.height != size.y {
            picture = nil
            picture = try texture(Renderer.outputFormat, size, usage: [.renderTarget, .shaderRead])
        }
        guard let picture, let commands = renderer.queue.makeCommandBuffer() else { throw RenderError.outOfMemory("a frame") }
        try renderer.encode(pose: moment.pose, light: moment.light, simTime: moment.time, into: FrameTarget(commands: commands, texture: picture))
        // From here on it has to be committed.
        let light = isDarkened ? 0 : curtain.light, drawable = toWindow ? layer.nextDrawable() : nil
        let interval = pacer.interval, refresh = pacer.refresh
        if let drawable {
            presenter.encode(picture, to: drawable.texture, shade: light, into: commands)
            drawable.addPresentedHandler { [self] drawable in
                guard drawable.presentedTime > 0 else { return }
                lock.withLock { shared.measurements?.shown.add(at: drawable.presentedTime, meant: interval, refresh: refresh) }
            }
            // Even times of display make an even movement. Half a refresh before, so that it is not missed by a hair.
            commands.present(drawable, atTime: time - 0.5 * refresh)
        } else if drawsUnseen, let window = try? texture(Presenter.format, windowSize, usage: .renderTarget) {
            // The same work as for a window.
            presenter.encode(picture, to: window, shade: light, into: commands)
        }
        let captures = captures
        self.captures = []
        if !captures.isEmpty { captured = moment }
        for capture in captures { encode(capture.size, picture, light, into: commands, capture.then) }

        let step = profile.kind == .exhibition ? 0 : resolution.step
        lock.withLock { shared.inFlight += 1 }
        commands.addCompletedHandler { [self] commands in
            let gpuTime = commands.gpuEndTime - commands.gpuStartTime, failure = commands.error?.localizedDescription
            lock.withLock {
                shared.inFlight -= 1
                if let failure { shared.failure = failure } else { shared.gpuTimes.append(gpuTime) }
                shared.measurements?.gpu.append(gpuTime)
                if commands.gpuEndTime > time { shared.measurements?.late += 1 }
            }
        }
        commands.commit()
        let cpu = CACurrentMediaTime() - start, memory = renderer.device.currentAllocatedSize
        lock.withLock { shared.measurements?.add(begunAt: beat, meant: interval, refresh: refresh, cpu: cpu, step: step, size: size, memory: memory) }
    }

    private func texture(_ format: MTLPixelFormat, _ size: SIMD2<Int>, usage: MTLTextureUsage) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.x, height: size.y, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = usage
        guard let texture = renderer.device.makeTexture(descriptor: descriptor) else { throw RenderError.outOfMemory("a picture of \(size.x) × \(size.y)") }
        return texture
    }

    /// Copies the picture, or what the window shows of it, to where it can be read.
    private func encode(_ window: SIMD2<Int>?, _ picture: MTLTexture, _ light: Double, into commands: MTLCommandBuffer, _ then: @escaping (Result<CGImage, Error>) -> Void) {
        do {
            let size = window ?? SIMD2(picture.width, picture.height), source = window == nil ? picture : try texture(Presenter.format, size, usage: .renderTarget)
            if window != nil { presenter.encode(picture, to: source, shade: light, into: commands) }
            guard let buffer = renderer.device.makeBuffer(length: 4 * size.x * size.y, options: .storageModeShared), let blit = commands.makeBlitCommandEncoder() else {
                throw RenderError.outOfMemory("a capture")
            }
            blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: size.x, height: size.y, depth: 1),
                      to: buffer, destinationOffset: 0, destinationBytesPerRow: 4 * size.x, destinationBytesPerImage: 4 * size.x * size.y)
            blit.endEncoding()
            commands.addCompletedHandler { commands in
                then(Result {
                    if let error = commands.error { throw error }
                    return try PictureFile.image(pixels: Data(bytes: buffer.contents(), count: buffer.length), width: size.x, height: size.y)
                })
            }
        } catch {
            then(.failure(error))
        }
    }
}

/// What a session asks for, which comes from other threads.
extension FrameLoop: Theatre {
    func show(_ stage: Stage, byHand: Bool) {
        perform {
            $0.show(stage)
            guard byHand else { return }
            // The director makes the first picture.
            _ = stage.advance(by: 1e-3)
            stage.takeInHand()
        }
    }

    func darken(over seconds: Double, then: @escaping () -> Void) { perform { $0.goDark(over: seconds) { _ in then() } } }
    func lighten() { perform { $0.curtain.open(over: 1.5) } }
    func choose(_ quality: RenderProfile.Kind) { perform { $0.change(to: quality) } }
    func change(_ body: @escaping (Stage) -> Void) { perform { $0.stage.map(body) } }

    func presentation(then: @escaping (Data?, Data?) -> Void) {
        perform { loop in
            let saved = loop.stage?.saved(profile: loop.profile.kind)
            then(saved?.camera, saved?.render)
        }
    }
}
