import AppKit
import Metal
import MorphoCore
import MorphoLive
import MorphoRender

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, Dialogue {
    private let options: LaunchOptions
    private var window: NSWindow?
    private let view = ArtView(frame: .zero)
    private var session: Session?, loop: FrameLoop?, trial: Trial?
    /// Keeps the system from putting the life to sleep, and the display while it is an exhibition.
    private var life: NSObjectProtocol?, display: NSObjectProtocol?
    private var signals: [DispatchSourceSignal] = []

    init(options: LaunchOptions) { self.options = options }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self, action: #selector(choose(_:)))
        guard let device = MTLCreateSystemDefaultDevice() else { return fail(RenderError.noDevice) }
        do {
            let folder = try options.folder ?? (options.isTrial ? Trial.makeFolder() : LifeKeeper.usualFolder)
            let settings = options.folder == nil && !options.isTrial ? SettingsKeeper.ofUser() : .beside(folder)
            let loop = try FrameLoop(device: device, layer: view.picture) { [weak self] trouble in
                DispatchQueue.main.async { self?.speak("The picture cannot be drawn", "\(trouble). The life goes on, and drawing is tried again.", ["OK"]) { _ in } }
            }
            self.loop = loop
            let session = Session(options: options, keeper: LifeKeeper(store: SaveStore(directory: folder), settings: settings), theatre: loop, dialogue: self)
            session.onPause = { [weak self] in self?.keepDisplayAwake() }
            view.loop = loop
            view.onCommand = { [weak self] in self?.perform($0) }
            self.session = session
        } catch {
            return fail(error)
        }
        openWindow()
        // Without this the system would slow it down when its window is out of sight.
        life = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "a life goes on")
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { AppDelegate.quit() }
            source.resume()
            signals.append(source)
        }
        if options.isTrial, let session, let loop {
            trial = Trial(options: options, session: session, loop: loop, view: view) { [weak self] in self?.perform($0) }
            trial?.begin()
        }
        session?.start()
    }

    /// Before there is anything to go on with.
    private func fail(_ error: Error) {
        speak("Morphogenesis cannot start", "\(error).", ["Quit"]) { _ in exit(1) }
    }

    // MARK: The window

    private func openWindow() {
        let screen = NSScreen.main ?? NSScreen.screens.first, room = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
        let size = options.size.map { NSSize(width: $0.x, height: $0.y) } ?? NSSize(width: (room.width * 0.75).rounded(), height: (room.width * 0.75 * 9 / 16).rounded())
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false, screen: screen)
        window.title = "Morphogenesis"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 320, height: 180)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.delegate = self
        window.center()
        self.window = window
        if options.isTrial {
            // It does not push itself before what the user is doing.
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeFirstResponder(view)
        view.windowChanged()
        if !options.isWindowed { window.toggleFullScreen(nil) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        view.windowChanged()
        view.restCursor(after: 0.1)
        keepDisplayAwake()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        view.windowChanged()
        keepDisplayAwake()
    }

    func windowDidBecomeKey(_ notification: Notification) { NSApp.mainMenu.map { MainMenu.setKeys(true, in: $0, action: #selector(choose(_:))) } }
    func windowDidResignKey(_ notification: Notification) { NSApp.mainMenu.map { MainMenu.setKeys(false, in: $0, action: #selector(choose(_:))) } }

    func windowDidChangeOcclusionState(_ notification: Notification) { keepDisplayAwake() }

    /// Only for a full screen that can be seen and on which something happens.
    private func keepDisplayAwake() {
        let isExhibition = window.map { $0.styleMask.contains(.fullScreen) && $0.occlusionState.contains(.visible) } == true && session?.isPaused == false
        if isExhibition, display == nil {
            display = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .idleDisplaySleepDisabled], reason: "a life is watched")
        } else if !isExhibition, let display {
            ProcessInfo.processInfo.endActivity(display)
            self.display = nil
        }
    }

    // MARK: Commands

    @objc private func choose(_ item: NSMenuItem) {
        // A key that is held down is one wish.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        Command(rawValue: item.tag).map(perform)
    }

    func perform(_ command: Command) {
        guard window?.attachedSheet == nil, let session, let loop else { return }
        if command == .fullScreen { window?.toggleFullScreen(nil) } else { session.perform(command, loop: loop, panels: Panels(store: session.keeper.store)) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(choose(_:)), let command = Command(rawValue: item.tag) else { return true }
        guard let session, window?.attachedSheet == nil else { return false }
        let state = session.state(of: command)
        item.state = state.isOn || command == .fullScreen && window?.styleMask.contains(.fullScreen) == true ? .on : .off
        return state.isEnabled
    }

    // MARK: Words

    /// A trial cannot answer. It takes down what was said, which counts as a failure unless it was to be expected, and takes the first answer.
    func speak(_ title: String, _ text: String, _ answers: [String], then: @escaping (Int) -> Void) {
        if options.isTrial {
            FileHandle.standardError.write(Data("Morphogenesis: \(title): \(text)\n".utf8))
            if let trial { return trial.heard(title, text) { then(0) } }
            return then(0)
        }
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, text)
        for answer in answers { alert.addButton(withTitle: answer) }
        let done = { (response: NSApplication.ModalResponse) in then(response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue) }
        if let window, window.isVisible, window.attachedSheet == nil { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }

    func chooseSave(_ prompt: String, then: @escaping (URL?) -> Void) {
        // Nobody is there to choose.
        guard !options.isTrial, let session else { return quit() }
        Panels(store: session.keeper.store).chooseFile(prompt, then: then)
    }

    func quit() { Self.quit() }

    // MARK: The end

    func applicationShouldTerminateAfterLastWindowClosed(_ application: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // It stays until the life is saved.
        AppDelegate.quit()
        return false
    }

    /// From wherever it is called. While AppKit waits for the last save it runs the run loop, but if that happened within a block of the main
    /// queue, no other block of that queue could come through, and it would wait for ever.
    static func quit() {
        RunLoop.main.perform(inModes: [.common]) { NSApp.terminate(nil) }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private var isEnding = false

    func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        guard let session, !isEnding else { return session == nil ? .terminateNow : .terminateCancel }
        isEnding = true
        session.end { [self] mayEnd in
            isEnding = mayEnd
            // It still has something to look at, and ends by itself.
            if mayEnd, let trial { return trial.hasEnded() }
            if mayEnd { loop?.end() }
            application.reply(toApplicationShouldTerminate: mayEnd)
        }
        return .terminateLater
    }
}
