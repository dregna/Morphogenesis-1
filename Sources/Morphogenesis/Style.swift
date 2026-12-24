import AppKit

/// What all instruments look like: dark and warm, like what they belong to, and quiet.
enum Style {
    static let ivory = NSColor(srgbRed: 0.93, green: 0.89, blue: 0.80, alpha: 1), quiet = NSColor(srgbRed: 0.68, green: 0.66, blue: 0.60, alpha: 1)
    static let amber = NSColor(srgbRed: 0.91, green: 0.72, blue: 0.40, alpha: 1), line = NSColor(srgbRed: 0.93, green: 0.89, blue: 0.80, alpha: 0.16)
    static let fill = NSColor(srgbRed: 0.93, green: 0.89, blue: 0.80, alpha: 0.09)
    /// Dense enough to be read before anything, and still of the picture.
    static let ground = NSColor(srgbRed: 0.022, green: 0.040, blue: 0.044, alpha: 0.88)
    static let label = NSFont.systemFont(ofSize: 12), number = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    static let small = NSFont.systemFont(ofSize: 11), title = NSFont.systemFont(ofSize: 12, weight: .semibold), code = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)

    /// One of a look, as the screen has it.
    static func color(_ linear: SIMD3<Float>) -> NSColor {
        func coded(_ value: Float) -> CGFloat { CGFloat(value <= 0.0031308 ? 12.92 * value : 1.055 * pow(min(value, 1), 1 / 2.4) - 0.055) }
        return NSColor(srgbRed: coded(linear.x), green: coded(linear.y), blue: coded(linear.z), alpha: 1)
    }

    static func text(_ words: String, _ font: NSFont = label, _ color: NSColor = ivory, _ alignment: NSTextAlignment = .left, wraps: Bool = false) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        (style.alignment, style.lineBreakMode) = (alignment, wraps ? .byWordWrapping : .byTruncatingTail)
        return NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: NSSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }
}

/// Knows how high it has to be, and whether all of its words can be read.
protocol Piece: NSView {
    func height(for width: CGFloat) -> CGFloat
    /// Words that have less room than they need.
    var clipped: [String] { get }
}

/// A line or more of words.
final class Words: NSView, Piece {
    var text: NSAttributedString { didSet { if text != oldValue { needsDisplay = true } } }

    init(_ text: NSAttributedString) {
        self.text = text
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { text.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading]) }
    func height(for width: CGFloat) -> CGFloat { text.length == 0 ? 0 : Style.height(of: text, width: width) }
    var clipped: [String] { text.length > 0 && Style.height(of: text, width: bounds.width) > bounds.height + 1 ? [text.string] : [] }

    override func isAccessibilityElement() -> Bool { text.length > 0 }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { text.string }
}

/// A button without a border of the system's.
final class QuietButton: NSButton, Piece {
    private let action_: () -> Void
    /// Drawn as one that is chosen, or that is at work.
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true } } }
    var isPlain = false
    private let choice: Bool

    /// `isChoice` for one of several of which one holds.
    init(_ title: String, isChoice: Bool = false, help: String? = nil, _ action: @escaping () -> Void) {
        (action_, choice) = (action, isChoice)
        super.init(frame: .zero)
        (self.title, isBordered, target, self.action, toolTip, focusRingType) = (title, false, self, #selector(run), help, .none)
        setAccessibilityLabel(title)
        if let help { setAccessibilityHelp(help) }
        if isChoice { setAccessibilityRole(.radioButton) }
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }

    @objc private func run() { action_() }
    /// Colors that say in small what it chooses.
    var swatch: [NSColor] = [] { didSet { needsDisplay = true } }
    override var title: String { didSet { if title != oldValue { needsDisplay = true } } }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func becomeFirstResponder() -> Bool { showFocus(); return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }
    override func accessibilityValue() -> Any? { choice ? isOn : super.accessibilityValue() }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        super.mouseDown(with: event)
        // Who uses the mouse means the picture with the next key. A click leaves the keyboard where it was: if that was a button, SPACE would press it, and in
        // a field, where the editor has it, keys would go on being typed. What is there already stays.
        if let window, window.firstResponder is QuietButton || window.firstResponder is NSText { window.makeFirstResponder(window.initialFirstResponder) }
    }

    override func keyDown(with event: NSEvent) {
        if [49, 36, 76].contains(event.keyCode) { if !event.isARepeat { performClick(nil) } } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        if !isPlain {
            (isHighlighted || isOn ? Style.amber.withAlphaComponent(0.20) : Style.fill).setFill()
            shape.fill()
        }
        let hasFocus = window?.firstResponder === self
        if hasFocus || isOn, !isPlain || hasFocus {
            Style.amber.withAlphaComponent(hasFocus ? 1 : 0.5).setStroke()
            shape.stroke()
        }
        for (index, color) in swatch.enumerated() {
            let spot = NSBezierPath(ovalIn: NSRect(x: 9 + 11 * CGFloat(index), y: bounds.midY - 4, width: 8, height: 8))
            color.withAlphaComponent(isEnabled ? 1 : 0.4).setFill()
            spot.fill()
            // The darkest would not be seen on this ground.
            Style.line.setStroke()
            spot.stroke()
        }
        let words = words, size = words.size()
        words.draw(in: NSRect(x: 2, y: ((bounds.height - size.height) / 2).rounded(), width: bounds.width - 4, height: size.height))
    }

    private var words: NSAttributedString { Style.text(title, Style.label, !isEnabled ? Style.quiet.withAlphaComponent(0.55) : isOn ? Style.amber : Style.ivory, .center) }
    func height(for width: CGFloat) -> CGFloat { 26 }
    var clipped: [String] { words.size().width > bounds.width - 4 - (swatch.isEmpty ? 0 : 2 * (9 + 11 * CGFloat(swatch.count))) ? [title] : [] }
}

