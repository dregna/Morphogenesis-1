import Foundation
import MorphoCamera
import MorphoCore
import MorphoRender

/// A life and who watches it: which moment is shown, from where, and how fast time passes. It draws nothing, and needs no
/// window. Use it from one thread, the one that draws.
///
///     let moment = stage.advance(by: elapsed)
///     for delta in stage.takeDue() { try renderer.apply(delta) }
///     try renderer.encode(pose: moment.pose, light: moment.light, simTime: moment.time, …)
public final class Stage {
    /// What is to be drawn.
    public struct Moment: Sendable {
        public var pose: CameraPose
        public var light: SIMD3<Double>
        /// In simulated seconds.
        public var time: Double
    }

    /// What is saved about the way in which a life is shown, beside the camera.
    struct Presentation: Codable, Equatable {
        var version = 1
        var time: TemporalDirector.Mode
        var temporal: TemporalDirector
        var profile: RenderProfile.Kind?
        /// By its name, which another version may not know.
        var palette: PaletteName?
    }

    /// Whatever stands there: nothing that may be wrong with it is to take the rest of the presentation with it.
    struct PaletteName: Codable, Equatable {
        var name: String

        init(_ name: String) { self.name = name }

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            name = (try? value.decode(String.self)) ?? (try? value.decode(Double.self)).map { String(format: "%g", $0) } ?? "something that is no name"
        }

