import AppKit
import AVFoundation
import MorphoCamera
import MorphoCore
import MorphoLive
import MorphoRender

/// What the trial does with the panel, Research, pictures, films and a new life.
extension Trial {
    /// For the picture, wherever the keyboard was.
    private func pressAtPicture(_ key: String) {
        main { _ = view.window?.makeFirstResponder(view) }
        press(key)
    }

    /// The organism as it is now, by way of what would be saved, so that it can be counted by somebody else.
    private func copy() -> Organism? {
        let done = DispatchSemaphore(value: 0)
        var found: SaveFile?
        guard let runner = main({ session.runner }) else { return nil }
        session.keeper.copy(runner, camera: nil, render: nil) { found = try? $0.get(); done.signal() }
        done.wait()
        return found?.organism
    }

    private func settle() {
        main { bench.refresh() }
        sleep(0.6)
        main { bench.layoutSubtreeIfNeeded() }
    }

    /// The window as somebody would see it: the picture, and before it what the instruments draw.
    @discardableResult
    private func photographWindow(_ name: String) -> CGImage? {
        guard let picture = capture(name) else { return nil }
        let image = main { () -> CGImage? in
            guard let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            let scale = CGFloat(picture.width) / bench.bounds.width
            for plate in [bench.panel, bench.research].compactMap({ $0 as NSView? }) where !plate.isHidden {
                guard let bitmap = plate.bitmapImageRepForCachingDisplay(in: plate.bounds) else { continue }
                plate.cacheDisplay(in: plate.bounds, to: bitmap)
                guard let drawn = bitmap.cgImage else { continue }
                context.draw(drawn, in: CGRect(x: plate.frame.minX * scale, y: plate.frame.minY * scale, width: plate.frame.width * scale, height: plate.frame.height * scale))
            }
            return context.makeImage()
        }
        do {
            guard let image else { throw RenderError.outOfMemory("a picture of the window") }
            try PictureFile.write(image, to: output.appendingPathComponent(name))
            return image
        } catch { check("picture \(name)", false, "\(error)") }
        return nil
    }

    /// All words of all instruments that have less room than they need.
    private var clipped: [String] {
        main {
            bench.layoutSubtreeIfNeeded()
            return [bench.panel, bench.research].compactMap { $0 as NSView? }.flatMap(\.pieces).flatMap(\.clipped)
        }
    }

    private func dial(_ id: String, _ body: @escaping (DialView) -> Void) { main { bench.panel?.dialView(id).map(body) } }

    /// Turns a dial as the keyboard does.
    private func turn(_ id: String, _ code: UInt16, times: Int = 1) {
        dial(id) { [self] in _ = view.window?.makeFirstResponder($0) }
        for _ in 0..<times { press("", code: code) }
    }

    /// Seconds of the processor that this process has used so far, on all threads.
    private var processorTime: Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    // MARK: The panel and Research

