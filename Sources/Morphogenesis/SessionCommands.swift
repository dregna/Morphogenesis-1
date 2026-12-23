import AppKit
import MorphoCore
import MorphoLive
import UniformTypeIdentifiers

/// What keys and menus ask of the life that goes on.
extension Session {
    func perform(_ command: Command, loop: FrameLoop, panels: Panels, studio: Studio, bench: Bench) {
        switch command {
        case .pause: pause(!isPaused)
        case .autonomous: lead(byHand: false)
        case .manual: lead(byHand: true)
        case .wholeBody: loop.perform { $0.stage?.frameWholeBody() }
        case .save: save()
        case .load:
            guard !isChanging else { return }
            panels.chooseFile("Load") { [self] url in if let url { go(to: url) } }
        case .bringIn: panels.chooseFile("Import") { [self] url in if let url { bringIn(url) } }
        case .export:
            guard let runner else { return }
            panels.chooseTarget("Seed \(runner.seed)") { [self] url in if let url { export(to: url) } }
        case .development, .interactive, .exhibition: choose(command.quality!)
        case .cinematic: choose(.cinematic)
        case .realTime: choose(.realTime)
        case .catchUp: keeper.settings.change { $0.catchesUp.toggle() }
        case .autosave1, .autosave3, .autosave10, .autosave30: keeper.settings.change { $0.autosaveInterval = command.autosaveInterval! }
        case .newLife: beginAnother(seed: bench.panel?.wantedSeed, keeper.settings.value.beginning)
        case .controls: bench.toggleAll()
        case .research: bench.toggleResearch()
        case .capture: studio.photograph()
        case .record: studio.toggleRecording()
        case .makeFilm: studio.toggleMaking()
        case .showFiles: studio.showFiles()
        case .fullScreen: break
        }
    }

    /// Whether a menu item has a tick, and whether it can be chosen now.
    func state(of command: Command, studio: Studio, bench: Bench? = nil) -> (isOn: Bool, isEnabled: Bool) {
        let settings = keeper.settings.value, isThere = runner != nil && !isChanging
        switch command {
        case .pause: return (isPaused, runner != nil)
        case .autonomous: return (!isManual, isThere)
        case .manual: return (isManual, isThere)
        case .wholeBody, .save, .load, .export, .bringIn, .newLife: return (false, isThere)
        case .controls: return (bench?.instruments.showsPanel ?? false, true)
        case .research: return (bench?.instruments.showsResearch ?? false, true)
        case .capture: return (false, runner != nil && (studio.isIdle && !studio.isBusy || studio.isRecording))
        case .record: return (studio.isRecording, isThere && (studio.isIdle || studio.isRecording))
        case .makeFilm: return (studio.isMaking, isThere && (studio.isIdle || studio.isMaking))
        case .showFiles: return (false, true)
        case .development, .interactive, .exhibition: return (quality == command.quality, true)
        case .cinematic: return (timeMode == .cinematic, true)
        case .realTime: return (timeMode == .realTime, true)
        case .catchUp: return (settings.catchesUp, true)
        case .autosave1, .autosave3, .autosave10, .autosave30: return (settings.autosaveInterval == command.autosaveInterval, true)
        case .fullScreen: return (false, true)
        }
    }
}

/// The system's panels for files.
struct Panels {
    let store: SaveStore
    private static let type = UTType(filenameExtension: SaveStore.fileExtension) ?? .data

    /// `then` with nil if the user has changed their mind.
    func chooseFile(_ prompt: String, then: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.allowedContentTypes = [Self.type]
        let saves = store.directory.appendingPathComponent(SaveStore.Kind.manual.rawValue)
        if prompt != "Import" { panel.directoryURL = FileManager.default.fileExists(atPath: saves.path) ? saves : store.directory }
        present(panel, then)
    }

    func chooseTarget(_ name: String, then: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + "." + SaveStore.fileExtension
        panel.allowedContentTypes = [Self.type]
        present(panel, then)
    }

    private func present(_ panel: NSSavePanel, _ then: @escaping (URL?) -> Void) {
        let done = { (answer: NSApplication.ModalResponse) in then(answer == .OK ? panel.url : nil) }
        if let window = NSApp.mainWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }
}
