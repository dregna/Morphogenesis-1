import Foundation
import MorphoCore
import simd

/// The autonomous observer (SPEC §20 to §22). It explores the organism slowly, by journeys that it
/// makes up as it goes, and remembers what it has seen. It only ever sees a `WorldView`, a copy, so
/// it has no way of influencing what it looks at.
///
/// Everything that bears on its future is in `state`. The same seed, worlds and times give the same path.
///
///     let pose = director.update(world: world, dt: elapsed)       // before each frame
///     renderer.encode(pose: pose, light: director.light, …)
public final class Director {
    /// All it knows. Encode it with `saved()`.
    struct State: Codable, Equatable {
        var random: RandomStream
        var time = 0.0
        var body: CameraBody?
        var shot: Shot?, plan: Plan?
        var memory = CameraMemory(), grammar = ShotGrammar()
        /// Tick of the world that was seen last, and seconds since there was a new one.
        var tick = -1
        /// The present place of the shot's subject and the size of the body, smoothed.
        var anchor = SIMD3<Double>.zero, anchorRate = SIMD3<Double>.zero, radius = 1.0
        /// Where the subject was in the last snapshot, when that came, and how fast the subject moves by the last two.
        var seen: SIMD3<Double>?, seenAt = 0.0, drift = SIMD3<Double>.zero
        /// Speed along the present way.
        var goalSpeed = 0.0
        var place = SIMD2(0.0, 0.0)
        /// How long something has been standing before the subject, as a share of what counts.
        var hidden = 0.0
        /// Share of the picture that things far before the subject fill, the logarithm of how far those are, and how many
        /// rays have been cast to find out.
        var front = 0.0, frontDepth = 0.0, rays = 0
        /// Share of the picture that is filled at all, and for how many seconds there has been nothing to see on a stay.
        var filled = 0.5, dull = 0.0
        /// How long it has made no headway.
        var stuck = 0.0
        var insideUntil = -1.0, insideSince = -600.0, hasBeenInside = false
        var isOrdered = false, holdsWhole = false
        var speed = 1.0
        var sinceMemory = 0.0
    }

    private(set) var state: State
    /// How fast it lives: 1 is its natural pace. Changes take effect gradually. Kept within 0.1 to 4.
    public var speed = 1.0
    /// Width of the picture over its height, by which it composes.
    public var aspect = 16.0 / 9

    public init(seed: UInt64) {
        state = State(random: RandomStream(seed: seed, label: "camera"))
    }

    // MARK: What others may know

    /// What it is about.
    public var behaviour: Behaviour {
        guard let shot = state.shot else { return .discover }
        return shot.isStaying && state.plan != nil ? .discover : shot.behaviour
    }
    /// What the present movement is, also while the next is being thought out.
    public var movement: Behaviour { state.shot?.behaviour ?? .discover }
    public var targetDescription: String { state.shot?.what ?? "" }
    public var selectionReason: String { state.shot?.why ?? "" }
    public var target: RegionKey? { state.shot?.key }
    public var isStaying: Bool { state.shot?.isStaying ?? false }
    /// Direction toward the key light, for the renderer.
    public var light: SIMD3<Double> { state.body?.light ?? CameraBody.usualLight }
    /// For handing over to the user: `ManualCamera(taking: director.body)`.
    public var body: CameraBody? { state.body }
    /// Seconds of its own time so far.
    public var time: Double { state.time }

    /// For the `TemporalDirector`.
    public func observation(of world: WorldView) -> Observation {
        Observation(behaviour: movement, scale: (state.body?.focusDistance ?? world.radius) / world.radius, bodyRadius: world.radius,
                    isRare: state.shot.map { $0.isRare && $0.isStaying } ?? false)
    }

    // MARK: What others may ask of it

    /// Takes over from the user, or from anyone: goes on from there without a jump.
    public func take(over body: CameraBody) {
        guard body.isSound else { return }
        state.body = body
        (state.shot, state.plan, state.goalSpeed) = (nil, nil, 0)
        state.holdsWhole = false
        state.insideUntil = -1
    }

