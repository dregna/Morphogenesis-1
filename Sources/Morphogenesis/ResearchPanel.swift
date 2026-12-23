import AppKit
import MorphoCore
import MorphoLive

/// What R brings: the numbers of SPEC §27 above, and below them the log of what has happened, or the way of a limb back to the seed.
final class ResearchPanel: NSView {
    static let width: CGFloat = 372
    private let plate = Plate(), numbers = NumbersView(), scroll: NSScrollView
    private let log = ListView(), trace = ListView()
    private lazy var events = QuietButton("Events", isChoice: true) { [unowned self] in show(ancestry: false) }
    private lazy var ancestry = QuietButton("Ancestry", isChoice: true) { [unowned self] in show(ancestry: true) }
    private lazy var kind = QuietButton("All Kinds", help: "Which kind of event is listed") { [unowned self] in chooseKind() }
    private lazy var back = QuietButton("Trace Back", help: "The way of the limb of the chosen event back to the seed") { [unowned self] in traceChosen() }
    private let hint = Words(Style.text("", Style.small, Style.quiet, wraps: true))
    private var isAncestry = false, only: BioEvent.Kind?, body: BodyReport?
    /// Asks for the way of a limb back to the seed.
    private let onTrace: (BranchID, @escaping ([Ancestor]) -> Void) -> Void
    private(set) var traced: [Ancestor] = []

    init(onTrace: @escaping (BranchID, @escaping ([Ancestor]) -> Void) -> Void) {
        self.onTrace = onTrace
        scroll = Plate.scroll(numbers)
        super.init(frame: .zero)
        addSubview(plate)
        [scroll, events, ancestry, kind, back, hint, log, trace].forEach(plate.addSubview)
        log.onChoose = { [unowned self] _ in traceChosen() }
        trace.onChoose = { [unowned self] row in if traced.indices.contains(row) { follow(traced[row].id) } }
        (log.name, trace.name) = ("Events, the latest last", "Ancestry, back to the seed")
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Research")
        show(ancestry: false)
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        plate.frame = bounds
        let inset: CGFloat = 14, wide = bounds.width - 2 * inset
        // The numbers get what they need, but the lists keep a third.
        let needed = numbers.height(for: bounds.width), numbersHigh = min(needed, (bounds.height * 0.62).rounded())
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: numbersHigh)
        numbers.setFrameSize(NSSize(width: bounds.width, height: needed))
        var y = numbersHigh + 8
        let part = (wide - 18) / 4
        for (index, button) in [events, ancestry, kind, back].enumerated() { button.frame = NSRect(x: inset + CGFloat(index) * (part + 6), y: y, width: part, height: 24) }
        y += 30
        let hintHigh = hint.height(for: wide)
        hint.frame = NSRect(x: inset, y: y, width: wide, height: hintHigh)
        if hintHigh > 0 { y += hintHigh + 6 }
        for list in [log, trace] { list.frame = NSRect(x: 6, y: y, width: bounds.width - 12, height: max(bounds.height - y - 6, 0)) }
    }

    private func show(ancestry isAncestry: Bool) {
        self.isAncestry = isAncestry
        (events.isOn, ancestry.isOn) = (!isAncestry, isAncestry)
        (log.isHidden, trace.isHidden) = (isAncestry, !isAncestry)
        list()
        if isAncestry, traced.isEmpty, let first = body?.stoutest.first(where: { $0 != 0 }) ?? body?.stoutest.first { follow(first) } else { tell() }
    }

    private func tell(_ words: String? = nil) {
        let usual = isAncestry ? (traced.isEmpty ? "" : "From limb \(traced[0].id) back to the seed, \(traced.count - 1) \(traced.count == 2 ? "step" : "steps").")
            : "Return or a double click on an event traces its limb back."
        hint.text = Style.text(words ?? usual, Style.small, Style.quiet, wraps: true)
        needsLayout = true
    }

    /// Shows the way of this limb back to the seed.
    func follow(_ limb: BranchID, then: @escaping () -> Void = {}) {
        onTrace(limb) { [weak self] line in
            guard let self else { return }
            traced = line
            trace.show(line.map { limb in
                let words = ResearchText.line(for: limb)
                return ListView.Line(id: "\(limb.id)", head: words.id, side: ResearchText.duration(limb.bornAt), text: words.what + ". " + words.details + ".")
            }, atEnd: false)
            show(ancestry: true)
            if line.isEmpty { tell("There is no record of limb \(limb) yet. Records of limbs that are gone are written with the next save.") }
            then()
        }
    }

    private func traceChosen() {
        guard let id = log.chosen, let event = body?.events.last(where: { $0.id == id }) else { return tell(isAncestry ? nil : "Choose an event first.") }
        follow(event.branch)
    }

    private func chooseKind() {
        let menu = NSMenu()
        for (index, title) in (["All Kinds"] + BioEvent.Kind.allCases.map { Self.title(of: $0) }).enumerated() {
            let item = NSMenuItem(title: title, action: #selector(take(_:)), keyEquivalent: "")
            (item.target, item.tag, item.state) = (self, index - 1, (only?.rawValue ?? -1) == index - 1 ? .on : .off)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: kind.bounds.height), in: kind)
    }

    @objc private func take(_ item: NSMenuItem) { choose(BioEvent.Kind(rawValue: item.tag)) }

    func choose(_ only: BioEvent.Kind?) {
        self.only = only
        kind.title = only.map(Self.title) ?? "All Kinds"
        show(ancestry: false)
    }

    private static func title(of kind: BioEvent.Kind) -> String { "\(kind)".prefix(1).uppercased() + "\(kind)".dropFirst() }

    /// What has been put into words already: events do not change.
    private var told: [String: ListView.Line] = [:]

    private func list() {
        guard let body, !isAncestry else { return }
        let lines = body.events.filter { only == nil || $0.kind == only }.map { event -> ListView.Line in
            let id = event.id
            if let line = told[id] { return line }
            let words = ResearchText.line(for: event)
            return ListView.Line(id: id, head: words.id, side: words.time, text: words.what)
        }
        told = Dictionary(lines.map { ($0.id, $0) }) { $1 }
        log.show(lines, atEnd: true)
    }

    private(set) var text: ResearchText?

    func show(_ text: ResearchText, of body: BodyReport) {
        (self.text, self.body, numbers.text) = (text, body, text)
        list()
        let needed = numbers.height(for: bounds.width)
        if abs(needed - numbers.frame.height) > 0.5 { needsLayout = true }
    }

    // MARK: For trials

    var listed: [String] { log.lines.map(\.id) }
    func chooseEvent(_ row: Int) { log.take(row) }
    func scroll(to share: Double) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(numbers.frame.height - scroll.contentView.bounds.height, 0) * share))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

