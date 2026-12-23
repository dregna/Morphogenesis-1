import AppKit
import MorphoCore
import MorphoLive

/// The window's content: the picture, and before it the instruments when they are asked for. What is not shown is not there at all, and costs nothing.
final class Bench: NSView {
    let picture: ArtView
    private(set) var instruments = Instruments()
    private(set) var panel: ControlPanel?, research: ResearchPanel?
    private var makePanel: () -> ControlPanel? = { nil }
    private weak var session: Session?, loop: FrameLoop?
    private var timer: Timer?, lastCosts: (time: Date, life: UUID, costs: SimulationRunner.Costs)?
    private var isAsking = false
    private static let margin: CGFloat = 16
    /// For trials: faults to be found.
    var isLate = false, isCramped = false
    private var firstReport: BodyReport?

    init(picture: ArtView) {
        self.picture = picture
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(picture)
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }

    func equip(session: Session, loop: FrameLoop, studio: Studio, command: @escaping (Command) -> Void) {
        (self.session, self.loop) = (session, loop)
        makePanel = { [unowned self] in ControlPanel(session: session, studio: studio, bench: self, command: command) }
        studio.onChange = { [weak self] in self?.panel?.refresh() }
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        arrange()
    }

    private func arrange() {
        picture.frame = bounds
        let margin = min(Self.margin, bounds.width * 0.03), high = max(bounds.height - 2 * margin, 0)
        let wide = isCramped ? 150 : min(ControlPanel.width, bounds.width - 2 * margin), wideResearch = min(ResearchPanel.width, bounds.width - 2 * margin)
        panel?.frame = NSRect(x: margin, y: margin, width: wide, height: high)
        research?.frame = NSRect(x: bounds.width - margin - wideResearch, y: margin, width: wideResearch, height: high)
        // Where there is no room for both, Research comes first.
        panel?.isHidden = research != nil && bounds.width < wide + wideResearch + 3 * margin
    }

    /// Esc, wherever the keyboard is.
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { window?.makeFirstResponder(picture) } else { super.keyDown(with: event) } }

    /// Whether an instrument is at this place of the window.
    func isCovered(_ place: NSPoint) -> Bool { [panel, research].contains { $0.map { !$0.isHidden && $0.frame.contains(place) } ?? false } }

    // MARK: What is shown

    func toggleAll() { change { $0.toggleAll() } }
    func toggleResearch() { change { $0.toggleResearch() } }

    private func change(_ body: (inout Instruments) -> Void) {
        body(&instruments)
        if instruments.showsPanel, panel == nil { panel = makePanel(); panel.map(add) }
        if !instruments.showsPanel { panel.map(remove); panel = nil }
        if instruments.showsResearch, research == nil {
            let new = ResearchPanel { [weak self] limb, then in self?.trace(limb, then) }
            research = new
            add(new)
        }
        if !instruments.showsResearch { research.map(remove); (research, lastCosts, firstReport) = (nil, nil, nil) }
        arrange()
        timer?.invalidate()
        timer = nil
        guard instruments.isAnythingShown else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    private func add(_ view: NSView) {
        addSubview(view)
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; view.animator().alphaValue = 1 }
    }

    private func remove(_ view: NSView) {
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: view) { window?.makeFirstResponder(picture) }
        view.removeFromSuperview()
    }

    // MARK: What is known

    func refresh() {
        panel?.refresh()
        guard research != nil, !isAsking, let session, let loop, let runner = session.runner else { return }
        isAsking = true
        loop.perform { [weak self] loop in
            let picture = loop.report
            runner.report { body in
                let costs = runner.costs
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isAsking = false
                    self.show(body, picture, costs, of: runner)
                }
            }
        }
    }

    private func show(_ body: BodyReport, _ picture: PictureReport, _ costs: SimulationRunner.Costs, of runner: SimulationRunner) {
        guard let session, let research, session.runner === runner else { return }
        let now = Date(), pace = lastCosts.flatMap { $0.life == runner.life && now > $0.time ? Pace(from: $0.costs, to: costs, seconds: now.timeIntervalSince($0.time)) : nil }
        if lastCosts.map({ now.timeIntervalSince($0.time) > 1.5 || $0.life != runner.life }) ?? true { lastCosts = (now, runner.life, costs) }
        if firstReport == nil { firstReport = body }
        let told = isLate ? firstReport! : body
        research.show(ResearchText(body: told, picture: picture, pace: pace, elapsed: now.timeIntervalSince(session.begun)), of: told)
    }

    private func trace(_ limb: BranchID, _ then: @escaping ([Ancestor]) -> Void) {
        guard let session, let runner = session.runner else { return }
        session.keeper.trace(limb, of: runner) { line in DispatchQueue.main.async { then(line) } }
    }
}