    /// Goes to a view of the whole body as soon as it can. With `holding` it stays with the whole until `release()`.
    public func frameWholeBody(holding: Bool = false) {
        state.isOrdered = true
        state.holdsWhole = holding
        state.insideUntil = -1
        if state.plan?.isOrdered != true { state.plan = nil }
    }

    /// Goes back to exploring after `frameWholeBody(holding: true)`.
    public func release() {
        state.holdsWhole = false
        // Nor to the next view of the whole, if it was thinking of one.
        if state.plan?.isOrdered == true, !state.isOrdered { state.plan = nil }
    }

    // MARK: Saving

    private struct Saved: Codable {
        var version: Int
        var state: State
    }
    static let stateVersion = 1

    /// For `SaveFile.camera`.
    public func saved() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "+", negativeInfinity: "-", nan: "n")
        return (try? encoder.encode(Saved(version: Self.stateVersion, state: state))) ?? Data()
    }

    /// Goes on where `saved()` left it. Without data, or with any that it does not know or that is damaged, it begins afresh.
    public convenience init(seed: UInt64, restoring data: Data?) {
        self.init(seed: seed)
        guard let data, let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == Self.stateVersion else { return }
        let state = saved.state
        guard state.body?.isSound ?? true, state.shot?.isSound ?? true, state.plan?.isSound ?? true, state.memory.isSound, state.grammar.isSound,
              [state.time, state.goalSpeed, state.radius, state.speed, state.hidden, state.stuck, state.insideUntil, state.insideSince, state.sinceMemory, state.seenAt, state.front, state.frontDepth, state.filled, state.dull, state.place.x, state.place.y,
               state.anchor.x, state.anchor.y, state.anchor.z].allSatisfy({ $0.isFinite && abs($0) < 1e12 }),
              state.rays >= 0, simd_length(state.drift) < 100, state.seen.map({ simd_length($0) < 1e9 }) ?? true, simd_length(state.anchorRate) < 1e9, state.radius > 0, state.speed > 0, state.speed <= 4 else { return }
        self.state = state
        speed = state.speed
    }

    // MARK: Moving

    /// Longer than this a frame cannot have taken: after a stall it goes on from where it was.
    static let longestFrame = 0.1

    /// Moves on by `dt` real seconds and says where the camera is now. Costs some tens of microseconds. `world` may be
    /// seconds old; hand over a new one whenever there is one.
    public func update(world: WorldView, dt: Double) -> CameraPose {
        guard var body = state.body else {
            begin(in: world)
            return state.body!.pose
        }
        let elapsed = dt.isFinite ? min(max(dt, 0), Self.longestFrame) : 0
        guard elapsed > 0 else { return body.pose }
        let wanted = speed.isFinite ? min(max(speed, 0.1), 4) : 1
        state.speed += (wanted - state.speed) * (1 - exp(-elapsed / 1.2))
        if abs(state.speed - wanted) < 1e-6 { state.speed = wanted }
        let dt = elapsed * state.speed
        state.time += dt

        if world.tick != state.tick { meet(world) }
        think(in: world, body)
        let aim = lead(body, in: world, for: dt)
        body.follow(aim, in: world, for: dt)
        state.body = body
        remember(in: world, body, for: dt)
        return body.pose
    }

    private func begin(in world: WorldView) {
        let turn = state.random.range(0, 2 * .pi), direction = simd_normalize(SIMD3(cos(turn), state.random.range(0.05, 0.35), sin(turn)))
        let scout = ViewScout(world: world, aspect: aspect), view = scout.whole(from: direction, fovY: 0.6, share: 0.95)
        state.body = CameraBody(position: view.eye, forward: view.subject - view.eye, fovY: 0.6, focusDistance: simd_distance(view.eye, view.subject))
        (state.anchor, state.radius, state.tick) = (world.center, world.radius, world.tick)
        state.memory.seeWhole(world, from: view.eye, at: state.time)
        // It first looks at what there is.
        let berth = 0.3 * world.radius, side = state.random.unit() < 0.5 ? 1.0 : -1.0
        let points = (0...10).map { view.subject + simd_quatd(angle: side * 0.07 * Double($0), axis: SIMD3(0, 1, 0)).act(view.eye - view.subject) * (1 - 0.012 * Double($0)) }
        var shot = Shot(behaviour: .establish, key: .body, limb: 0, what: "the whole organism", why: "to see what there is", travel: Route([view.eye]), stay: Route(points),
                        pace: 0.05, stayTime: 42, gazeFrom: view.subject, gaze: view.subject, gazeEnd: view.subject, fovY: 0.6, bank: 0, place: SIMD2(0.1, 0),
                        lightFloor: 0.15, anchor: world.center, bodyRadius: world.radius, berth: berth, stayBerth: berth)
        shot.isStaying = true
        state.shot = shot
        state.grammar.record(.establish, at: state.time)
    }

    /// A new snapshot has come.
    private func meet(_ world: WorldView) {
        state.tick = world.tick
        guard var shot = state.shot else { return }
        shot.isLost = !world.isPresent(shot.key, on: shot.limb)
        if shot.isFollowing, !shot.isLost {
            // When it divides, the picture widens to take in both.
            let children = world.children(of: shot.limb)
            if children > shot.children, shot.isStaying { shot.wanted = min(shot.wanted * 1.3, 1.7) }
            shot.children = children
        }
        if shot.isTied, !shot.isLost, let center = center(of: shot, in: world) {
            if let seen = state.seen, state.time > state.seenAt { state.drift = clamped((center - seen) / max(state.time - state.seenAt, 0.5), to: 5) }
            (state.seen, state.seenAt) = (center, state.time)
        } else {
            state.drift = .zero
        }
        state.shot = shot
    }

    /// Where the middle of the subject is, as far as that is known.
    private func center(of shot: Shot, in world: WorldView) -> SIMD3<Double>? {
        shot.isFollowing ? world.tip(of: shot.limb).map { $0 + shot.tipOffset } : world.region(shot.key)?.center
    }

    /// Whether it is time to look for something else, and if so a little of that.
    private func think(in world: WorldView, _ body: CameraBody) {
        if state.plan == nil {
            guard state.isOrdered || state.shot.map({ isEnding($0) }) ?? true else { return }
            state.plan = Plan(isOrdered: state.isOrdered || state.holdsWhole)
        }
        guard var plan = state.plan else { return }
        if plan.stage != .ready {
            let planner = Planner(world: world, scout: ViewScout(world: world, aspect: aspect), body: body, memory: state.memory, grammar: state.grammar,
                                  time: state.time, insideUntil: state.insideUntil, hasBeenInside: state.hasBeenInside)
            planner.step(&plan, &state.random)
            state.plan = plan
        }
        guard plan.stage == .ready, let shot = plan.shot, state.shot.map({ isOver($0) }) ?? true || plan.isOrdered && state.isOrdered else { return }
        begin(shot, in: world, body)
    }

    /// Seconds before the end of a stay at which it begins to think about the next movement.
    private static let forethought = 11.0

    private func isEnding(_ shot: Shot) -> Bool {
        if shot.isLost || state.stuck > 8 || state.dull > 6 { return true }
        return shot.isStaying ? shot.elapsed > shot.stayTime - Self.forethought : shot.elapsed > 300
    }

    private func isOver(_ shot: Shot) -> Bool {
        if shot.isLost || state.stuck > 8 || state.dull > 6 { return true }
        return shot.isStaying ? shot.elapsed >= shot.stayTime : shot.elapsed > 300
    }

    private func begin(_ next: Shot, in world: WorldView, _ body: CameraBody) {
        var shot = next
        shot.travel.start(at: body.position)
        shot.room = max(world.tree.nearest(to: body.position, within: 100)?.distance ?? 100, 0)
        shot.gazeFrom = body.position + body.focusDistance * body.forward
        if !shot.looks.isEmpty { shot.looks[0] = SIMD4(body.forward, log(body.focusDistance)) }
        // Its subject may have moved since it was planned: it is found again on the way, from where it was then.
        // It keeps what it has of speed in the new direction.
        let ahead = shot.travel.place(at: 0.02 * shot.travel.length).tangent
        state.goalSpeed = max(simd_dot(body.velocity, ahead), 0)
        (state.anchor, state.anchorRate, state.radius) = (shot.anchor, .zero, shot.bodyRadius)
        (state.seen, state.seenAt, state.drift) = (nil, state.time, .zero)
        (state.shot, state.plan, state.stuck, state.hidden) = (shot, nil, 0, 0)
        state.dull = 0
        if shot.key.kind == .body { state.isOrdered = false }
        state.grammar.record(shot.behaviour, at: state.time)
        state.hasBeenInside = state.hasBeenInside && shot.key.kind != .body
        if state.insideUntil > 0, state.time >= state.insideUntil { (state.insideUntil, state.hasBeenInside) = (-1, true) }
        // Now and then it goes in to stay for some minutes, until it no longer knows how large everything is.
        if shot.behaviour == .traverse, state.insideUntil < 0, state.time - state.insideSince > 800, !state.holdsWhole, state.random.unit() < 0.55 {
            state.insideUntil = state.time + state.random.range(200, 380)
            state.insideSince = state.insideUntil
        }
    }

    /// Moves the goal along its way, and says what the body should do.
    private func lead(_ body: CameraBody, in world: WorldView, for dt: Double) -> CameraBody.Aim {
        guard var shot = state.shot else {
            // Taken over from someone, with nothing in mind yet: it comes gently to rest.
            return CameraBody.Aim(position: body.position + 1.2 * body.velocity, forward: body.forward, fovY: body.fovY, focus: body.focusDistance, berth: 0.3 * body.focusDistance)
        }
        // Where the subject is now.
        let region = world.region(shot.key)
        if shot.isTied, let center = center(of: shot, in: world) {
            // Where it will be by now: it has gone on since it was seen.
            let now = center + min(state.time - state.seenAt, 2) * state.drift, error = now - state.anchor
            let wanted = clamped(state.drift + 0.35 * error, to: 0.2 * body.focusDistance)
            state.anchorRate += (wanted - state.anchorRate) * (1 - exp(-dt / 1.5))
        } else {
            state.anchorRate *= exp(-dt / 1.5)
        }
        state.anchor += state.anchorRate * dt
        if shot.key.kind == .body { state.radius += (world.radius - state.radius) * (1 - exp(-dt / 4)) }

        let way = shot.isStaying ? shot.stay : shot.travel, progress = way.length > 0 ? min(shot.along / way.length, 1) : 1
        let tied = shot.isStaying ? 1 : smooth(progress), growth = shot.key.kind == .body ? pow(state.radius / shot.bodyRadius, tied) : 1
        let shift = tied * (state.anchor - shot.anchor), subjectShift = state.anchor - shot.anchor
        shot.wideness += (shot.wanted - shot.wideness) * (1 - exp(-dt / 7))
        func moved(_ point: SIMD3<Double>) -> SIMD3<Double> {
            var point = shot.anchor + (point - shot.anchor) * growth + shift
            if shot.isStaying { point = state.anchor + (point - state.anchor) * shot.wideness }
            return point
        }

        // How fast: by how far away things are.
        let place = way.place(at: shot.along), goal = moved(place.point)
        // Of a tip rather the end itself.
        let gazeShift = shot.isFollowing ? -0.6 * shot.tipOffset : .zero
        let subject = shot.gaze + gazeShift + subjectShift, subjectDistance = simd_distance(body.position, subject)
        let near = world.tree.nearest(to: body.position, within: 60)?.distance ?? 60
        var wanted: Double
        if shot.isStaying {
            wanted = way.length / shot.stayTime
        } else {
            // Slowly past what is near. But out of a cramped place it goes at the pace of what it looks at.
            let isLeaving = shot.room < 0.1 && shot.along < 1.5
            let passing = max(near, 0.1, isLeaving ? 0.5 * body.focusDistance : 0)
            let sight = min(max(subjectDistance, 0.4 * body.focusDistance), 0.7 * world.radius + 0.8 * simd_distance(body.position, world.center), 4.5 * passing)
            wanted = min(shot.pace * sight, shot.stay.length / shot.stayTime + 0.2 * (way.length - shot.along))
        }
        // It does not hurry off to where it is not looking yet, and it waits for the body.
        let lag = simd_distance(goal, body.position), slack = 0.12 * body.focusDistance + 0.05
        wanted *= max(0, 1 - lag / slack * 0.7)
        state.goalSpeed += (wanted - state.goalSpeed) * (1 - exp(-dt / (wanted < state.goalSpeed ? 1.2 : 2.6)))
        shot.along = min(shot.along + state.goalSpeed * dt, way.length)
        shot.elapsed += dt
        if lag > slack { state.stuck += dt } else { state.stuck = max(0, state.stuck - 2 * dt) }

        // What lies ahead may have changed since the way was made.
        if !shot.isStaying {
            let ahead = way.points.count, index = min(Int(progress * Double(ahead)) + 1 + Int(state.time * 60) % 10, ahead - 1)
            shot.travel.yield(at: index, in: world.tree, berth: shot.berth, ends: (max(near, 0.05), shot.stayBerth * 2))
        }

        // What to look at.
        let drift = smooth(min(shot.elapsed / shot.stayTime, 1))
        let look: SIMD3<Double>, focus: Double
        if shot.isStaying {
            let point = moved(shot.gaze + gazeShift + drift * (shot.gazeEnd - shot.gaze))
            (look, focus) = (simd_normalize(point - body.position), simd_distance(point, body.position))
        } else {
            // At last it looks to where the subject is now.
            let to = subject - body.position, distance = max(simd_length(to), 1e-6), last = smooth((progress - 0.7) / 0.28)
            let composed = shot.look(at: progress) ?? (simd_normalize(shot.gazeFrom - body.position), simd_distance(shot.gazeFrom, body.position))
            look = turned(composed.way, toward: to / distance, by: last)
            focus = exp(log(composed.distance) * (1 - last) + log(distance) * last)
        }

        // Where in the picture: off the middle, and with room ahead of what is growing.
        var wantedPlace = shot.place
        if let heading = region?.heading, shot.behaviour == .follow {
            let flat = SIMD2(simd_dot(heading, body.right), simd_dot(heading, body.up))
            wantedPlace = -0.3 * flat
        }
        state.place += (wantedPlace - state.place) * (1 - exp(-dt / 5))
        let share = shot.isStaying ? 1 : smooth((progress - 0.3) / 0.6), half = tan(body.fovY / 2)
        let forward = simd_normalize(look - share * half * (state.place.x * body.right + state.place.y * body.up))

        // If something stands before the subject for long, that is what is in focus.
        var sharp = focus
        let hit = world.tree.cast(from: body.position, along: look, within: focus).limb?.distance ?? focus
        state.hidden += ((hit < 0.55 * focus ? 1 : 0) - state.hidden) * (1 - exp(-dt / 2.5))
        if state.hidden > 0.6 { sharp = max(hit, 0.12 * focus) }
        // And if what stands before it fills much of the picture, wherever, then that.
        watchFront(from: body, before: focus, in: world, for: dt)
        // Also if tissue closes in on it.
        let isDull = near < 0.5 * CameraBody.hardBerth(focus: body.focusDistance) || state.hidden > 0.7 || state.filled > 0.975 || state.filled < 0.03
        state.dull = shot.isStaying && isDull ? state.dull + dt : max(state.dull - 2 * dt, 0)
        let nearness = smooth((state.front - 0.22) / 0.2)
        if nearness > 0 { sharp = exp(log(sharp) + (min(state.frontDepth, log(sharp)) - log(sharp)) * nearness) }

        if !shot.isStaying, shot.along >= way.length * 0.9995 {
            (shot.isStaying, shot.along, shot.elapsed) = (true, 0, 0)
            if let region { state.memory.begin(region, from: body.position, at: state.time) }
        }
        state.shot = shot
        return CameraBody.Aim(position: goal, velocity: state.goalSpeed * place.tangent * growth + tied * state.anchorRate, forward: forward,
                              bank: shot.bank * (shot.isStaying ? 1 : smooth(progress)), fovY: shot.fovY, focus: sharp,
                              berth: shot.isStaying ? shot.stayBerth : min(shot.berth, 0.9 * shot.room + 0.5 * shot.along), lightFloor: shot.lightFloor)
    }

    /// Casts two rays through the picture, each time others, and keeps the mean of what they met.
    private func watchFront(from body: CameraBody, before focus: Double, in world: WorldView, for dt: Double) {
        let half = tan(body.fovY / 2), gain = 1 - exp(-dt / 2 / 1.3)
        for _ in 0..<2 {
            state.rays = (state.rays + 1) % 4096
            // Evenly spread, however many.
            let x = 2 * (0.7548776662466927 * Double(state.rays)).truncatingRemainder(dividingBy: 1) - 1
            let y = 2 * (0.5698402909980532 * Double(state.rays)).truncatingRemainder(dividingBy: 1) - 1
            let way = simd_normalize(body.forward + half * (0.95 * aspect * x * body.right + 0.95 * y * body.up))
            let hits = world.tree.cast(from: body.position, along: way, within: 3 * focus), first = [hits.limb, hits.sheet].compactMap { $0?.distance }.min()
            let hit = first.flatMap { $0 < 0.5 * focus ? $0 : nil }
            state.filled += ((first == nil ? 0 : 1) - state.filled) * gain * 0.6
            state.front += ((hit == nil ? 0 : 1) - state.front) * gain
            if let hit {
                let depth = log(max(hit, 0.05 * focus))
                state.frontDepth += (depth - state.frontDepth) * (state.front < 0.05 ? 1 : 3 * gain)
            }
        }
    }

    private func remember(in world: WorldView, _ body: CameraBody, for dt: Double) {
        state.sinceMemory += dt
        guard state.sinceMemory > 1 else { return }
        let seconds = state.sinceMemory
        state.sinceMemory = 0
        state.memory.forget(for: seconds)
        state.memory.see(body.position + body.focusDistance * body.forward, at: state.time)
        if let shot = state.shot, let region = world.region(shot.key), shot.isStaying {
            state.memory.dwell(on: region, from: body.position, for: seconds, at: state.time)
        }
        if body.focusDistance > 1.6 * world.radius, simd_dot(simd_normalize(world.center - body.position), body.forward) > 0.95 {
            state.memory.seeWhole(world, from: body.position, at: state.time)
        }
    }
}

/// 0 up to 0, 1 from 1 on, and smooth between.
func smooth(_ x: Double) -> Double {
    let x = min(max(x, 0), 1)
    return x * x * (3 - 2 * x)
}

/// The direction a share of the way from one to another, along the shortest arc.
func turned(_ from: SIMD3<Double>, toward to: SIMD3<Double>, by share: Double) -> SIMD3<Double> {
    var axis = simd_cross(from, to)
    let sine = simd_length(axis), angle = atan2(sine, simd_dot(from, to))
    guard angle > 1e-6 else { return to }
    axis = sine > 1e-6 ? axis / sine : perpendicular(to: from)
    return simd_normalize(simd_quatd(angle: angle * share, axis: axis).act(from))
}