extension NSView {
    /// So that what the keyboard has gone to can be seen.
    func showFocus() {
        needsDisplay = true
        scrollToVisible(bounds.insetBy(dx: 0, dy: -24))
    }

    var pieces: [Piece] { ((self as? Piece).map { [$0] } ?? []) + subviews.filter { !$0.isHidden }.flatMap(\.pieces) }
}

/// Things side by side, all of the same width.
final class Row: NSView, Piece {
    init(_ parts: [NSView]) {
        super.init(frame: .zero)
        parts.forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }
    var clipped: [String] { [] }
    func height(for width: CGFloat) -> CGFloat { subviews.map { ($0 as? Piece)?.height(for: width / CGFloat(subviews.count)) ?? 0 }.max() ?? 0 }

    override func layout() {
        super.layout()
        let gap: CGFloat = 6, wide = (bounds.width - gap * CGFloat(subviews.count - 1)) / CGFloat(max(subviews.count, 1))
        for (index, part) in subviews.enumerated() { part.frame = NSRect(x: CGFloat(index) * (wide + gap), y: 0, width: wide, height: bounds.height) }
    }
}

/// Things one below the other, each as high as it needs to be.
final class Column: NSView, Piece {
    private let gap: CGFloat, inset: CGFloat

    init(_ parts: [Piece], gap: CGFloat = 8, inset: CGFloat = 0) {
        (self.gap, self.inset) = (gap, inset)
        super.init(frame: .zero)
        parts.forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }
    var clipped: [String] { [] }
    private var parts: [Piece] { subviews.compactMap { $0 as? Piece }.filter { !$0.isHidden } }

    func height(for width: CGFloat) -> CGFloat {
        let heights = parts.map { $0.height(for: width - 2 * inset) }.filter { $0 > 0 }
        return heights.reduce(0, +) + gap * CGFloat(max(heights.count - 1, 0)) + 2 * inset
    }

    override func layout() {
        super.layout()
        var y = inset
        for part in parts {
            let high = part.height(for: bounds.width - 2 * inset)
            part.frame = NSRect(x: inset, y: y, width: bounds.width - 2 * inset, height: high)
            part.needsLayout = true
            if high > 0 { y += high + gap }
        }
        // In a scroll view it is itself as high as it needs to be.
        if enclosingScrollView?.documentView === self, abs(frame.height - max(height(for: bounds.width), 1)) > 0.5 { setFrameSize(NSSize(width: frame.width, height: max(height(for: bounds.width), 1))) }
    }
}

/// A heading that opens and closes what belongs to it.
final class Section: NSView, Piece {
    let name: String
    private let head: QuietButton, content: Column
    private(set) var isOpen: Bool

    init(_ name: String, isOpen: Bool = true, _ parts: [Piece]) {
        (self.name, self.isOpen, content) = (name, isOpen, Column(parts))
        weak var section: Section?
        head = QuietButton("") { section?.toggle() }
        super.init(frame: .zero)
        section = self
        addSubview(head)
        addSubview(content)
        head.isPlain = true
        show()
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }
    var clipped: [String] { [] }

    private func show() {
        head.title = (isOpen ? "–  " : "+  ") + name
        head.setAccessibilityLabel(name + (isOpen ? ", open" : ", closed"))
        head.setAccessibilityRole(.disclosureTriangle)
        content.isHidden = !isOpen
    }

    private func toggle() { open(!isOpen) }

    func open(_ isOpen: Bool) {
        self.isOpen = isOpen
        show()
        var next: NSView? = self
        while let view = next { (view.needsLayout, next) = (true, view.superview) }
    }

    func height(for width: CGFloat) -> CGFloat { 24 + (isOpen ? 6 + content.height(for: width) + 8 : 0) }

    override func layout() {
        super.layout()
        head.frame = NSRect(x: -4, y: 0, width: min(bounds.width + 8, head.attributedWidth + 12), height: 24)
        content.frame = NSRect(x: 0, y: 30, width: bounds.width, height: max(bounds.height - 38, 0))
        content.needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Style.line.setFill()
        let start = head.frame.maxX + 6
        NSRect(x: start, y: 12, width: max(bounds.width - start, 0), height: 1).fill()
    }
}

extension QuietButton {
    var attributedWidth: CGFloat { ceil(Style.text(title).size().width) }
}

/// The ground of an instrument, with words on it that scroll if there are too many.
final class Plate: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        Style.ground.setFill()
        shape.fill()
        Style.line.setStroke()
        shape.stroke()
    }

    // What falls beside the controls is not for the picture below.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func rightMouseDragged(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}

    static func scroll(_ content: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        (scroll.documentView, scroll.drawsBackground, scroll.hasVerticalScroller, scroll.scrollerStyle, scroll.autohidesScrollers, scroll.borderType) = (content, false, true, .overlay, true, .noBorder)
        scroll.scrollerKnobStyle = .light
        scroll.contentView.drawsBackground = false
        return scroll
    }
}
