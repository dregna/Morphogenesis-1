import AppKit
import MorphoCamera
import MorphoCore
import MorphoLive
import MorphoRender
import simd

/// The application trying itself, in a folder of its own: `--autotest` goes through everything that a user can do and sees
/// whether it did what it should, `--measure` only watches and takes the time. Both write a report and pictures, and end with
/// a status that is not zero if anything was wrong.
final class Trial {
    let options: LaunchOptions
    let session: Session, loop: FrameLoop, view: ArtView, bench: Bench, studio: Studio
    let command: (Command) -> Void
    let output: URL
    private var lines: [String] = [], faults = 0
    /// What could not be tried, though it was meant to be.
    var isIncomplete = false
    private var isAtItsEnd = false
    let lock = NSLock(), ended = DispatchSemaphore(value: 0)
    var words: [String] = []
    /// What it will answer when it is asked something. The first answer if there is nothing here.
    var answers: [Int] = []
    private var guardian: Any?

    init(options: LaunchOptions, session: Session, loop: FrameLoop, view: ArtView, bench: Bench, studio: Studio, command: @escaping (Command) -> Void) {
        (self.options, self.session, self.loop, self.view, self.bench, self.studio, self.command) = (options, session, loop, view, bench, studio, command)
        output = options.output ?? session.keeper.store.directory.deletingLastPathComponent()
        loop.perform { [options] in ($0.drawsUnseen, $0.unseenSize, $0.isDarkened) = (true, options.size, options.fault == .darkness) }
    }

