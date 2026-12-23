import AppKit
import MorphoCamera
import MorphoLive
import QuartzCore

/// The picture, over the whole of the window, and the hand of the user on the camera.
///
/// Manual mode: drag to go around what is in the middle, drag with the right button or with Option to look about, scroll or
/// pinch to go nearer and further, arrow keys to fly, with Shift or by Page Up and Page Down to rise and sink.
final class ArtView: NSView {
    let picture = CAMetalLayer()
    var loop: FrameLoop?
    /// Whether something else is to be seen at this place of the window.
    var isCovered: (NSPoint) -> Bool = { _ in false }
    var onCommand: (Command) -> Void = { _ in }

    private lazy var clock = DisplayClock { [weak self] in self?.loop?.beat($0) }
    private var held: Set<UInt16> = []
    private var idle: Timer?
    private var observers: [NSObjectProtocol] = []
    private var waking: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }

    override func makeBackingLayer() -> CALayer { picture }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: The window

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        waking.map(NSWorkspace.shared.notificationCenter.removeObserver)
        waking = nil
        observers = []
        guard let window else { return clock.stop() }
        func observe(_ name: Notification.Name, of object: Any?, _ body: @escaping (ArtView) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in self.map(body) })
        }
        observe(NSWindow.didChangeScreenNotification, of: window) { $0.windowChanged() }
        observe(NSWindow.didChangeOcclusionStateNotification, of: window) { $0.windowChanged() }
        observe(NSApplication.didChangeScreenParametersNotification, of: nil) { $0.windowChanged() }
        observe(NSWindow.didResignKeyNotification, of: window) { $0.letGoOfKeys() }
        waking = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.windowChanged(anew: true) }
        windowChanged()
        restCursor(after: 2)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        windowChanged()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        windowChanged()
    }

    /// Another size, another display, or out of sight or into it.
    func windowChanged(anew: Bool = false) {
        guard let window, let loop else { return }
        let size = convertToBacking(bounds).size, pixels = SIMD2(Int(size.width.rounded()), Int(size.height.rounded()))
        if pixels.x > 0, pixels.y > 0 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contentsScale = window.backingScaleFactor
            if picture.drawableSize != CGSize(width: pixels.x, height: pixels.y) { picture.drawableSize = CGSize(width: pixels.x, height: pixels.y) }
            CATransaction.commit()
        }
        loop.windowChanged(isSeen: window.occlusionState.contains(.visible) && !window.isMiniaturized, size: pixels)
        clock.follow(window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, anew: anew)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        if Self.flights[event.keyCode] != nil {
            // Not for its repetitions: what was asked for meanwhile counts more.
            if held.insert(event.keyCode).inserted { fly() }
        } else if event.keyCode == 53 {
            if window?.styleMask.contains(.fullScreen) == true { onCommand(.fullScreen) }
        } else if let command = Command(key: event) {
            if !event.isARepeat { onCommand(command) }
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if held.remove(event.keyCode) != nil { fly() }
    }

    override func flagsChanged(with event: NSEvent) {
        if !held.isEmpty { fly() }
    }

    /// Arrows, Page Up and Page Down: to the right, up, ahead.
    private static let flights: [UInt16: SIMD3<Double>] = [123: SIMD3(-1, 0, 0), 124: SIMD3(1, 0, 0), 125: SIMD3(0, 0, -1), 126: SIMD3(0, 0, 1), 116: SIMD3(0, 1, 0), 121: SIMD3(0, -1, 0)]

    private func fly() {
        var way = held.reduce(SIMD3<Double>.zero) { $0 + (Self.flights[$1] ?? .zero) }
        if NSEvent.modifierFlags.contains(.shift) { (way.y, way.z) = (way.y + way.z, 0) }
        steer { $0.fly(right: way.x, up: way.y, ahead: way.z) }
    }

    private func letGoOfKeys() {
        held = []
        fly()
    }

    // MARK: Mouse and trackpad

    private func steer(_ body: @escaping (inout ManualCamera) -> Void) { loop?.perform { $0.stage?.steer(body) } }

    /// Radians for a drag by so many points: the height of the view is half a turn.
    private func turn(_ points: CGFloat) -> Double { Double(points) / Double(max(bounds.height, 1)) * .pi }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    /// The keyboard has gone to an instrument.
    override func resignFirstResponder() -> Bool {
        letGoOfKeys()
        return true
    }

    override func mouseDragged(with event: NSEvent) {
        let right = turn(event.deltaX), down = turn(event.deltaY)
        if event.modifierFlags.contains(.option) { look(right, down) } else { steer { $0.orbit(right: -right, up: down) } }
        restCursor(after: 2)
    }

    override func rightMouseDragged(with event: NSEvent) {
        look(turn(event.deltaX), turn(event.deltaY))
        restCursor(after: 2)
    }

    private func look(_ right: Double, _ down: Double) { steer { $0.look(right: 0.5 * right, up: -0.5 * down) } }

    override func scrollWheel(with event: NSEvent) {
        let lines = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 10 : event.scrollingDeltaY
        guard lines != 0 else { return }
        steer { $0.zoom(by: exp(-0.05 * Double(lines))) }
    }

    override func magnify(with event: NSEvent) {
        let factor = 1 / max(1 + Double(event.magnification), 0.1)
        steer { $0.zoom(by: factor) }
    }

    // MARK: Cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { restCursor(after: 2) }

    /// It goes when nobody has moved it for a while, and the system brings it back as soon as somebody does.
    func restCursor(after seconds: Double) {
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, let window = self.window, window.isKeyWindow, window.attachedSheet == nil, NSApp.isActive else { return }
            let place = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if self.bounds.contains(place), !self.isCovered(window.mouseLocationOutsideOfEventStream) { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }
}
