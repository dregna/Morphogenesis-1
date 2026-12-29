import AppKit
import Metal
import QuartzCore
import simd
/// GROW: one closed skin of living cells, growing while you watch. The cells are simulated, the light is traced through them, every picture anew.
setvbuf(stdout, nil, _IOLBF, 0)
var opt: [String: String] = [:]; for a in CommandLine.arguments.dropFirst() { let p = a.split(separator: "=", maxSplits: 1).map(String.init); if p.count == 2 { opt[p[0]] = p[1] } }
func num(_ k: String, _ d: Double) -> Double { opt[k].flatMap(Double.init) ?? d }

/// What the hands ask for.
final class Wish { private let lock = NSLock(); private var s = State(); struct State { var az: Float = 50, el: Float = 18, zoom: Float = 1, wander = true, still = false, speed: Float = 1, fresh = false, end = false }
    func change(_ f: (inout State) -> Void) { lock.lock(); f(&s); lock.unlock() }; var now: State { lock.lock(); defer { lock.unlock() }; return s } }
let wish = Wish()

/// The body lives on one thread and the eye looks on another: however big the body gets, the eye moves smoothly.
final class Grower {
    let light: Light, room = 1_500_000, start: String?; var skin: Skin, frame = 0, middle = SIMD3<Float>.zero, size: Float = 0, lives = 0, seen = -1
    private let lock = NSLock(), worlds = [Light.World(), Light.World(), Light.World()]; private var latest = -1, inUse = -1
    // numbers for the log, written by the thread that knows them
    var simMs = 0.0, meshMs = 0.0, rayMs = 0.0, steps = 0, corners = 0, updates = 0
    var full: Bool { skin.cells > 1_250_000 }
    init(width: Int, height: Int, start: String?) throws { light = try Light(width: width, height: height); skin = try Skin(device: light.device, queue: light.device.makeCommandQueue()!, room: room); self.start = start; law(); if let start { try skin.load(start) } }
    func law() {          // the law of the finished body, see ../skin/old/law.sh
        let k = skin; for (n, v) in ["squeeze": 0.75, "wide": 60, "liftRim": 0.1, "reachR": 2.5, "hold": 0.001, "t0": 0.003, "t1": 120, "gApex": 0.0012, "gFloor": 0.0004, "gWall": 0.004, "windowEdge": 3, "windowGap": 0.46, "windowSize": 0.21] as [String: Float] { k.rules[keyPath: Rules.names[n]!] = v }
        k.heartGrows = true; k.deepest = 1; k.zoneMin = 7; k.zoneStep = 0.3; k.zoneMax = 30; k.draw = [0.001, 0.004]; k.cup = [0.2, 0.618]; k.cupTo = [10000, 14]; k.veil = [1, 1.2]; k.keepAway = [12, 45]; k.sizes = [30, 240] }
    func bounds() -> (SIMD3<Float>, Float) { var lo = SIMD3<Float>(repeating: 1e9), hi = -lo; for i in stride(from: 0, to: skin.cells, by: max(1, skin.cells / 6000)) { let q = skin.X[i], p = SIMD3(q.x, q.y, q.z); lo = simd_min(lo, p); hi = simd_max(hi, p) }; return ((lo + hi) / 2, simd_length(hi - lo) / 2) }
    /// The life: `pace` steps a second, or as many as the machine can when the body is big.
    func live() throws {
        func ms(_ t: CFTimeInterval) -> Double { (CACurrentMediaTime() - t) * 1000 }; var due = CACurrentMediaTime()
        while true { try autoreleasepool { let w = wish.now; if w.end { return }; if w.fresh { skin = try Skin(device: light.device, queue: light.device.makeCommandQueue()!, room: room); law(); lives += 1; wish.change { $0.fresh = false }; due = CACurrentMediaTime() }
            var t = CACurrentMediaTime(); let pace = 480.0 * Double(w.speed); var n = 0; let idle = (w.still || full) && latest >= 0
            if idle { usleep(30000); due = CACurrentMediaTime(); return }
            if skin.cells > 480_000 { skin.veil = [1, 1.1] }; while due <= CACurrentMediaTime() || n == 0 { skin.advance(4); n += 4; due += 4 / pace; if ms(t) > 32 { due = max(due, CACurrentMediaTime()); break } }; simMs = ms(t); steps = n; t = CACurrentMediaTime()
            lock.lock(); let slot = (0..<3).first { $0 != latest && $0 != inUse }!; lock.unlock(); let k = worlds[slot], l = log(Float(max(skin.cells, 1))), y = 1 - simd_smoothstep(7.5, 11, l)
            let look = Skin.Look(thick: 0.27, show: 0, veinThick: 0.08, veinRoot: 0.35, glow: 1.6, wander: 0.4 - 0.15 * y, wall: 1.3 * y + 0.5 * (1 - simd_smoothstep(11, 13, l))), m = skin.mesh(look, fine: skin.cells < 9000 ? 2 : skin.cells < 120_000 ? 1 : 0, slot: slot); light.weave(m, into: k); (k.middle, k.size) = bounds(); k.youth = y; k.cells = skin.cells; k.veils = skin.organs.count - 1; k.age = skin.step; k.life = lives; corners = m.corners
            lock.lock(); latest = slot; lock.unlock(); updates += 1; meshMs = ms(t); let rest = due - CACurrentMediaTime(); if rest > 0.001 { usleep(UInt32(min(rest, 0.02) * 1e6)) } }
            if wish.now.end { return } }
    }
    /// One look at the newest body.
    func look(onto drawable: CAMetalDrawable?) -> Bool {
        lock.lock(); let i = latest; inUse = i; lock.unlock(); guard i >= 0 else { usleep(2000); return false }; let k = worlds[i], w = wish.now, t = CACurrentMediaTime(); if k.life != seen { seen = k.life; size = 0; light.forget() }
        let s: Float = size == 0 ? 1 : 0.02; middle += (k.middle - middle) * s; size += (k.size - size) * s; if w.wander { wish.change { $0.az += 0.07; $0.el = 21 + 9 * sin(Float(self.frame) * 0.0011) } }
        rig(w, k.youth); light.live(k, paths: Int(num("paths", 2)), most: Float(num("most", 20)), calm: Int(num("calm", 3)), seed: frame, onto: drawable); rayMs = (CACurrentMediaTime() - t) * 1000; frame += 1; return true }
    func rig(_ w: Wish.State, _ y: Float) {
        let a = w.az * .pi / 180, b = w.el * .pi / 180, r = size, d = SIMD3<Float>(cos(b) * sin(a), sin(b), cos(b) * cos(a)); light.scene.look(from: middle + d * r * 2.05 * w.zoom, at: middle); light.scene.focal = 2.4; light.scene.film = 380; light.scene.rough = 0.27; light.scene.lens = 0; light.scene.bounces = 5; light.scene.wander = 48; light.print.exposure = 1.12
        let R = light.scene.right, U = light.scene.up, F = light.scene.ahead; func go(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { let q = R * x + U * y - F * z; return SIMD3(q.x, q.y, q.z) * r }
        light.scene.skyLow = SIMD4(0.012, 0.008, 0.006, 0) * 0.25; light.scene.skyHigh = SIMD4(0.050, 0.043, 0.036, 0) * 0.25
        light.lamps = [.init(place: SIMD4(middle + go(-1.2, 1.8, -3), r * 0.9), light: SIMD4(44, 32, 21, 0) * 2.6 * (1 - 0.6 * y)), .init(place: SIMD4(middle + go(-3, 1.8, 1.2), r * 1.2), light: SIMD4(4.2, 3.6, 3.0, 0) * 2.2 * (1 + 1.2 * y)), .init(place: SIMD4(middle + go(3, -1, -1.5), r * 0.8), light: SIMD4(5, 3.4, 2.2, 0) * 2.2)] }
}
let W = Int(num("w", 1920)), H = Int(num("h", 1080)), grower = try Grower(width: W, height: H, start: opt["body"])
if let v = opt["speed"].flatMap(Float.init) { wish.change { $0.speed = v } }
let body = Thread { do { try grower.live() } catch { print(error); exit(1) } }; body.stackSize = 64 << 20; body.qualityOfService = .userInteractive
if let s = opt["test"].flatMap(Double.init) {        // no window: lives for so many seconds, writes pictures and times
    let out = opt["out"] ?? "."; body.start(); let began = CACurrentMediaTime(); var mark = began, n = 0, worst = 0.0, shot = 0, was = (0, 0); while CACurrentMediaTime() - began < s { let t = CACurrentMediaTime(); var seen = false; autoreleasepool { seen = grower.look(onto: nil) }; if !seen { continue }; n += 1; if n > 3 || shot > 0 { worst = max(worst, CACurrentMediaTime() - t) }; let rest = 1 / 60.0 - (CACurrentMediaTime() - t); if rest > 0 { usleep(UInt32(rest * 1e6)) }
        if CACurrentMediaTime() - mark > num("every", 10) { let dt = CACurrentMediaTime() - mark, k = (grower.updates, grower.skin.step); print(String(format: "%4.0f s  cells %8d  veils %3d | %5.1f pictures a second, slowest %3.0f ms | body renewed %4.1f times a second, %4.0f steps a second | life %4.1f  skin %4.1f  light %4.1f ms | %.1f M triangles, %d MB", CACurrentMediaTime() - began, grower.skin.cells, grower.skin.organs.count, Double(n) / dt, worst * 1000, Double(k.0 - was.0) / dt, Double(k.1 - was.1) / dt, grower.simMs, grower.meshMs, grower.rayMs, Double(grower.corners) / 1e6, grower.light.device.currentAllocatedSize >> 20)); was = k; grower.light.save("\(out)/live\(String(format: "%02d", shot)).jpg"); shot += 1; mark = CACurrentMediaTime(); n = 0; worst = 0 } }
    wish.change { $0.end = true }; while !body.isFinished { usleep(10000) }; print("one body:", grower.skin.check()); exit(0)
}

final class Pane: NSView {
    let metal = CAMetalLayer(); override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; metal.device = grower.light.device; metal.pixelFormat = .bgra8Unorm; metal.framebufferOnly = false; metal.drawableSize = CGSize(width: W, height: H); metal.contentsGravity = .resizeAspect; metal.backgroundColor = .black; metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB); layer = metal }
    required init?(coder: NSCoder) { nil }; override var acceptsFirstResponder: Bool { true }
    override func mouseDragged(with e: NSEvent) { wish.change { $0.wander = false; $0.az -= Float(e.deltaX) * 0.25; $0.el = min(85, max(-85, $0.el + Float(e.deltaY) * 0.25)) } }
    override func scrollWheel(with e: NSEvent) { wish.change { $0.zoom = min(2.5, max(0.12, $0.zoom * exp(-Float(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.004 : 0.05)))) } }
    override func magnify(with e: NSEvent) { wish.change { $0.zoom = min(2.5, max(0.12, $0.zoom * exp(-Float(e.magnification)))) } }
    override func keyDown(with e: NSEvent) { switch e.charactersIgnoringModifiers?.lowercased() { case " ": wish.change { $0.still.toggle() }; case "n": wish.change { $0.fresh = true }; case "c": wish.change { $0.wander = true; $0.zoom = 1 }; case "f": window?.toggleFullScreen(nil); case "h": note.isHidden.toggle(); case "+", "=": wish.change { $0.speed = min(8, $0.speed * 2) }; case "-": wish.change { $0.speed = max(0.5, $0.speed / 2) }; default: super.keyDown(with: e) } }
}
let app = NSApplication.shared; app.setActivationPolicy(.regular); let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 900), wide = min(screen.width * 0.85, 1920)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: wide, height: wide * CGFloat(H) / CGFloat(W)), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false), pane = Pane(frame: window.contentLayoutRect), note = NSTextField(labelWithString: "")
window.title = "Grow"; window.backgroundColor = .black; window.contentView = pane; window.collectionBehavior = .fullScreenPrimary; window.center(); note.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); note.textColor = NSColor(white: 1, alpha: 0.45); note.translatesAutoresizingMaskIntoConstraints = false; pane.addSubview(note); note.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 16).isActive = true; note.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -12).isActive = true
let menu = NSMenu(), item = NSMenuItem(), sub = NSMenu(); sub.addItem(withTitle: "Quit Grow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); item.submenu = sub; menu.addItem(item); app.mainMenu = menu
final class Boss: NSObject, NSApplicationDelegate { func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true } }; let boss = Boss(); app.delegate = boss
let numbers = NumberFormatter(); numbers.numberStyle = .decimal; numbers.locale = Locale(identifier: "en_US")
let life = Thread { var mark = CACurrentMediaTime(), n = 0, seconds = 0; while true { autoreleasepool { guard let d = pane.metal.nextDrawable() else { usleep(20000); return }; if !grower.look(onto: d) { return }; n += 1; let now = CACurrentMediaTime(); if now - mark > 1 { let rate = Double(n) / (now - mark), cells = numbers.string(from: grower.skin.cells as NSNumber)!, veils = grower.skin.organs.count - 1, state = grower.full ? "full grown" : wish.now.still ? "held" : "growing"; seconds += 1; if let f = opt["log"] { let line = String(format: "%5d s  %8d cells  %3d veils  %5.1f pictures a second  life %5.1f  skin %5.1f  light %5.1f ms  %d MB\n", seconds, grower.skin.cells, veils, rate, grower.simMs, grower.meshMs, grower.rayMs, grower.light.device.currentAllocatedSize >> 20); if let h = FileHandle(forWritingAtPath: f) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }; if seconds % 45 == 0 { grower.light.save(f + ".\(seconds).jpg") } }; mark = now; n = 0; DispatchQueue.main.async { note.stringValue = "\(cells) cells   \(veils) veils   \(state)   \(Int(rate.rounded())) pictures a second        drag: turn   scroll: closer   space: hold   n: new life   + -: speed   c: camera   f: full screen   h: hide" } } } } }
life.stackSize = 64 << 20; life.qualityOfService = .userInteractive; window.makeKeyAndOrderFront(nil); window.makeFirstResponder(pane); app.activate(ignoringOtherApps: true); body.start(); life.start(); app.run()