/// Names and numbers in two columns.
final class NumbersView: NSView, Piece {
    var text: ResearchText? { didSet { if text != oldValue { needsDisplay = true } } }
    private static let inset: CGFloat = 14, names: CGFloat = 146

    override var isFlipped: Bool { true }
    var clipped: [String] { (text?.sections ?? []).flatMap(\.rows).filter { Style.text($0.name, Style.small).size().width > Self.names - 6 }.map(\.name) }

    private func value(_ row: ResearchText.Row) -> NSAttributedString { Style.text(row.value, NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), Style.ivory, wraps: true) }

    /// Goes through everything in its place, and returns the height of it all.
    @discardableResult
    private func arrange(_ width: CGFloat, _ place: (ResearchText.Section?, ResearchText.Row?, NSRect) -> Void) -> CGFloat {
        var y: CGFloat = 12
        let wide = width - 2 * Self.inset
        for section in text?.sections ?? [] {
            place(section, nil, NSRect(x: Self.inset, y: y, width: wide, height: 16))
            y += 19
            for row in section.rows {
                let high = max(Style.height(of: value(row), width: wide - Self.names), 14)
                place(nil, row, NSRect(x: Self.inset, y: y, width: wide, height: high))
                y += high + 2
            }
            y += 9
        }
        return y
    }

    func height(for width: CGFloat) -> CGFloat { arrange(width) { _, _, _ in } }

    override func draw(_ dirtyRect: NSRect) {
        arrange(bounds.width) { section, row, place in
            guard place.intersects(dirtyRect) else { return }
            if let section { Style.text(section.title, Style.title, Style.amber).draw(in: place) }
            guard let row else { return }
            Style.text(row.name, Style.small, Style.quiet).draw(in: NSRect(x: place.minX, y: place.minY, width: Self.names - 4, height: 15))
            let room = NSRect(x: place.minX + Self.names, y: place.minY, width: place.width - Self.names, height: place.height)
            if let share = row.share {
                Style.amber.withAlphaComponent(0.22).setFill()
                let start = room.minX + 92
                NSRect(x: start, y: room.minY + 4, width: max((room.maxX - start) * share, 1), height: 7).fill()
            }
            value(row).draw(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        var children: [Any] = []
        arrange(bounds.width) { section, row, place in
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(place)
            element.setAccessibilityValue(section?.title ?? row.map { "\($0.name): \($0.value)" } ?? "")
            children.append(element)
        }
        return children
    }
}

/// A list of lines, each with a name, something beside it and words below. For the keyboard, the mouse and VoiceOver as any list of the system.
final class ListView: NSView, NSTableViewDataSource, NSTableViewDelegate, Piece {
    struct Line: Equatable { var id: String, head: String, side: String, text: String }

    private(set) var lines: [Line] = []
    private let table = Table(), scroll: NSScrollView
    var onChoose: (Int) -> Void = { _ in }
    var name = "" { didSet { table.setAccessibilityLabel(name) } }

    private final class Table: NSTableView {
        var onReturn: () -> Void = {}
        override func keyDown(with event: NSEvent) { if [36, 76].contains(event.keyCode) { onReturn() } else { super.keyDown(with: event) } }
        override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor && numberOfRows > 0 }
    }

    private final class Cell: NSView {
        var line = Line(id: "", head: "", side: "", text: "")
        override var isFlipped: Bool { true }
        static func text(_ line: Line) -> NSAttributedString { Style.text(line.text, Style.small, Style.quiet, wraps: true) }
        override func draw(_ dirtyRect: NSRect) {
            let side = Style.text(line.side, Style.small, Style.quiet, .right), wide = ceil(side.size().width)
            Style.text(line.head, Style.code).draw(in: NSRect(x: 8, y: 3, width: bounds.width - 24 - wide, height: 14))
            side.draw(in: NSRect(x: bounds.width - 8 - wide, y: 2, width: wide, height: 15))
            Self.text(line).draw(with: NSRect(x: 8, y: 17, width: bounds.width - 16, height: bounds.height - 18), options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
        override func accessibilityValue() -> Any? { "\(line.head), \(line.side): \(line.text)" }
    }

    private final class RowView: NSTableRowView {
        override func drawSelection(in dirtyRect: NSRect) {
            Style.amber.withAlphaComponent(isEmphasized ? 0.26 : 0.14).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
    }

    init() {
        scroll = Plate.scroll(table)
        super.init(frame: .zero)
        addSubview(scroll)
        let column = NSTableColumn(identifier: .init("line"))
        table.addTableColumn(column)
        (table.headerView, table.backgroundColor, table.style, table.intercellSpacing, table.focusRingType) = (nil, .clear, .plain, .zero, .none)
        (table.dataSource, table.delegate, table.target, table.doubleAction) = (self, self, self, #selector(chooseRow))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.onReturn = { [unowned self] in chooseRow() }
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        let isOther = scroll.frame.width != bounds.width
        scroll.frame = bounds
        table.sizeLastColumnToFit()
        if isOther { table.reloadData() }
    }

    @objc private func chooseRow() { if table.selectedRow >= 0 { onChoose(table.selectedRow) } }

    /// The name of the line that is chosen.
    var chosen: String? { lines.indices.contains(table.selectedRow) ? lines[table.selectedRow].id : nil }

    /// `atEnd` if what is new comes last and is to be seen, unless the user has gone elsewhere in the list.
    func show(_ new: [Line], atEnd: Bool) {
        guard new != lines else { return }
        let former = chosen, wasAtEnd = scroll.contentView.bounds.maxY >= table.frame.height - 30, place = scroll.contentView.bounds.origin
        lines = new
        if heights.count > 8192 { heights = [:] }
        table.reloadData()
        if let former, let row = lines.firstIndex(where: { $0.id == former }) { table.selectRowIndexes([row], byExtendingSelection: false) }
        if atEnd, wasAtEnd, !lines.isEmpty { table.scrollRowToVisible(lines.count - 1) } else { scroll.contentView.scroll(to: atEnd ? place : .zero) }
    }

    private var heights: [String: CGFloat] = [:], measuredFor: CGFloat = 0

    /// As a click on it does.
    func take(_ row: Int) {
        window?.makeFirstResponder(table)
        choose(row)
    }

    func choose(_ row: Int) { table.selectRowIndexes([row], byExtendingSelection: false) }

    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let wide = max((bounds.width > 0 ? bounds.width : 360) - 16, 50), line = lines[row]
        if wide != measuredFor { (measuredFor, heights) = (wide, [:]) }
        if let height = heights[line.text] { return height }
        // Most lines of the log are far too short to need a second one.
        let height = 20 + (line.text.count < 36 ? 14 : Style.height(of: Cell.text(line), width: wide))
        heights[line.text] = height
        return height
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: .init("cell"), owner: nil) as? Cell ?? Cell()
        (cell.identifier, cell.line, cell.needsDisplay) = (.init("cell"), lines[row], true)
        return cell
    }

    func height(for width: CGFloat) -> CGFloat { 100 }
    var clipped: [String] { lines.prefix(200).filter { Style.text($0.head, Style.code).size().width + Style.text($0.side, Style.small).size().width > bounds.width - 24 }.map(\.head) }
}