    func testInstruments(wasBornHere: Bool) {
        func shown() -> (panel: Bool, research: Bool) { main { (bench.panel != nil, bench.research != nil) } }
        // As after a start with nothing asked for: Research is put away by its own key, or H would bring it back instead of the panel.
        if shown().research { pressAtPicture("r") }
        if shown().panel { pressAtPicture("h") }
        check("nothing is before the picture", shown() == (false, false) && main { bench.subviews.count } == 1)
        let (room, taken) = main { (view.window.map { $0.contentRect(forFrameRect: $0.frame).size } ?? .zero, bench.frame.size) }
        check("and it has all of the window", room == taken, "\(Int(taken.width)) × \(Int(taken.height)) of \(Int(room.width)) × \(Int(room.height))")
        cost("without instruments")
        main { (bench.isLate, bench.isCramped) = (options.fault == .numbers, options.fault == .clipped) }
        pressAtPicture("h")
        check("H brings the panel", shown() == (true, false))
        pressAtPicture("r")
        check("R brings Research", shown() == (true, true))
        cost("with both")
        main { bench.panel?.isStuck = options.fault == .stuck }

        // The keyboard finds its way.
        main { _ = view.window?.makeFirstResponder(view); view.window?.recalculateKeyViewLoop() }
        press("\t", code: 48)
        check("Tab goes to the instruments", main { (view.window?.firstResponder as? NSView).map { $0 !== view && $0.isDescendant(of: bench) } ?? false }, main { "\(type(of: view.window?.firstResponder as Any))" })
        press("\u{1b}", code: 53)
        check("and Esc back", main { view.window?.firstResponder === view })
        check("both keys are lit", main { bench.panel?.button(.research)?.isOn == true })
        testKeyboard()
        testNumbers()
        testDials()
        testPalettes()
        for part in [nil, "Life"] as [String?] {
            main { bench.panel?.open(part) }
            settle()
            let words = clipped
            check("all words have room", words.isEmpty, words.prefix(6).joined(separator: ", "))
        }
        testTrace()
        if wasBornHere, let organism = copy() {
            let twin = Organism(seed: organism.config.seed, config: organism.config)
            twin.advance(ticks: organism.tick)
            check("the organism has not noticed any of it", twin.stateDigest() == organism.stateDigest(), "\(organism.tick) steps")
        }
        pressAtPicture("h")
        check("H hides all of it", shown() == (false, false))
        pressAtPicture("h")
        check("and brings the same back", shown() == (true, true))
        pressAtPicture("r")
        pressAtPicture("h")
        check("and nothing stays", main { bench.subviews.count } == 1)
    }

    private func cost(_ words: String) {
        sleep(1)
        let before = processorTime, start = Date(), found = measured(for: 5)
        say(String(format: "       %@: frames %@; GPU %@; processor for a frame %@; all threads %.0f%% of one", words, found.begun.summary.text, FrameLog.Summary(of: found.gpu).text, FrameLog.Summary(of: found.cpu).text,
                   100 * (processorTime - before) / Date().timeIntervalSince(start)))
    }

    /// A key as it comes from the keyboard: the menu bar has the first choice, and what has the focus gets what it leaves.
    private func strike(_ characters: String, code: UInt16) {
        main {
            guard let menu = NSApp.mainMenu, let window = view.window, let event = keyEvent(characters, code: code) else { return }
            window.delegate?.windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
            if !menu.performKeyEquivalent(with: event) { window.sendEvent(event) }
            window.delegate?.windowDidResignKey?(Notification(name: NSWindow.didResignKeyNotification, object: window))
        }
    }

    /// The mouse goes down and up again at this place of a view, so many hundredths of the way across it.
    private func click(_ view: NSView, across share: CGFloat = 0.5, down: CGFloat = 0.5) {
        main {
            view.scrollToVisible(view.bounds)
            view.window?.contentView?.layoutSubtreeIfNeeded()
            let place = view.convert(NSPoint(x: view.bounds.width * share, y: view.bounds.height * (view.isFlipped ? down : 1 - down)), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                   eventNumber: Self.ownNumber, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
            }
            // A button that is pressed waits for the end of it.
            if let end = event(.leftMouseUp) { view.window?.postEvent(end, atStart: true) }
            if let start = event(.leftMouseDown) { view.window?.sendEvent(start) }
        }
        sleep(0.1)
    }

    /// Every palette can be chosen, and the picture goes over to it.
    private func testPalettes() {
        let former = main { session.keeper.settings.value.palette }
        main { bench.panel?.open("Palette") }
        settle()
        for palette in Palette.allCases {
            guard let button = main({ bench.panel?.choice(palette.title) }) else { return check("there is a button for \(palette.title)", false) }
            click(button)
            sleep(3)
            let (chosen, shown) = (main { session.keeper.settings.value.presentation }, loop.ask { $0.fader.look })
            check("\(palette.title) is chosen by a click and reached", main { session.keeper.settings.value.palette == palette && button.isOn } && shown == chosen)
            photographWindow("palette \(palette.rawValue).png")
        }
        main { session.choose(former); bench.panel?.refresh() }
    }

