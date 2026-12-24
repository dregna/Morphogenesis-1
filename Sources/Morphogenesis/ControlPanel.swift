import AppKit
import MorphoCamera
import MorphoLive
import MorphoRender

/// The panel that H brings: everything of SPEC §26 that is no more than a key away otherwise, and all dials.
final class ControlPanel: NSView {
    static let width: CGFloat = 308
    private let session: Session, studio: Studio
    private weak var bench: Bench?
    private let command: (Command) -> Void
    private let plate = Plate(), scroll: NSScrollView
    private var dials: [(view: DialView, read: (AppSettings) -> Double)] = []
    private var buttons: [(button: QuietButton, command: Command)] = []
    private var choices: [(button: QuietButton, isOn: (AppSettings) -> Bool)] = []
    private let seed = SeedField(), news = Words(Style.text("", Style.small, Style.quiet, wraps: true)), promise = Words(Style.text("", Style.small, Style.quiet, wraps: true))
    /// In what this computer would write a film of so many lines. It takes a moment to find out.
    private var codecs: [Int: FilmFile.Codec] = [:]
    private var sections: [Section] = []
    /// For trials: a fault to be found. Turned dials change nothing.
    var isStuck = false

    init(session: Session, studio: Studio, bench: Bench, command: @escaping (Command) -> Void) {
        (self.session, self.studio, self.bench, self.command) = (session, studio, bench, command)
        let column = Column([], gap: 6, inset: 14)
        scroll = Plate.scroll(column)
        super.init(frame: .zero)
        addSubview(plate)
        plate.addSubview(scroll)
        fill(column)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Controls")
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        plate.frame = bounds
        scroll.frame = plate.bounds
        guard let column = scroll.documentView as? Column else { return }
        column.setFrameSize(NSSize(width: scroll.bounds.width, height: max(column.height(for: scroll.bounds.width), 1)))
        column.needsLayout = true
    }

    // MARK: What is on it

    private func key(_ command: Command, _ title: String? = nil, help: String? = nil) -> QuietButton {
        let button = QuietButton(title ?? command.title, isChoice: command.isChoice, help: help ?? command.key.map { "Key: " + ($0 == " " ? "SPACE" : $0.uppercased()) }) { [unowned self] in
            // While it has the keyboard it looks as if it could be pressed: see `refresh`.
            if session.state(of: command, studio: studio, bench: bench).isEnabled { self.command(command) } else { NSSound.beep() }
            refresh()
        }
        buttons.append((button, command))
        return button
    }

    private func choice(_ title: String, help: String? = nil, isOn: @escaping (AppSettings) -> Bool, _ change: @escaping (inout AppSettings) -> Void) -> QuietButton {
        choice(title, help: help, isOn: isOn) { $0.adjust(change) }
    }

    private func choice(_ title: String, help: String?, isOn: @escaping (AppSettings) -> Bool, by choose: @escaping (Session) -> Void) -> QuietButton {
        let button = QuietButton(title, isChoice: true, help: help) { [unowned self] in choose(session); refresh() }
        choices.append((button, isOn))
        return button
    }

    private func dial(_ dial: any Dial, in path: WritableKeyPath<AppSettings, DialPositions>) -> DialView {
        let view = DialView(dial) { [unowned self] value in
            if !isStuck { session.adjust { $0[keyPath: path].set(value, for: dial) } }
        }
        dials.append((view, { $0[keyPath: path].value(of: dial) }))
        return view
    }

    private func note(_ words: String) -> Words { Words(Style.text(words, Style.small, Style.quiet, wraps: true)) }