    static func makeFolder() throws -> URL {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("Morphogenesis trial \(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        return place.appendingPathComponent("Lives", isDirectory: true)
    }

    func begin() {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if options.autotest != nil { shutOut() }
        // On a thread of its own, as somebody who sits in front of it.
        Thread { [self] in
            if waitForLife() {
                if options.autotest != nil { test() } else { measure() }
            }
            end()
        }.start()
    }

    /// Keeps the keys and the mouse of whoever uses the machine meanwhile from the window, so that what is found is of the trial alone. Its close button,
    /// Command-Q and the menu bar still work: with these the trial can be broken off.
    private func shutOut() {
        var isClosing = false
        guardian = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
                                                               .otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel, .magnify, .rotate, .swipe, .smartMagnify]) { [weak self] event in
            switch event.type {
            case .keyDown, .keyUp: return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "q" ? event : nil
            case .leftMouseDown:
                let button = self?.view.window?.standardWindowButton(.closeButton)
                isClosing = button.map { $0.window === event.window && $0.convert($0.bounds, to: nil).contains(event.locationInWindow) } ?? false
                return isClosing ? event : nil
            case .leftMouseDragged, .leftMouseUp: return isClosing || event.eventNumber == Self.ownNumber ? event : nil
            default: return nil
            }
        }
        say("Keys and the mouse are shut out of the window. Its close button or Command-Q breaks the trial off.")
    }

    /// What the user would have been told.
    func heard(_ title: String, _ text: String, _ then: @escaping (Int) -> Void) {
        then(lock.withLock {
            words.append("\(title): \(text)")
            return answers.isEmpty ? 0 : answers.removeFirst()
        })
    }

    /// The life is saved, and the application would be gone. If somebody else has ended it, the trial does not go on without it.
    func hasEnded() {
        guard !lock.withLock({ isAtItsEnd }) else {
            ended.signal()
            return
        }
        print("BROKEN OFF: it was told to quit.")
        fflush(stdout)
        loop.end()
        exit(3)
    }

    // MARK: Tools

    func say(_ line: String) {
        print(line)
        fflush(stdout)
        lines.append(line)
    }

    func check(_ what: String, _ isRight: Bool, _ details: String = "") {
        if !isRight { faults += 1 }
        say("\(isRight ? "ok    " : "FAILED") \(what)\(details.isEmpty ? "" : ": \(details)")")
    }

    func main<T>(_ body: () -> T) -> T { DispatchQueue.main.sync(execute: body) }

    func wait(_ seconds: Double, until isDone: () -> Bool) -> Bool {
        let end = Date() + seconds
        while !isDone() {
            guard Date() < end else { return false }
            usleep(20_000)
        }
        return true
    }

    func sleep(_ seconds: Double) { usleep(UInt32(seconds * 1e6)) }

    func takeWords() -> [String] { lock.withLock { defer { words = [] }; return words } }

    struct Sight { var pose: CameraPose, time: Double, tick: Int, rate: Double, isManual: Bool
        /// How far out in the picture the body reaches, 1 at its edge, and whether the director has the whole of it in mind.
        var reach: Double, isAtWhole: Bool
        /// How far from the middle of the picture that of the body is, 1 at the edge: without limit if it is behind the eye.
        var aside: Double
        /// Whether the body is still too small to fill the picture, where in it that lies, how far off the eye is, and how far for all of it.
        var isYoung: Bool, place: (low: SIMD2<Double>, high: SIMD2<Double>)?, distance: Double, wholeDistance: Double
    }

    var sight: Sight? {
        loop.ask { loop in
            guard let stage = loop.stage, let moment = loop.moment else { return nil }
            return Sight(pose: moment.pose, time: moment.time, tick: stage.runner.tick, rate: stage.temporal.rate, isManual: stage.isManual,
                         reach: stage.world.reach(in: moment.pose, aspect: stage.aspect), isAtWhole: stage.director.isShowingWhole,
                         aside: stage.world.middle(in: moment.pose, aspect: stage.aspect).map { max(abs($0.x), abs($0.y)) } ?? .infinity,
                         isYoung: stage.world.isYoung, place: stage.world.place(in: moment.pose, aspect: stage.aspect), distance: simd_distance(moment.pose.position, stage.world.center),
                         wholeDistance: stage.world.wholeDistance(from: moment.pose, aspect: stage.aspect))
        }
    }

    /// By which the events of the mouse are known that are its own.
    static let ownNumber = 0x6d6f

    func keyEvent(_ characters: String, code: UInt16 = 0, isDown: Bool = true) -> NSEvent? {
        NSEvent.keyEvent(with: isDown ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
    }

    func press(_ characters: String, code: UInt16 = 0, isDown: Bool = true) {
        main { if let window = view.window, let event = keyEvent(characters, code: code, isDown: isDown) { window.sendEvent(event) } }
    }

    private func drag(_ right: Double, _ down: Double) {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: .zero, mouseButton: .left) else { return }
        event.setDoubleValueField(.mouseEventDeltaX, value: right)
        event.setDoubleValueField(.mouseEventDeltaY, value: down)
        // To the view only, never to the system.
        main { if let event = NSEvent(cgEvent: event) { view.mouseDragged(with: event) } }
    }

    private func scroll(_ lines: Int32) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
        main { if let event = NSEvent(cgEvent: event) { view.scrollWheel(with: event) } }
    }

    func capture(_ name: String, asWindow: Bool = true) -> CGImage? {
        let done = DispatchSemaphore(value: 0)
        var result: Result<CGImage, Error>?
        loop.perform { $0.capture(asWindow: asWindow) { result = $0; done.signal() } }
        guard done.wait(timeout: .now() + 10) == .success, case .success(let image) = result else {
            check("picture \(name)", false, "none came: \(result.map { "\($0)" } ?? "in ten seconds")")
            return nil
        }
        do { try PictureFile.write(image, to: output.appendingPathComponent(name)) } catch { check("picture \(name)", false, "\(error)") }
        return image
    }

    /// The share of the picture that is not darkness, and how much the brightness varies, from a small copy.
    func light(in image: CGImage) -> (lit: Double, spread: Double) { light(in: image, low: .zero, high: SIMD2(1, 1)) }

    /// Of the part between these corners alone.
    private func light(in image: CGImage, low: SIMD2<Double>, high: SIMD2<Double>) -> (lit: Double, spread: Double) {
        let width = 320, height = 180
        var gray = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return (0, 0) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let values = gray.indices.filter {
            let place = (SIMD2(Double($0 % width), Double($0 / width)) + 0.5) / SIMD2(Double(width), Double(height))
            return place.x >= low.x && place.y >= low.y && place.x <= high.x && place.y <= high.y
        }.map { Double(gray[$0]) }
        guard !values.isEmpty else { return (0, 0) }
        let mean = values.reduce(0, +) / Double(values.count)
        return (Double(values.filter { $0 > 50 }.count) / Double(values.count), (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot())
    }

    func checkPicture(_ name: String) {
        guard let image = capture(name) else { return }
        let (lit, spread) = light(in: image)
        if let sight, sight.isYoung {
            // A young body is small in much darkness. But there it is, and it is what is lit.
            guard let place = sight.place else { return check("picture \(name)", false, "the young body is not in it") }
            let (own, contrast) = light(in: image, low: place.low, high: place.high)
            return check("picture \(name)", own > 0.02 && own >= lit && contrast > 8,
                         String(format: "%d × %d, a young body on %.0f%% of it, there %.1f%% lit, spread %.0f; %.2f%% in all", image.width, image.height,
                                100 * (place.high.x - place.low.x) * (place.high.y - place.low.y), own * 100, contrast, lit * 100))
        }
        check("picture \(name)", lit > 0.02 && spread > 8, String(format: "%d × %d, %.0f%% lit, spread %.0f", image.width, image.height, lit * 100, spread))
    }

    var gpuMemory: Int { loop.renderer.device.currentAllocatedSize }

    // MARK: Watching

    private func waitForLife() -> Bool {
        guard wait(90, until: { main { session.shown } != nil }) else {
            check("a life is shown", false, "not in 90 seconds. \(takeWords())")
            return false
        }
        let (waited, parts) = main { (session.shown!.timeIntervalSince(session.begun), session.arrivalTimes) }
        say(String(format: "a life after %.2f s of darkness (%@)", waited, parts.map { String(format: "%@ %.2f", $0.what, $0.seconds) }.joined(separator: ", ")))
        // The first start of a new build has its shaders made for this GPU, for half a minute or so.
        check("it comes out of the dark", wait(60) { loop.ask { $0.curtain.isOpen } })
        if options.fault == .standstill { loop.ask { $0.stage?.runner.stop() } }
        return true
    }

    func measured(for seconds: Double, _ meanwhile: (Int) -> Void = { _ in }) -> FrameLoop.Measurements {
        loop.measurements = .init()
        let every = options.every ?? .infinity, start = Date()
        var count = 0
        while Date().timeIntervalSince(start) < seconds {
            sleep(min(0.25, max(seconds - Date().timeIntervalSince(start), 0.001)))
            if Date().timeIntervalSince(start) > Double(count + 1) * every {
                count += 1
                meanwhile(count)
            }
        }
        defer { loop.measurements = nil }
        return loop.measurements!
    }

    private func report(_ found: FrameLoop.Measurements) {
        say(found.shown.intervals.isEmpty ? "on display: nothing, as there was no display to be seen on" : "on display: \(found.shown.summary.text)")
        say("frames begun: \(found.begun.summary.text); \(found.held) refreshes on which the GPU was behind, \(found.late) frames not ready in time")
        say("GPU: \(FrameLog.Summary(of: found.gpu).text)")
        say("processor, for a frame: \(FrameLog.Summary(of: found.cpu).text)")
        let steps = Dictionary(grouping: found.steps) { $0 }.sorted { $0.key < $1.key }.map { String(format: "%.0f%% of the size %.0f%%", pow(0.95, Double($0.key)) * 100, 100 * Double($0.value.count) / Double(max(found.steps.count, 1))) }
        let window = loop.ask { $0.windowSize }, saving = loop.ask { loop -> Double in
            let start = Date()
            _ = loop.stage?.saved(profile: .interactive)
            return Date().timeIntervalSince(start)
        }
        say(String(format: "window: %d × %d; what the camera knows is taken down in %.2f ms", window.x, window.y, saving * 1e3))
        say("size: \(steps.joined(separator: ", ")); \(max(found.sizes.count - 1, 0)) changes, of \(found.sizes.first.map { "\($0.x) × \($0.y)" } ?? "none") at first")
        say(String(format: "memory: %.0f MB on the GPU at most, %.0f MB of the process", Double(found.mostMemory) / 1_048_576, Double(FrameLoop.footprint) / 1_048_576))
        if let costs = main({ session.runner })?.costs {
            say(String(format: "organism: %.2f ms a step of %d, update %.2f ms each of %d, longest with its steps %.1f ms, look %.1f ms, world %.1f ms each of %d, freeze %.1f ms each of %d",
                       costs.steps * 1e3 / Double(max(costs.stepCount, 1)), costs.stepCount, costs.updates * 1e3 / Double(max(costs.updateCount, 1)), costs.updateCount, costs.longestUpdate * 1e3,
                       costs.looks * 1e3 / Double(max(costs.lookCount, 1)), costs.worlds * 1e3 / Double(max(costs.lookCount, 1)), costs.lookCount, costs.freezes * 1e3 / Double(max(costs.freezeCount, 1)), costs.freezeCount))
        }
    }

    private func measure() {
        let before = sight
        if options.every != nil { _ = capture("000.jpg") }
        let found = measured(for: options.measure ?? 1) { index in
            _ = self.capture(String(format: "%03d.jpg", index))
        }
        report(found)
        // The last pictures are of a life at rest, so that others can be made of the same moment.
        press(" ")
        sleep(8)
        _ = capture("last.png")
        _ = capture("last picture.png", asWindow: false)
        if let seen = loop.ask({ $0.captured }) {
            let eye = seen.pose.position, target = eye + seen.pose.focusDistance * seen.pose.forward
            say(String(format: "last picture: --pose %.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.4f --light %.5f,%.5f,%.5f, at %.2f s", eye.x, eye.y, eye.z, target.x, target.y, target.z, seen.pose.fovY * 180 / .pi,
                       seen.light.x, seen.light.y, seen.light.z, seen.time))
        }
        if let before, let after = sight { say(String(format: "the life went on by %.1f simulated seconds, to %.1f", after.time - before.time, after.time)) }
        check("nothing went wrong", takeWords().isEmpty && loop.ask { $0.allFailures } == 0)
    }

    // MARK: Trying

    private func test() {
        let start = Date(), wasBornHere = options.load == nil
        checkPicture("observer.png")
        testObserver()
        testPause()
        testManual()
        testSize()
        testQuality()
        testTime()
        testInstruments(wasBornHere: wasBornHere)
        testPicture()
        testFilms()
        testTroubleBeforeLeaving()
        testSaving(wasBornHere: wasBornHere)
        testNewLife()
        testFullScreen()
        let rest = (options.autotest ?? 0) - Date().timeIntervalSince(start)
        if rest > 0 { report(measured(for: rest)) }
        checkPicture("last.png")
        let words = takeWords()
        check("nothing else was said", words.isEmpty, words.joined(separator: " / "))
        check("no frame failed", loop.ask { $0.allFailures } == 0)
    }

    private func testObserver() {
        let before = sight!, found = measured(for: 3), after = sight!
        check("frames come", found.begun.intervals.count > 30, "\(found.begun.intervals.count) in 3 s")
        check("the camera moves by itself", simd_distance(before.pose.position, after.pose.position) > 1e-3 * before.pose.focusDistance && !after.isManual)
        check("the organism lives", after.tick > before.tick && after.time > before.time, "\(after.tick - before.tick) steps, rate \(String(format: "%.2f", after.rate))")
    }

    private func testPause() {
        press(" ")
        sleep(2.5)
        let before = sight!
        sleep(1)
        let after = sight!
        check("SPACE holds the life", before.time == after.time && before.tick == after.tick)
        check("and not the camera", before.pose.position != after.pose.position)
        // As it comes from the keyboard: through the menu bar.
        main {
            guard let menu = NSApp.mainMenu, let window = view.window else { return }
            view.window?.delegate?.windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
            let isTaken = menu.performKeyEquivalent(with: event)
            view.window?.delegate?.windowDidResignKey?(Notification(name: NSWindow.didResignKeyNotification, object: window))
            check("the menu bar knows the key", isTaken && !menu.performKeyEquivalent(with: event), "and leaves it to a panel that is open")
        }
        check("and lets it go on", wait(3) { sight!.tick > after.tick })
    }

    private func testManual() {
        press("m")
        sleep(1)
        let before = sight!
        check("M gives the camera to the user", before.isManual && main { session.isManual })
        for _ in 0..<20 {
            drag(20, 0)
            sleep(0.03)
        }
        sleep(1.5)
        let turned = sight!, angle = acos(min(simd_dot(before.pose.forward, turned.pose.forward), 1))
        check("dragging goes around", angle > 0.1, String(format: "by %.2f", angle))
        press("", code: 126)
        sleep(1)
        press("", code: 126, isDown: false)
        let flown = sight!
        check("arrow keys fly", simd_dot(flown.pose.position - turned.pose.position, turned.pose.forward) > 0.01 * turned.pose.focusDistance)
        // The hand has only gone around it and flown a second ahead. It turns around the skin in the middle, not around the middle of the body,
        // so that this swings by up to a quarter of the way to the edge. Twice that still leaves half of the way.
        check("and the body stays well in the picture", flown.aside < 0.5, String(format: "its middle %.2f of the way to the edge, %.2f before", flown.aside, before.aside))
        checkPicture("manual.png")
        for _ in 0..<8 { scroll(5) }
        let isNear = wait(10) { sight!.pose.focusDistance < 0.5 * before.pose.focusDistance }, reach = sight!.pose.focusDistance
        check("scrolling goes nearer", isNear, String(format: "from %.0f to %.0f", before.pose.focusDistance, reach))
        press("w")
        if sight!.isYoung {
            // It may have been seen from further off already. So what counts is not that it goes back, but that it comes to where all of
            // it fills the picture, and a little beyond for what grows meanwhile.
            let isThere = wait(20) { let now = sight!; return now.reach < 1 && (0.95...1.5).contains(now.distance / now.wholeDistance) }, now = sight!
            check("W shows the whole body", isThere, String(format: "a young one, from %.0f, where %.0f shows all of it", now.distance, now.wholeDistance))
        } else {
            check("W shows the whole body", wait(20) { sight!.pose.focusDistance > 1.8 * reach }, String(format: "from %.0f to %.0f", reach, sight!.pose.focusDistance))
        }
        sleep(8)
        let whole = sight!.reach
        check("all of it", whole < 1 && whole > 0.5, String(format: "it reaches %.2f of the way to the edge", whole))
        checkPicture("whole.png")
        press("a")
        let back = sight!
        sleep(0.2)
        let next = sight!
        check("A gives the camera back without a jump", !next.isManual && simd_distance(back.pose.position, next.pose.position) < 0.1 * back.pose.focusDistance)
        press("w")
        // It takes its time, and a way that is worth looking at.
        let start = Date(), isThere = wait(150) { sight!.isAtWhole }, seconds = Date().timeIntervalSince(start)
        // Its gaze comes to rest.
        sleep(4)
        let all = sight!
        check("W shows all of it by itself, too", isThere && all.isAtWhole && all.reach < 0.95 && all.reach > 0.4, String(format: "after %.0f s, %.2f of the way to the edge", seconds, all.reach))
        checkPicture("whole by itself.png")
    }

    /// Too much to do makes the picture somewhat less sharp, and nobody should see when.
    private func testSize() {
        press("2")
        press("m")
        press(" ")
        sleep(4)
        func size() -> SIMD2<Int> { loop.ask { $0.pictureSize } }
        let full = size(), still = [capture("size 1.png"), capture("size 1 again.png")]
        loop.measurements = .init()
        loop.perform { $0.squeeze = 0.01 }
        let isSmaller = wait(5) { size() != full }, smaller = size()
        loop.perform { $0.squeeze = 1 }
        let after = capture("size 2.png")
        check("too much to do makes the picture smaller", isSmaller, "\(full.x) × \(full.y), then \(smaller.x) × \(smaller.y)")
        check("and it comes back", wait(12) { size() == full })
        let found = loop.measurements!
        loop.measurements = nil
        say("       frames meanwhile: \(found.begun.summary.text); processor \(FrameLog.Summary(of: found.cpu).text)")
        if let first = still[0], let second = still[1], let after {
            let (noise, change) = (difference(first, second), difference(first, after))
            check("which is hardly seen", change < 3, String(format: "%.2f of 255 on average, and %.2f from one frame to the next", change, noise))
        }
        press(" ")
        press("a")
    }

    func difference(_ first: CGImage, _ second: CGImage) -> Double {
        guard let a = first.dataProvider?.data as Data?, let b = second.dataProvider?.data as Data?, a.count == b.count, !a.isEmpty else { return .infinity }
        var sum = 0
        a.withUnsafeBytes { a in b.withUnsafeBytes { b in for i in 0..<a.count { sum += abs(Int(a[i]) - Int(b[i])) } } }
        return Double(sum) / Double(a.count)
    }

    private func testQuality() {
        press("2")
        sleep(1)
        let before = gpuMemory
        loop.measurements = .init()
        for (key, kind) in [("1", RenderProfile.Kind.development), ("3", .exhibition), ("2", .interactive)] {
            press(key)
            check("key \(key) chooses \(kind.rawValue)", wait(3) { loop.ask { $0.profile.kind } == kind })
            sleep(1.5)
            let size = loop.ask { $0.pictureSize }
            say("       \(size.x) × \(size.y), \(gpuMemory >> 20) MB on the GPU")
            checkPicture("\(kind.rawValue).png")
        }
        if let found = loop.measurements {
            say("       frames meanwhile: \(found.begun.summary.text); processor \(FrameLog.Summary(of: found.cpu).text)")
            check("without a stop", found.begun.summary.worst < 200)
        }
        loop.measurements = nil
        check("the memory comes back", Double(gpuMemory) < 1.25 * Double(before) + 64e6, "\(before >> 20) MB before, \(gpuMemory >> 20) after")
    }

    private func testTime() {
        let start = main { session.timeMode }
        main { command(.realTime) }
        check("real time is the same for all views", wait(25) { abs(sight!.rate - 1) < 0.03 })
        let before = sight!, clock = Date()
        sleep(4)
        let passed = (sight!.time - before.time) / Date().timeIntervalSince(clock)
        check("and as fast as the clock on the wall", abs(passed - 1) < 0.1, String(format: "%.3f", passed))
        main { command(start == .cinematic ? .cinematic : .realTime) }
    }

    private func testSaving(wasBornHere: Bool) {
        let store = session.keeper.store
        func saves() -> [SaveStore.Entry] { (try? store.entries([.manual])) ?? [] }
        let known = Set(saves().map(\.name)), runner = main { session.runner! }
        press("s")
        guard wait(15, until: { saves().count == known.count + 1 }), let saved = saves().first(where: { !known.contains($0.name) }) else {
            return check("S saves", false, takeWords().joined(separator: " / "))
        }
        if options.fault == .damage { damage(saved.url) }
        guard let file = try? SaveStore.load(saved.url) else {
            check("what was saved can be loaded", false)
            return
        }
        check("S saves", file.life == runner.life && file.camera != nil && file.render != nil, saved.name)
        if wasBornHere {
            let twin = Organism(seed: file.organism.config.seed, config: file.organism.config)
            twin.advance(ticks: file.organism.tick)
            check("the organism is what its seed and its age say", twin.stateDigest() == file.organism.stateDigest(), "seed \(twin.config.seed), \(twin.tick) steps")
        }

        // Another place in the same life, and back, while it is being filmed.
        let recording = beginRecording()
        main { session.go(to: saved.url) }
        check("the saved life takes the place of the present one", wait(30) { main { session.runner !== runner && !session.isChanging } })
        check("which was kept", saves().count == known.count + 2)
        check("and is shown", wait(15) { loop.ask { $0.curtain.isOpen } })
        if recording { checkEndedFilm("a recording ends before the life changes") }
        let present = main { session.runner! }
        check("from where it was", present.life == file.life && present.tick >= file.organism.tick && present.tick < runner.tick + 400, "\(file.organism.tick) and on to \(present.tick)")
        checkPicture("loaded.png")

        // What cannot be loaded changes nothing.
        let bad = output.appendingPathComponent("damaged.\(SaveStore.fileExtension)")
        try? FileManager.default.removeItem(at: bad)
        try? FileManager.default.copyItem(at: saved.url, to: bad)
        damage(bad)
        _ = takeWords()
        main { session.go(to: bad) }
        var said: [String] = []
        check("a damaged life is refused, and it is said", wait(15) { said += takeWords(); return !said.isEmpty }, said.joined())
        let tick = present.tick
        check("and the present one goes on", main { session.runner === present && !session.isChanging } && wait(5) { present.tick > tick })
        try? FileManager.default.removeItem(at: bad)

        // Out and in again.
        let away = output.appendingPathComponent("exported.\(SaveStore.fileExtension)"), before = saves().count
        var isOut: Bool?
        main { session.export(to: away) { isOut = $0 } }
        check("a life can be exported", wait(15) { main { isOut != nil } } && isOut == true && (try? SaveStore.load(away))?.life == present.life)
        var copy: Result<URL, SaveError>?
        session.keeper.import(away) { found in DispatchQueue.main.async { copy = found } }
        check("and imported", wait(15) { main { copy != nil } } && saves().count == before + 1)
        try? FileManager.default.removeItem(at: away)
    }

    private func damage(_ url: URL) {
        guard var data = try? Data(contentsOf: url), data.count > 100 else { return }
        data[data.count / 2] ^= 0x10
        try? data.write(to: url)
    }

    private func testFullScreen() {
        guard !options.isWindowed else { return say("       full screen: not tried in a window") }
        func isFull() -> Bool { main { view.window?.styleMask.contains(.fullScreen) == true } }
        guard main({ view.window?.occlusionState.contains(.visible) == true }) else {
            isIncomplete = true
            return say("MISSED full screen: no window can be seen")
        }
        check("it fills the screen", wait(5, until: isFull))
        checkPicture("full.png")
        press("f")
        check("F leaves the full screen", wait(5) { !isFull() })
        sleep(1)
        press("f")
        check("F goes back to it", wait(5, until: isFull))
        sleep(1)
    }

    // MARK: The end

    private func end() {
        let isFilming = options.autotest != nil && options.fault == nil && beginFilm(), runner = main { session.runner }, tick = runner?.tick ?? 0
        lock.withLock { isAtItsEnd = true }
        main { AppDelegate.quit() }
        check("it ends", ended.wait(timeout: .now() + 30) == .success)
        if isFilming { checkEndedFilm("a film that is being made ends before that") }
        if let runner {
            // As at the next start.
            let next = LifeKeeper(store: SaveStore(directory: session.keeper.store.directory), settings: session.keeper.settings), opened = DispatchSemaphore(value: 0)
            var found: Opening?
            next.open {
                found = try? $0.get()
                opened.signal()
            }
            opened.wait()
            if case .goOn(let recovery, _) = found {
                check("the next start goes on from here", recovery.file.life == runner.life && recovery.file.organism.tick >= tick, "\(recovery.file.organism.tick) steps")
            } else {
                check("the next start goes on from here", false, "\(String(describing: found))")
            }
            next.close()
        }
        say(faults > 0 ? "\(faults) FAILED." : isIncomplete ? "INCOMPLETE: what was tried is well, but not all could be." : "All is well.")
        try? (lines.joined(separator: "\n") + "\n").write(to: output.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print("report and pictures: \(output.path)")
        loop.end()
        // 2 is for arguments that make no sense.
        exit(faults > 0 ? 1 : isIncomplete ? 3 : 0)
    }
}