    /// SPACE holds the life and lets it go on, whatever was used last, unless the keyboard has gone to a button.
    private func testKeyboard() {
        func checkSpace(_ what: String, _ isWell: Bool, _ alsoThen: () -> Bool = { true }) {
            let focus = main { view.window?.firstResponder.map { "\(type(of: $0)) \(($0 as? QuietButton)?.title ?? "")" } ?? "nobody" }
            strike(" ", code: 49)
            let (holds, goesOnThen) = (main { session.isPaused }, alsoThen())
            strike(" ", code: 49)
            let (goesOn, isStillWell) = (main { !session.isPaused }, alsoThen())
            check(what, isWell && holds && goesOnThen && goesOn && isStillWell, "came about \(isWell), holds \(holds), \(goesOnThen), goes on \(goesOn), \(isStillWell); the keyboard was with \(focus)")
            main { session.pause(false) }
        }
        main { bench.panel?.open("Life") }
        settle()
        guard let dial = main({ bench.panel?.dialView("lifeSpeed") }), let record = main({ bench.panel?.button(.record) }), let cinematic = main({ bench.panel?.button(.cinematic) }) else { return check("the panel has its parts", false) }
        click(dial, across: 0.9, down: 0.75)
        checkSpace("SPACE holds the life after a dial was turned", main { dial.value > 2 && view.window?.firstResponder === dial })
        turn("lifeSpeed", 51)
        main { bench.research?.chooseEvent(0) }
        checkSpace("and after a line of a list was chosen", main { view.window?.firstResponder is NSTableView })
        main { command(.realTime) }
        main { _ = view.window?.makeFirstResponder(record) }
        click(cinematic)
        checkSpace("and after a button was clicked", main { session.timeMode == .cinematic })
        main {
            command(.realTime)
            // All of it, for a field that is hidden loses the keyboard.
            bench.panel?.open(nil)
            _ = bench.panel.map { view.window?.makeFirstResponder($0.seedField) }
        }
        settle()
        for digit in ["4", "2"] { press(digit) }
        let hasTyped = main { bench.panel?.seedField.currentEditor()?.string == "42" }
        click(cinematic)
        checkSpace("and after a seed was typed and then a button clicked", hasTyped && main { session.timeMode == .cinematic }) { main { bench.panel?.wantedSeed == 42 } }
        main { bench.panel?.typeSeed(""); bench.panel?.open("Life") }
        settle()
        main { command(.realTime); _ = view.window?.makeFirstResponder(cinematic) }
        strike(" ", code: 49)
        check("but it presses the button that Tab has gone to", main { session.timeMode == .cinematic && !session.isPaused && view.window?.firstResponder === cinematic })
        main { command(.cinematic); session.pause(false); bench.panel?.open("Pictures and Films") }
        settle()
        click(record)
        checkSpace("a recording that was begun with the mouse goes on over SPACE", wait(10) { main { studio.isRecording } }) { main { studio.isRecording } }
        main { if studio.isRecording { command(.record) } }
        _ = wait(15) { main { studio.isIdle } }
        main { _ = view.window?.makeFirstResponder(record) }
        strike(" ", code: 49)
        let begins = wait(10) { main { studio.isRecording } }
        sleep(0.5)
        strike(" ", code: 49)
        check("and with the keyboard the same button begins and ends it", begins && wait(15) { main { studio.isIdle } } && main { view.window?.firstResponder === record && studio.latestFilm != nil })
        main { if studio.isRecording { command(.record) } }
        _ = wait(15) { main { studio.isIdle } }

        // As the system hands them over when somebody else uses the machine meanwhile.
        main {
            _ = view.window?.makeFirstResponder(view)
            if let key = keyEvent("m") { NSApp.postEvent(key, atStart: false) }
        }
        sleep(0.5)
        check("keys of the user do not disturb the trial", main { !session.isManual })
        main { if session.isManual { command(.autonomous) } }
        let probe = main { () -> Listener in
            let probe = Listener()
            view.addSubview(probe)
            _ = view.window?.makeFirstResponder(probe)
            if let shift = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .shift, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                                            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56) { NSApp.postEvent(shift, atStart: false) }
            return probe
        }
        sleep(0.5)
        check("nor do Shift and the like", main { probe.heard == 0 })
        main {
            _ = view.window?.makeFirstResponder(view)
            probe.removeFromSuperview()
        }
    }

    private func testNumbers() {
        // The life goes on for a while, and then rests, so that both are of the same moment.
        sleep(2)
        pressAtPicture(" ")
        sleep(2.5)
        settle()
        guard let text = main({ bench.research?.text }), let organism = copy() else { return check("Research tells something", false) }
        func number(_ name: String) -> Int? { text.value(name).flatMap { Int($0.filter { ("0"..."9").contains($0) }) } }
        let living = organism.branches.filter(\.isLiving)
        let right: [(String, Int)] = [
            ("Seed", Int(clamping: organism.config.seed)), ("Living", living.count), ("Growing tips", organism.branches.filter(\.isGrowing).count),
            ("Branches ever", organism.stats.historical), ("Webs", organism.stats.membranes), ("Fans", organism.stats.fans), ("Mutations", organism.stats.mutations), ("Deaths", organism.stats.deaths),
        ]
        let wrong = right.filter { number($0.0) != $0.1 }.map { "\($0.0) is \($0.1), not \(text.value($0.0) ?? "told")" }
        let age = ResearchText.duration(Double(organism.tick) * organism.config.timeStep)
        check("Research tells the truth", wrong.isEmpty && text.value("Simulated age") == age, wrong.isEmpty ? "\(living.count) living at \(text.value("Simulated age") ?? "no age"), it is \(age)" : wrong.joined(separator: "; "))
        let size = loop.ask { $0.pictureSize }
        check("of the picture as well", text.value("Drawn at")?.hasPrefix("\(size.x) × \(size.y)") == true && (number("Draw calls") ?? 0) > 0 && text.value("Frame rate")?.contains("per second") == true,
              ["Drawn at", "Frame rate", "Drawing, GPU", "Draw calls", "In use on it by this", "Free on it"].map { "\($0): \(text.value($0) ?? "-")" }.joined(separator: "; "))
    }

    private func brightness(_ name: String) -> Double {
        guard let image = capture(name) else { return 0 }
        var gray = [UInt8](repeating: 0, count: 64 * 36)
        CGContext(data: &gray, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 36))
        return gray.reduce(0) { $0 + Double($1) } / Double(gray.count)
    }

    /// The life rests already.
    private func testDials() {
        func light() -> SIMD3<Double> { loop.ask { $0.moment?.light ?? .zero } }
        func angle(_ first: SIMD3<Double>, _ second: SIMD3<Double>) -> Double { 2 * asin(min(simd_distance(first, second) / 2, 1)) }
        press("m")
        sleep(4)
        // The light still leans toward where the camera has come to, for up to a minute, which changes the brightness by itself.
        let first = light(), rests = wait(90) {
            let before = light()
            sleep(1)
            return angle(before, light()) < 1e-3
        }
        say(String(format: "       the light %@, %.2f further", rests ? "has come to rest" : "is still on its way", angle(first, light())))
        let config = copy()?.config
        let usual = brightness("dial usual.png")
        turn("exposure", 119)
        sleep(1.5)
        let bright = brightness("dial bright.png")
        check("a dial changes the picture", bright > 1.3 * usual, String(format: "from %.1f to %.1f", usual, bright))
        let plan = main { session.keeper.settings.value.film }, promised = main { bench.panel?.promised } ?? ""
        check("the size of a film is told before", promised.hasPrefix("\(plan.seconds) s of ") && promised.contains("MB"), promised)
        for (part, share) in [("Life", 0.0), ("Pictures and Films", 0.4), ("The Next Life", 1.0)] {
            main { bench.panel?.open(part); bench.layoutSubtreeIfNeeded(); bench.panel?.scroll(to: share); bench.research?.scroll(to: share) }
            settle()
            photographWindow("instruments bright, \(part).png")
        }
        turn("exposure", 115)
        sleep(1.5)
        main { bench.panel?.open(nil); bench.layoutSubtreeIfNeeded(); bench.panel?.scroll(to: 0.6); bench.research?.scroll(to: 0) }
        settle()
        photographWindow("instruments dark.png")
        turn("exposure", 51)
        sleep(1.5)
        let back = brightness("dial back.png")
        check("and Delete brings it back", abs(back - usual) < 0.03 * usual + 0.5 && main { session.keeper.settings.value.look.isEmpty }, String(format: "%.1f, it was %.1f", back, usual))

        turn("growth", 119)
        check("what a life is born with waits for the next", main { session.keeper.settings.value.nextLife["growth"] == 0.24 } && config != nil && copy()?.config == config)
        turn("growth", 51)
        press("a")
        pressAtPicture(" ")

        // Speed, against the same rate without it.
        main { command(.realTime) }
        _ = wait(25) { abs(sight!.rate - 1) < 0.03 }
        turn("lifeSpeed", 119)
        sleep(5)
        let (tick, clock) = (sight!.time, Date())
        sleep(3)
        let pace = (sight!.time - tick) / Date().timeIntervalSince(clock)
        check("the life goes faster", pace > 4, String(format: "× %.1f, the dial says × 8", pace))
        turn("lifeSpeed", 51)
        sleep(5)
        main { command(.cinematic) }
    }

    private func testTrace() {
        guard let organism = copy(), let limb = organism.branches.max(by: { $0.generation < $1.generation }) else { return check("a limb to trace", false) }
        let done = DispatchSemaphore(value: 0)
        main { bench.research?.follow(limb.id) { done.signal() } }
        _ = done.wait(timeout: .now() + 10)
        let line = main { bench.research?.traced ?? [] }
        check("a limb is traced back to the seed", line.first?.id == limb.id && (line.last?.parent == nil && line.count == limb.generation + 1 || limb.generation >= line.count && organism.branch(id: line.last?.parent ?? limb.id) == nil) && zip(line, line.dropFirst()).allSatisfy { $0.parent == $1.id },
              line.map { "\($0.id)" }.joined(separator: " < "))
        settle()
        photographWindow("ancestry.png")
        main { bench.research?.choose(.lineage) }
        settle()
        let events = main { bench.research?.listed ?? [] }, known = Set((copy()?.events.recent ?? []).map(\.id))
        check("the log lists what happened", main { bench.research?.choose(nil); return bench.research?.listed.isEmpty == false }, "\(events.count) lineages among \(known.count) events")
    }

    // MARK: Pictures

    func testPicture() {
        press("m")
        press(" ")
        sleep(4)
        pressAtPicture("h")
        settle()
        let seen = capture("seen.png"), window = photographWindow("seen with the panel.png")
        main { studio.hasSeam = options.fault == .seam }
        let start = Date(), before = main { studio.latestPicture }, memory = gpuMemory
        var most = memory
        pressAtPicture("p")
        let isThere = wait(60) { most = max(most, gpuMemory); return main { studio.latestPicture != before && !studio.isBusy } }
        let seconds = Date().timeIntervalSince(start)
        guard isThere, let url = main({ studio.latestPicture }), let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return check("P takes a picture", false, takeWords().joined())
        }
        let length = main { session.keeper.settings.value.pictureLength }
        check("P takes a picture", max(image.width, image.height) == length, String(format: "%d × %d in %.2f s, for %.2f of which the view stood; %d MB on the GPU, %d at most seen", image.width, image.height, seconds, main { studio.stood }, memory >> 20, most >> 20))
        let seams = steps(in: image)
        check("without a seam", !seams.isEmpty && seams.allSatisfy { abs($0.at) < $0.usual + 1 }, seams.map { String(format: "at %@ a step of %.2f, beside it up to %.2f", $0.place, $0.at, $0.usual) }.joined(separator: "; "))
        if let seen, let (small, large) = small(seen).flatMap({ a in small(image).map { (a, $0) } }) {
            // Of another size it is another picture, only of the same. With the panel in it, it would not be.
            let likeness = likeness(small, large), spoiled = window.flatMap(self.small).map { self.likeness($0, large) } ?? 1
            check("of what is seen, without the panel", likeness > 0.95 && 1 - likeness < 0.4 * (1 - spoiled), String(format: "likeness %.3f, and %.3f if the panel were in it", likeness, spoiled))
        }
        check("and the view goes on", wait(3) { [first = sight!.pose] in loop.ask { $0.moment != nil } && first.fovY > 0 } && loop.ask { $0.pictureSize.x } < length)
        pressAtPicture("h")
        press(" ")
        press("a")
    }

    /// How well the brightness of two pictures goes together, 1 at most.
    private func likeness(_ first: CGImage, _ second: CGImage) -> Double {
        func values(_ image: CGImage) -> [Double] {
            guard let data = image.dataProvider?.data as Data? else { return [] }
            var sums: [Double] = []
            for place in stride(from: 0, to: data.count - 3, by: 4) {
                let sum = Int(data[place]) + Int(data[place + 1]) + Int(data[place + 2])
                sums.append(Double(sum))
            }
            return sums
        }
        let a = values(first), b = values(second)
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let n = a.reduce(0, +) / Double(a.count), m = b.reduce(0, +) / Double(b.count)
        var (ab, aa, bb) = (0.0, 0.0, 0.0)
        for (x, y) in zip(a, b) { (ab, aa, bb) = (ab + (x - n) * (y - m), aa + (x - n) * (x - n), bb + (y - m) * (y - m)) }
        return aa > 0 && bb > 0 ? ab / (aa * bb).squareRoot() : 0
    }

    private func small(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        return context.makeImage()
    }

    /// The step of brightness across each border of tiles, on average along it, and the largest of the ordinary ones beside it.
    private func steps(in image: CGImage) -> [(place: String, at: Double, usual: Double)] {
        let (width, height) = (image.width, image.height)
        var gray = [UInt8](repeating: 0, count: width * height)
        CGContext(data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func column(_ x: Int) -> Double { stride(from: 0, to: height, by: 1).reduce(0) { $0 + Double(gray[$1 * width + x]) - Double(gray[$1 * width + x - 1]) } / Double(height) }
        func row(_ y: Int) -> Double { (0..<width).reduce(0) { $0 + Double(gray[y * width + $1]) - Double(gray[(y - 1) * width + $1]) } / Double(width) }
        func look(_ name: String, _ length: Int, _ step: (Int) -> Double) -> [(place: String, at: Double, usual: Double)] {
            stride(from: Offscreen.largestTile, to: length, by: Offscreen.largestTile).map { border in
                let beside = ((border - 24)..<min(border + 25, length)).filter { $0 != border }.map { abs(step($0)) }
                return ("\(name) \(border)", step(border), beside.max() ?? 0)
            }
        }
        return look("column", width, column) + look("row", height, row)
    }

    // MARK: Films

    /// How many frames are in a film, and one from its middle.
    private func look(into url: URL) -> (frames: Int, middle: CGImage?) {
        let asset = AVURLAsset(url: url), generator = AVAssetImageGenerator(asset: asset)
        (generator.requestedTimeToleranceBefore, generator.requestedTimeToleranceAfter) = (.zero, .zero)
        let middle = try? generator.copyCGImage(at: CMTime(seconds: (FilmFile.length(of: url) ?? 0) / 2, preferredTimescale: 600), actualTime: nil)
        let loaded = DispatchSemaphore(value: 0)
        var tracks: [AVAssetTrack] = []
        asset.loadTracks(withMediaType: .video) { found, _ in tracks = found ?? []; loaded.signal() }
        loaded.wait()
        guard let track = tracks.first, let reader = try? AVAssetReader(asset: asset) else { return (0, middle) }
        let samples = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(samples)
        reader.startReading()
        var frames = 0
        while let sample = samples.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(sample) }
        return (frames, middle)
    }

    private func checkFilm(_ what: String, _ url: URL?, frames: Int, seconds: Double, _ details: String) {
        guard let url, let length = FilmFile.length(of: url) else { return check(what, false, "nothing that can be played. " + takeWords().joined()) }
        let (found, middle) = look(into: url)
        let lit = middle.map(light)
        if let middle { try? PictureFile.write(middle, to: output.appendingPathComponent("film \(what).png")) }
        check(what, found == frames && abs(length - seconds) < 0.06 && (lit?.lit ?? 0) > 0.02, String(format: "%d frames of %d in %.2f s of %.2f, %d × %d, %.0f%% lit; ", found, frames, length, seconds, middle?.width ?? 0, middle?.height ?? 0, 100 * (lit?.lit ?? 0)) + details)
    }

    func testFilms() {
        main { studio.losesFrames = options.fault == .film }
        main { command(.record) }
        check("a recording begins", wait(10) { main { studio.isRecording } })
        let before = processorTime, start = Date(), found = measured(for: 5)
        let load = 100 * (processorTime - before) / Date().timeIntervalSince(start)
        let words = main { studio.news }
        main { command(.record) }
        let isDone = wait(15) { main { studio.isIdle } }
        let url = main { studio.latestFilm }, seconds = url.flatMap(FilmFile.length) ?? 0
        check("what is seen is filmed", isDone && seconds > 4.8 && seconds < 8, words)
        if let url {
            let count = look(into: url).frames
            checkFilm("in real time", url, frames: max(count, Int(seconds * 15)), seconds: seconds, String(format: "frames %@; processor for a frame %@; all threads %.0f%% of one", found.begun.summary.text, FrameLog.Summary(of: found.cpu).text, load))
        }

        // What comes next, ended after a while.
        let runner = main { session.runner! }
        main { session.adjust { $0.film.seconds = 10 } }
        main { command(.makeFilm) }
        check("a film of what comes next begins", wait(20) { main { studio.isMaking } })
        _ = wait(5) { loop.ask { $0.guest != nil } }
        sleep(1)
        let tick = runner.tick
        var most = gpuMemory, isResting = true
        _ = wait(options.fault == nil ? 240 : 20) {
            most = max(most, gpuMemory)
            let now = runner.tick
            // The tick was read before, so that it is of the time of the film.
            if loop.ask({ $0.guest != nil }) { isResting = isResting && now == tick }
            return main { !studio.isMaking }
        }
        check("the life rests meanwhile", isResting)
        if main({ studio.isMaking }) { main { command(.makeFilm) } }
        check("it comes to its end", wait(20) { main { studio.isIdle } })
        if let outcome = main({ studio.outcome }) {
            let rate = Double(main { session.keeper.settings.value.film.framesPerSecond })
            checkFilm("of what comes next", outcome.url, frames: Int((outcome.seconds * rate).rounded()), seconds: outcome.seconds,
                      String(format: "%.1f s for it, %.0f ms a frame, %@, %d MB on the GPU at most seen, %d MB of the process", outcome.took, outcome.took * 1e3 / max(outcome.seconds * rate, 1), outcome.codec.name, most >> 20, FrameLoop.footprint >> 20))
        } else { check("of what comes next", false) }
        check("and the life goes on", wait(5) { runner.tick > tick } && loop.ask { $0.guest == nil })
    }

    /// The folder for films takes nothing more when a recording is to be finished, and somebody waits for that in order to leave.
    func testTroubleBeforeLeaving() {
        let films = main { studio.films }, files = FileManager.default
        _ = takeWords()
        let hasBegun = beginRecording()
        try? files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: films.path)
        var told: [String]?
        main { studio.end { [self] in told = takeWords() } }
        let hasLeft = wait(15) { main { told != nil && studio.isIdle } }
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: films.path)
        check("that there is no film is told before the life is left", hasBegun && hasLeft && told?.count == 1 && told![0].hasPrefix("There is no film"), "\(told ?? ["it does not end"])")
        for name in (try? files.contentsOfDirectory(atPath: films.path)) ?? [] where name.hasPrefix(".") { try? files.removeItem(at: films.appendingPathComponent(name)) }
        _ = takeWords()
    }

    /// Films for a second and a half. What comes then has to end it.
    func beginRecording() -> Bool {
        main { command(.record) }
        defer { sleep(1.5) }
        return wait(10) { main { studio.isRecording } }
    }

    func beginFilm() -> Bool {
        main { command(.makeFilm) }
        defer { sleep(1.5) }
        return wait(20) { loop.ask { $0.guest != nil } }
    }

    func checkEndedFilm(_ what: String) {
        guard main({ studio.isIdle }), let url = main({ studio.latestFilm }), let length = FilmFile.length(of: url) else { return check(what, false, main { studio.news }) }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: main { studio.films }.path).filter { $0.hasPrefix(".") }) ?? []
        check(what, length > 0.3 && look(into: url).frames > 5 && left.isEmpty, String(format: "%@, %.2f s can be played", url.lastPathComponent, length))
    }

    // MARK: Another life

    func testNewLife() {
        let old = main { session.runner! }, store = session.keeper.store
        func saves() -> [SaveStore.Entry] { (try? store.entries([.manual])) ?? [] }
        pressAtPicture("h")
        turn("curvature", 119)
        turn("thresholds", 119)
        var wanted = main { session.keeper.settings.value.nextLife.config }
        check("the next life is composed", wanted.firstThresholdIndex != SimConfig.forNewLives.firstThresholdIndex && wanted.spiralCurvature != SimConfig.forNewLives.spiralCurvature)
        main {
            bench.panel?.typeSeed("4711")
            session.adjust { $0.beginning = .continuum }
        }
        _ = takeWords()
        lock.withLock { answers = [0] }
        main { command(.newLife) }
        sleep(1)
        check("it asks, and stays if it is told to", takeWords().count == 1 && main { session.runner === old && !session.isChanging })
        let known = Set(saves().map(\.name))
        // The user has seen what is set. This takes it away behind their back.
        if options.fault == .bequest { main { session.keeper.settings.change { $0.nextLife = [:] } } }
        lock.withLock { answers = [1] }
        main { command(.newLife) }
        check("a new life begins", wait(60) { main { session.runner !== old && !session.isChanging } } && wait(30) { loop.ask { $0.curtain.isOpen } }, takeWords().joined(separator: " / "))
        let kept = saves().filter { !known.contains($0.name) }.compactMap { try? SaveStore.load($0.url) }
        check("the old one was saved before, by its name", kept.contains { $0.life == old.life && $0.organism.tick >= old.tick }, "\(kept.count) more")
        wanted.seed = 4711
        if let organism = copy() {
            check("with the seed and all that was set for it", organism.config == wanted && main { session.runner?.seed } == 4711)
            let twin = Organism(seed: 4711, config: wanted)
            twin.advance(ticks: organism.tick)
            check("and it is what they make", twin.stateDigest() == organism.stateDigest(), "\(organism.tick) steps")
        }
        checkPicture("new life.png")
        main { session.adjust { $0.nextLife = [:] } }
        pressAtPicture("h")
    }
}

/// Takes the keyboard, and counts what comes of Shift, Control and the like.
private final class Listener: NSView {
    private(set) var heard = 0
    override var acceptsFirstResponder: Bool { true }
    override func flagsChanged(with event: NSEvent) { heard += 1 }
}