    private func fill(_ column: Column) {
        func look(_ part: LookDial.Part) -> [Piece] { LookDial.all.filter { $0.part == part }.map { dial($0, in: \.look) } }
        let parts = LookDial.Part.allCases
        sections = [
            Section("Life", [
                Row([key(.pause), key(.save), key(.load)]),
                Row([key(.bringIn), key(.export)]),
                dial(SpeedDial.life, in: \.speeds),
                Row([key(.cinematic, "Cinematic", help: "Time passes by what is to be seen"), key(.realTime, help: "Time passes as on the clock")]),
            ]),
            Section("Camera", [
                Row([key(.autonomous, "By Itself"), key(.manual, "In Your Hand"), key(.wholeBody)]),
                dial(SpeedDial.camera, in: \.speeds),
            ]),
            Section("Rendering", [
                Row([key(.development, "Development"), key(.interactive, "Interactive"), key(.exhibition, "Exhibition")]),
                Row([key(.fullScreen), key(.research)]),
            ]),
            Section("Pictures and Films", [
                Row(AppSettings.pictureLengths.map { length in
                    choice(length == 3840 ? "4K" : length == 5120 ? "5K" : "8K", help: "\(length) pixels along the longer side", isOn: { $0.pictureLength == length }) { $0.pictureLength = length }
                }),
                key(.capture),
                key(.record, help: "Films what is seen, in real time. A frame that is left out leaves the one before it in its place"),
                note("Or a film of what comes next, every frame in full quality, in which the camera leads itself. It is made with a copy of this life. The life itself rests until the film is done."),
                Row(FilmPlan.lengths.map { seconds in choice(seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min", isOn: { $0.film.seconds == seconds }) { $0.film.seconds = seconds } }),
                Row(FilmPlan.heights.map { height in choice(height == 2160 ? "4K" : "\(height)p", isOn: { $0.film.height == height }) { $0.film.height = height } }
                    + FilmPlan.rates.map { rate in choice("\(rate) fps", isOn: { $0.film.framesPerSecond == rate }) { $0.film.framesPerSecond = rate } }),
                promise,
                key(.makeFilm),
                key(.showFiles),
                news,
            ]),
        ]
        sections.append(Section("Palette", Palette.allCases.map { palette in
            let button = choice(palette.title, help: palette.help, isOn: { $0.palette == palette }, by: { $0.choose(palette) })
            button.swatch = palette.swatch.map(Style.color)
            return button
        } + [note("Only how it looks. A saved life keeps its palette. The dials below act on top of it, and their usual is what the palette has.")]))
        for part in parts { sections.append(Section(part.rawValue, isOpen: part == .surface, look(part))) }
        sections.append(Section("The Next Life", isOpen: false, [
            note("What a life is born with stays with it for as long as it lives. So these shape the next one, and nothing here changes the present one. They are kept in its saves."),
        ] + LifeDial.all.map { dial($0, in: \.nextLife) } + [
            QuietButton("All as Usual") { [unowned self] in session.adjust { $0.nextLife = [:] }; refresh() },
            Row([choice("From the Seed", help: "Genesis: seen from its first moment", isOn: { $0.beginning == .genesis }) { $0.beginning = .genesis },
                 choice("Already Grown", help: "Continuum: first seen at an age of 15 minutes", isOn: { $0.beginning == .continuum }) { $0.beginning = .continuum }]),
            seed,
            key(.newLife, help: "The present life is saved first, and you are asked before"),
        ]))
        let all = QuietButton("All of the Picture as Usual", help: "Takes back every dial from Surface to Picture, and both speeds. The palette stays") { [unowned self] in session.adjust { ($0.look, $0.speeds) = ([:], [:]) }; refresh() }
        for part in [Words(Style.text("Morphogenesis", Style.title)), note("H hides all of this. Tab goes from one to the next, Esc back to the picture.")] + sections + [all] as [Piece] { column.addSubview(part) }
    }

    /// Whose seed is wanted for the next life, if one was typed in.
    var wantedSeed: UInt64? { seed.seed }

    /// Everything as it is now, whoever changed it.
    func refresh() {
        let settings = session.keeper.settings.value
        for (view, read) in dials { view.value = read(settings) }
        for (button, isOn) in choices { button.isOn = isOn(settings) }
        for (button, command) in buttons {
            let state = session.state(of: command, studio: studio, bench: bench)
            // AppKit hands the keyboard from a button that is switched off to the next one, where SPACE would do something that nobody meant. So
            // the button that begins a recording stays the one that ends it.
            (button.isOn, button.isEnabled) = (state.isOn, state.isEnabled || window?.firstResponder === button)
            if command == .pause { button.title = state.isOn ? "Go On" : "Pause" }
            if command == .record { button.title = state.isOn ? "End the Recording" : command.title }
            if command == .makeFilm { button.title = state.isOn ? "End the Film Here" : command.title }
        }
        let words = Style.text(studio.news, Style.small, studio.isBusy ? Style.amber : Style.quiet, wraps: true)
        let told = Style.text(promise(of: settings.film), Style.small, Style.quiet, wraps: true)
        guard words != news.text || told != promise.text else { return }
        (news.text, promise.text) = (words, told)
        needsLayout = true
    }

    private func promise(of plan: FilmPlan) -> String {
        guard let window = bench?.bounds.size, window.width > 0, window.height > 0 else { return "" }
        let aspect = window.width / window.height, size = plan.size(aspect: aspect)
        if codecs[plan.height] == nil {
            codecs[plan.height] = .hevc
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard !FilmFile.canWrite(.hevc, size) else { return }
                DispatchQueue.main.async { self?.codecs[plan.height] = .h264; self?.refresh() }
            }
        }
        return plan.promise(aspect: aspect, codec: codecs[plan.height] ?? .hevc)
    }

    /// What is said of a film before it is begun, for trials.
    var promised: String { promise.text.string }

    // MARK: For trials

    func open(_ name: String?) {
        for section in sections { section.open(name == nil || section.name == name) }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func scroll(to share: Double) {
        guard let content = scroll.documentView else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(content.frame.height - scroll.contentView.bounds.height, 0) * share))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func typeSeed(_ words: String) { seed.stringValue = words }

    var seedField: SeedField { seed }

    func button(_ command: Command) -> QuietButton? { buttons.first { $0.command == command }?.button }

    func choice(_ title: String) -> QuietButton? { choices.first { $0.button.title == title }?.button }

    func dialView(_ id: String) -> DialView? { dials.first { $0.view.dial.id == id }?.view }
}

/// A seed for the next life. Empty means any.
final class SeedField: NSTextField, NSTextFieldDelegate, Piece {
    /// Puts the words in the middle of the height.
    private final class Cell: NSTextFieldCell {
        override func drawingRect(forBounds bounds: NSRect) -> NSRect {
            let room = super.drawingRect(forBounds: bounds), high = min(cellSize(forBounds: bounds).height, room.height)
            return NSRect(x: room.minX, y: room.minY + ((room.height - high) / 2).rounded(), width: room.width, height: high)
        }
    }

    override class var cellClass: AnyClass? { get { Cell.self } set {} }

    init() {
        super.init(frame: .zero)
        (isEditable, isSelectable) = (true, true)
        (isBordered, drawsBackground, textColor, font) = (false, false, Style.ivory, Style.number)
        (alignment, focusRingType, usesSingleLineMode, delegate) = (.center, .none, true, self)
        placeholderAttributedString = Style.text("Seed: any number, or empty for chance", Style.small, Style.quiet, .center)
        setAccessibilityLabel("Seed of the next life")
        setAccessibilityHelp("A whole number. Empty means any")
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    var seed: UInt64? { UInt64(stringValue) }

    override func draw(_ dirtyRect: NSRect) {
        Style.fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        super.draw(dirtyRect)
    }

    func height(for width: CGFloat) -> CGFloat { 24 }
    var clipped: [String] { (stringValue.isEmpty ? placeholderAttributedString?.size().width ?? 0 : attributedStringValue.size().width) > bounds.width - 4 ? [stringValue.isEmpty ? "Seed" : stringValue] : [] }

    func controlTextDidChange(_ notification: Notification) {
        // Only what can be one.
        var digits = stringValue.filter { ("0"..."9").contains($0) }
        while !digits.isEmpty, UInt64(digits) == nil { digits.removeLast() }
        if digits != stringValue { stringValue = digits }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        window?.makeFirstResponder(window?.contentView?.subviews.first)
        return true
    }
}
