/// Which of the instruments are to be seen. None are at the start, whatever there was the last time: the picture comes first.
public struct Instruments: Equatable, Sendable {
    public private(set) var showsPanel = false, showsResearch = false
    /// What comes back with the next H.
    private var hidden: (panel: Bool, research: Bool) = (true, false)

    public init() {}

    public var isAnythingShown: Bool { showsPanel || showsResearch }

    /// H: hides all there is, and brings the same back.
    public mutating func toggleAll() {
        if isAnythingShown {
            hidden = (showsPanel, showsResearch)
            (showsPanel, showsResearch) = (false, false)
        } else {
            (showsPanel, showsResearch) = hidden
        }
    }

    /// R: research comes and goes, and the panel stays as it is.
    public mutating func toggleResearch() {
        if showsResearch, !showsPanel { hidden = (true, false) }
        showsResearch.toggle()
    }

    public static func == (a: Instruments, b: Instruments) -> Bool {
        (a.showsPanel, a.showsResearch, a.hidden.panel, a.hidden.research) == (b.showsPanel, b.showsResearch, b.hidden.panel, b.hidden.research)
    }
}
