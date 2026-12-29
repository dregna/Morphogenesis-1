import AppKit
import MetalKit

/// The world on the screen, for as long as one likes.
@MainActor final class Stage: NSObject, MTKViewDelegate, NSApplicationDelegate {
    private let world: World, view: MTKView, window: NSWindow, end: Double?
    private let inFlight = DispatchSemaphore(value: 2)
    private var journey = Journey(), direction = 1.0, heading = 1.0, last: CFTimeInterval?, begun = CACurrentMediaTime(), frames = 0, late = 0

    init(shaders: URL, depth: Double, windowed: Bool, end: Double?) throws {
        let device = MTLCreateSystemDefaultDevice()!
        world = try World(device: device, shaders: shaders, outputFormat: .rgba16Float)
        self.end = end; journey.depth = depth; world.taps = 40; world.detail = 0.5
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1600, height: 900), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        view = Screen(frame: window.contentLayoutRect, device: device)
        super.init()
        view.colorPixelFormat = .rgba16Float; view.framebufferOnly = false; view.preferredFramesPerSecond = 60; view.autoResizeDrawable = false; view.delegate = self
        let layer = view.layer as! CAMetalLayer
        // Light, not paint: what glows within may be brighter than white where the display can do it.
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB); layer.wantsExtendedDynamicRangeContent = true
        (view as! Screen).pressed = { [unowned self] in self.pressed($0) }
        window.title = "Morphogenesis"; window.contentView = view; window.backgroundColor = .black; window.collectionBehavior = .fullScreenPrimary
        window.center(); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view)
        if !windowed { window.toggleFullScreen(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func pressed(_ event: NSEvent) {
        switch event.keyCode {
        case 53: NSApp.terminate(nil)
        case 49: direction = -direction
        case 126: heading = min(heading * 1.25, 4)
        case 125: heading = max(heading / 1.25, 0.1)
        default: if event.charactersIgnoringModifiers == "f" { window.toggleFullScreen(nil) }
        }
    }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    nonisolated func draw(in view: MTKView) { MainActor.assumeIsolated { drawNow() } }

    private func drawNow() {
        let now = CACurrentMediaTime(), dt = min(now - (last ?? now), 0.1)
        if last != nil { frames += 1; if dt > 0.025 { late += 1 } }
        last = now
        if let end, now - begun > end {
            print(String(format: "%d frames, %.1f a second, %d late, %d x %d", frames, Double(frames) / (now - begun), late, Int(view.drawableSize.width), Int(view.drawableSize.height)))
            NSApp.terminate(nil)
        }
        journey.pace += (0.13 * direction * heading - journey.pace) * (1 - exp(-dt / 2)); journey.advance(by: dt)
        // The panel has no more than 5K, though the desktop may be drawn larger.
        let points = view.bounds.size, scale = min(window.backingScaleFactor, 5120 / max(points.width, 1)), size = CGSize(width: (points.width * scale).rounded(), height: (points.height * scale).rounded())
        if view.drawableSize != size { view.drawableSize = size }
        guard inFlight.wait(timeout: .now() + 0.05) == .success else { return }
        guard let drawable = view.currentDrawable, let commands = world.queue.makeCommandBuffer() else { inFlight.signal(); return }
        let headroom = Float(min(window.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1, 3))
        world.draw(journey, into: drawable.texture, commands: commands, headroom: max(headroom, 1.02))
        commands.present(drawable)
        let done = inFlight; commands.addCompletedHandler { _ in done.signal() }
        commands.commit()
    }
}

final class Screen: MTKView {
    var pressed: (NSEvent) -> Void = { _ in }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { pressed(event) }
}

@MainActor func live() {
    let app = NSApplication.shared; app.setActivationPolicy(.regular)
    do {
        let stage = try Stage(shaders: shaders, depth: number("at", 43), windowed: options["window"] != nil, end: options["seconds"].flatMap(Double.init))
        app.delegate = stage; app.activate(ignoringOtherApps: true)
        withExtendedLifetime(stage) { app.run() }
    } catch { print(error); exit(1) }
}
