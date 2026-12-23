import AppKit
import MorphoLive

/// One dial: its name, what it stands at, and a line to move it on. Arrow keys move it, with Shift further, and Delete or a double click brings it back to what is usual.
final class DialView: NSView, Piece {
    let dial: any Dial
    private let onTurn: (Double) -> Void
    private lazy var back = QuietButton("↺", help: "Back to the usual") { [unowned self] in turn(to: dial.usual) }
    var value: Double { didSet { if value != oldValue { show() } } }

    init(_ dial: any Dial, onTurn: @escaping (Double) -> Void) {
        (self.dial, self.onTurn, value) = (dial, onTurn, dial.usual)
        super.init(frame: .zero)
        back.isPlain = true
        back.setAccessibilityLabel("\(dial.title), back to the usual")
        addSubview(back)
        toolTip = dial.help
        show()
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { true }

    private func show() {
        back.isHidden = value == dial.usual
        needsDisplay = true
    }

    private func turn(to value: Double) {
        let value = dial.sound(value)
        guard value != self.value else { return }
        self.value = value
        onTurn(value)
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    /// By so many hundredths of the whole.
    private func turn(by steps: Double) {
        if dial.isWhole { return turn(to: value + (steps > 0 ? 1 : -1)) }
        let place = dial.place(of: value) + steps / 100, usual = dial.place(of: dial.usual)
        // A step out of the usual does not fall back into it.
        turn(to: value == dial.usual && abs(place - usual) < 0.012 ? dial.value(at: usual + (steps > 0 ? 0.013 : -0.013)) : dial.value(at: place))
    }

    // MARK: Drawing

    private var name: NSAttributedString { Style.text(dial.title) }
    private var amount: NSAttributedString { Style.text(dial.text(value), Style.number, value == dial.usual ? Style.quiet : Style.amber, .right) }
    private var track: NSRect { NSRect(x: 5, y: 26, width: bounds.width - 10, height: 3) }

    func height(for width: CGFloat) -> CGFloat { 36 }
    var clipped: [String] { name.size().width + amount.size().width + 8 + 22 > bounds.width ? [dial.title] : [] }

    override func layout() {
        super.layout()
        back.frame = NSRect(x: bounds.width - 20, y: -1, width: 20, height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        let room = bounds.width - 22, wide = ceil(amount.size().width)
        name.draw(in: NSRect(x: 0, y: 1, width: room - wide - 8, height: 17))
        amount.draw(in: NSRect(x: room - wide, y: 1, width: wide, height: 17))
        let track = track, place = track.minX + track.width * dial.place(of: value), usual = track.minX + track.width * dial.place(of: dial.usual)
        Style.line.setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        Style.amber.withAlphaComponent(0.75).setFill()
        NSRect(x: min(place, usual), y: track.minY, width: abs(place - usual), height: track.height).fill()
        // Where it usually stands.
        Style.quiet.setFill()
        NSRect(x: usual - 0.5, y: track.minY - 3, width: 1, height: 9).fill()
        let knob = NSBezierPath(ovalIn: NSRect(x: place - 5, y: track.midY - 5, width: 10, height: 10)), hasFocus = window?.firstResponder === self
        (hasFocus ? Style.amber : Style.ivory).setFill()
        knob.fill()
        if hasFocus {
            Style.amber.setStroke()
            NSBezierPath(ovalIn: NSRect(x: place - 7.5, y: track.midY - 7.5, width: 15, height: 15)).stroke()
        }
    }

    // MARK: Mouse and keys

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func becomeFirstResponder() -> Bool { showFocus(); return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { turn(to: dial.usual) } else if convert(event.locationInWindow, from: nil).y > 17 { follow(event) }
    }

    override func mouseDragged(with event: NSEvent) { follow(event) }

    private func follow(_ event: NSEvent) { turn(to: dial.value(at: Double((convert(event.locationInWindow, from: nil).x - track.minX) / track.width))) }

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10.0 : 2
        switch event.keyCode {
        case 123, 125: turn(by: -step)
        case 124, 126: turn(by: step)
        case 115: turn(to: dial.range.lowerBound)
        case 119: turn(to: dial.range.upperBound)
        case 51, 117: turn(to: dial.usual)
        default: super.keyDown(with: event)
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { dial.title }
    override func accessibilityHelp() -> String? { dial.help }
    override func accessibilityValue() -> Any? { dial.text(value) }
    override func accessibilityPerformIncrement() -> Bool { turn(by: 5); return true }
    override func accessibilityPerformDecrement() -> Bool { turn(by: -5); return true }
}