        func encode(to encoder: Encoder) throws {
            var value = encoder.singleValueContainer()
            try value.encode(name)
        }
    }

    public let runner: SimulationRunner
    public let director: Director
    /// The camera in the hand of the user, while it is there.
    public private(set) var manual: ManualCamera?
    public private(set) var world: WorldView
    public private(set) var clock: LifeClock
    public private(set) var temporal: TemporalDirector
    public var timeMode: TemporalDirector.Mode
    /// The quality that was in use when this was saved, if it was.
    public let savedProfile: RenderProfile.Kind?
    /// The palette it is presented in, only to be saved with it. That it was saved with, if it comes from a save and that says one.
    public var palette: Palette
    /// The name of the palette it was saved with, if nobody here knows it.
    public let unknownPalette: String?
    public var isPaused: Bool {
        get { clock.isPaused }
        set { clock.isPaused = newValue }
    }
    /// Width over height of the picture.
    public var aspect = 16.0 / 9 {
        didSet {
            director.aspect = min(max(aspect, 0.2), 5)
            manual?.aspect = aspect
        }
    }

    /// How much faster than at its natural pace the life goes on. Takes effect gradually, but what is set before the first frame holds from there on.
    public var speed = 1.0 {
        didSet {
            if !speed.isFinite || speed <= 0 { speed = oldValue }
            if !hasBegun { easedSpeed = speed }
        }
    }
    private var easedSpeed = 1.0, hasBegun = false
    private static let speedEase = 0.6
    /// Likewise the camera, whoever leads it.
    public var cameraSpeed = 1.0 {
        didSet {
            if !cameraSpeed.isFinite || cameraSpeed <= 0 { cameraSpeed = oldValue }
            director.speed = cameraSpeed
            manual?.speed = cameraSpeed
        }
    }
    /// Simulated seconds that would go by in a real one, by the last frame. 0 while it is held.
    public private(set) var rate = 0.0

    /// Updates that have not been reached yet.
    private var waiting: [SimulationRunner.Update]
    /// The state up to which the scene can be shown.
    private var latest: Int
    private var awaitsWholeScene = false
    private var sinceLook = 0.0

    /// `camera` and `render` are from the save, if the life comes from one. `time` counts if that says nothing.
    public init(_ arrival: SimulationRunner.Arrival, camera: Data? = nil, render: Data? = nil, time: TemporalDirector.Mode = .cinematic) {
        runner = arrival.runner
        world = arrival.world
        director = Director(seed: runner.seed, restoring: camera)
        let saved = Self.presentation(in: render)
        temporal = saved?.temporal ?? TemporalDirector()
        timeMode = saved?.time ?? time
        savedProfile = saved?.profile
        let (known, name) = Self.palette(in: render)
        (palette, unknownPalette) = (known ?? .usual, known == nil ? name : nil)
        clock = LifeClock(tick: arrival.scene.to, timeStep: runner.timeStep)
        (waiting, latest) = ([arrival.scene], arrival.scene.to)
    }

    private static func presentation(in render: Data?) -> Presentation? {
        render.flatMap { try? JSONDecoder().decode(Presentation.self, from: $0) }.flatMap { $0.version == 1 && (0.1...20).contains($0.temporal.rate) ? $0 : nil }
    }

    /// The palette that a life was saved in, by what its save says of its presentation: nil if there is none, or none that is known here. Then the
    /// name says which.
    public static func palette(in render: Data?) -> (known: Palette?, name: String?) {
        let name = presentation(in: render)?.palette?.name
        return (name.flatMap(Palette.init(rawValue:)), name)
    }

    // MARK: Every frame

    /// Goes on by `dt` real seconds.
    public func advance(by dt: Double) -> Moment {
        hasBegun = true
        if let world = runner.takeWorld(), world.tick >= self.world.tick { self.world = world }
        for update in runner.takeUpdates() where !awaitsWholeScene || update.delta.base == nil {
            if update.delta.base == nil {
                clock.jump(to: update.to)
                awaitsWholeScene = false
            }
            waiting.append(update)
            latest = update.to
        }
        if dt.isFinite, dt > 0 { easedSpeed *= pow(speed / easedSpeed, 1 - exp(-dt / Self.speedEase)) }
        if abs(easedSpeed / speed - 1) < 0.002 { easedSpeed = speed }
        let rate = temporal.advance(for: observation, mode: timeMode, dt: dt) * easedSpeed
        self.rate = clock.isPaused ? 0 : rate
        clock.advance(by: dt, rate: rate, upTo: latest)
        if !clock.isPaused { runner.live(until: clock.goal(rate: rate), stepsPerUpdate: clock.stepsPerUpdate(rate: rate)) }
        sinceLook += dt
        if sinceLook >= WorldObserver.interval, runner.tick != world.tick {
            sinceLook = 0
            runner.look()
        }
        let pose: CameraPose, light: SIMD3<Double>
        if var manual {
            pose = manual.update(world: world, dt: dt)
            light = manual.body.light
            self.manual = manual
        } else {
            pose = director.update(world: world, dt: dt)
            light = director.light
        }
        return Moment(pose: pose, light: light, time: clock.time)
    }

    private var observation: Observation {
        guard let manual else { return director.observation(of: world) }
        return Observation(behaviour: .discover, scale: manual.body.focusDistance / world.radius, bodyRadius: world.radius, isRare: false)
    }

    /// The changes of the scene that the moment to be shown has reached, for the renderer to take over in this order.
    public func takeDue() -> [SceneDelta] {
        var due: [SceneDelta] = []
        while let next = waiting.first, next.delta.base == nil || clock.hasReached(next.from) {
            due.append(next.delta)
            waiting.removeFirst()
        }
        return due
    }

    /// To be called when the renderer has lost the scene, or could not take over a change of it.
    public func startOver() {
        guard !awaitsWholeScene else { return }
        awaitsWholeScene = true
        waiting = []
        runner.startOver()
    }

    // MARK: Who watches

    public var isManual: Bool { manual != nil }

    /// Gives the camera to the user, where it is.
    public func takeInHand() {
        guard manual == nil, let body = director.body else { return }
        manual = ManualCamera(taking: body)
        manual?.speed = cameraSpeed
    }

    /// Gives it back to the director, where it is.
    public func letGo() {
        guard let body = manual?.body else { return }
        director.take(over: body)
        manual = nil
    }

    /// Changes the camera in the hand of the user, if it is there.
    public func steer(_ body: (inout ManualCamera) -> Void) {
        guard var camera = manual else { return }
        body(&camera)
        manual = camera
    }

    public func frameWholeBody() {
        if manual == nil { director.frameWholeBody() } else { steer { $0.frameWholeBody(in: world, aspect: aspect) } }
    }

    // MARK: Saving

    /// For `SaveFile`: the camera, also while it is in the hand of the user, and how the life is shown.
    public func saved(profile: RenderProfile.Kind) -> (camera: Data, render: Data?) {
        var camera = director.saved()
        if let body = manual?.body {
            let heir = Director(seed: runner.seed, restoring: camera)
            heir.take(over: body)
            camera = heir.saved()
        }
        return (camera, try? JSONEncoder().encode(Presentation(time: timeMode, temporal: temporal, profile: profile, palette: PaletteName(palette.rawValue))))
    }
}
