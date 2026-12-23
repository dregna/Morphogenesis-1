import CoreVideo
import QuartzCore

/// Tells of every refresh of the display that a window is on. When there is none to tell of, because the display sleeps or
/// is gone, it is silent.
final class DisplayClock {
    /// When the next picture could be on display, in the time of `CACurrentMediaTime`, and the seconds from one refresh to the next.
    typealias Beat = (time: Double, refresh: Double)

    private var link: CVDisplayLink?
    private var display: CGDirectDisplayID?
    private let onBeat: (Beat) -> Void

    /// `onBeat` is called on a thread of the system's, and has to be quick.
    init(onBeat: @escaping (Beat) -> Void) { self.onBeat = onBeat }

    deinit { stop() }

    /// To be called whenever the window may be on another display, or that may have changed. With `anew` also a link that claims to be
    /// running is made again: after the display has slept, some of them say so and are silent for ever.
    func follow(_ display: CGDirectDisplayID?, anew: Bool = false) {
        guard anew || display != self.display || link.map({ !CVDisplayLinkIsRunning($0) }) ?? true else { return }
        stop()
        self.display = display
        guard let display, CVDisplayLinkCreateWithCGDisplay(display, &link) == kCVReturnSuccess, let link else { return }
        let ticks = CVGetHostClockFrequency(), usual = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
        CVDisplayLinkSetOutputHandler(link) { [onBeat] _, _, output, _, _ in
            let stamp = output.pointee
            // The rate may change while it runs.
            let refresh = stamp.videoRefreshPeriod > 0 && stamp.videoTimeScale > 0 ? Double(stamp.videoRefreshPeriod) / Double(stamp.videoTimeScale)
                : usual.timeScale > 0 ? Double(usual.timeValue) / Double(usual.timeScale) : 1.0 / 60
            onBeat((Double(stamp.hostTime) / ticks, refresh))
            return kCVReturnSuccess
        }
        CVDisplayLinkStart(link)
    }

    func stop() {
        if let link { CVDisplayLinkStop(link) }
        (link, display) = (nil, nil)
    }
}
