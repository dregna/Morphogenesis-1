import AppKit
import MorphoCamera
import MorphoLive
import MorphoRender

/// All that can be asked of the application, by a key or from the menu bar. The menus are made from this, and so is what the keys do.
enum Command: Int, CaseIterable {
    case pause, autonomous, manual, wholeBody, fullScreen
    case save, load, bringIn, export, newLife
    case controls, research
    case capture, record, makeFilm, showFiles
    case development, interactive, exhibition
    case cinematic, realTime, catchUp
    case autosave1, autosave3, autosave10, autosave30

    var title: String {
        switch self {
        case .pause: return "Pause"
        case .autonomous: return "Autonomous Camera"
        case .manual: return "Manual Camera"
        case .wholeBody: return "Whole Body"
        case .fullScreen: return "Full Screen"
        case .save: return "Save"
        case .load: return "Load…"
        case .bringIn: return "Import…"
        case .export: return "Export…"
        case .newLife: return "New Life…"
        case .controls: return "Controls"
        case .research: return "Research"
        case .capture: return "Capture Picture"
        case .record: return "Record What Is Seen"
        case .makeFilm: return "Film What Comes Next"
        case .showFiles: return "Show Pictures and Films"
        case .development: return "Development Quality"
        case .interactive: return "Interactive Quality"
        case .exhibition: return "Exhibition Quality"
        case .cinematic: return "Cinematic Time"
        case .realTime: return "Real Time"
        case .catchUp: return "Catch Up at Start with Time Away"
        case .autosave1: return "Every Minute"
        case .autosave3: return "Every 3 Minutes"
        case .autosave10: return "Every 10 Minutes"
        case .autosave30: return "Every 30 Minutes"
        }
    }

    /// Without any other key (SPEC §26).
    var key: String? {
        switch self {
        case .pause: return " "
        case .autonomous: return "a"
        case .manual: return "m"
        case .wholeBody: return "w"
        case .fullScreen: return "f"
        case .save: return "s"
        case .load: return "l"
        case .controls: return "h"
        case .research: return "r"
        case .capture: return "p"
        case .development: return "1"
        case .interactive: return "2"
        case .exhibition: return "3"
        default: return nil
        }
    }

    var quality: RenderProfile.Kind? {
        switch self {
        case .development: return .development
        case .interactive: return .interactive
        case .exhibition: return .exhibition
        default: return nil
        }
    }

    var autosaveInterval: Double? {
        switch self {
        case .autosave1: return 60
        case .autosave3: return 180
        case .autosave10: return 600
        case .autosave30: return 1800
        default: return nil
        }
    }

    /// One of several of which one always holds.
    var isChoice: Bool { quality != nil || autosaveInterval != nil || [.autonomous, .manual, .cinematic, .realTime].contains(self) }

    init?(key event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(),
              let found = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = found
    }
}

/// The menu bar, which a full screen keeps out of sight.
enum MainMenu {
    /// Which keys without Command work: AppKit would take them from whoever types a name, and SPACE from a button that has the keyboard.
    enum Keys { case all, allButSpace, none }

    static func setKeys(_ keys: Keys, in menu: NSMenu, action: Selector) {
        for item in menu.items {
            if let submenu = item.submenu { setKeys(keys, in: submenu, action: action) }
            guard item.action == action else { continue }
            let key = Command(rawValue: item.tag)?.key ?? "", wanted = keys == .none || keys == .allButSpace && key == " " ? "" : key
            if item.keyEquivalent != wanted { item.keyEquivalent = wanted }
        }
    }

    static func make(target: AnyObject, action: Selector) -> NSMenu {
        func item(_ command: Command) -> NSMenuItem {
            let item = NSMenuItem(title: command.title, action: action, keyEquivalent: command.key ?? "")
            item.keyEquivalentModifierMask = []
            (item.target, item.tag) = (target, command.rawValue)
            return item
        }
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title), holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            for item in items { menu.addItem(item) }
            holder.submenu = menu
            return holder
        }
        let line = NSMenuItem.separator, bar = NSMenu()
        let others = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        bar.addItem(menu("Morphogenesis", [
            NSMenuItem(title: "About Morphogenesis", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""), line(),
            NSMenuItem(title: "Hide Morphogenesis", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"), others, line(),
            NSMenuItem(title: "Quit Morphogenesis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ]))
        // For the seed. They go to whatever has the keyboard.
        bar.addItem(menu("Edit", [
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"), NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"), NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ]))
        bar.addItem(menu("Life", [
            item(.newLife), line(), item(.save), item(.load), line(), item(.bringIn), item(.export), line(),
            menu("Save by Itself", [.autosave1, .autosave3, .autosave10, .autosave30].map(item)), item(.catchUp),
        ]))
        bar.addItem(menu("Time", [item(.pause), line(), item(.cinematic), item(.realTime)]))
        bar.addItem(menu("Pictures", [item(.capture), line(), item(.record), item(.makeFilm), line(), item(.showFiles)]))
        bar.addItem(menu("View", [
            item(.controls), item(.research), line(),
            item(.autonomous), item(.manual), item(.wholeBody), line(), item(.development), item(.interactive), item(.exhibition), line(), item(.fullScreen),
        ]))
        return bar
    }
}
