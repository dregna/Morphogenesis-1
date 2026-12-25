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
        /// The same less what the haze takes, and the logarithm of how far what is in view is on the whole.
        var clear = 0.5, depth = 0.0
        /// What it looks at instead of what was planned, because there was only water in view: a place once chosen, and kept.
        var refuge: SIMD3<Double>?
        /// The search for it: how many directions have been tried in this round, and the best place so far with its worth.
        var tried = 0, found: SIMD3<Double>?, foundWorth = 0.0, foundIsPlanned = false
        /// How far it has come in thinking and not yet used, and how many points of its way it has looked after.
        var thought = 0.0, tended = 0
        /// How fast it goes on, as a share of the distance in focus, and the slow wandering of its gaze while that is little.
        var pace = 0.05, sway = 0.0, swayAngle = 0.0
        /// How long it has made no headway.
        var stuck = 0.0
        var insideUntil = -1.0, insideSince = -600.0, hasBeenInside = false
        var isOrdered = false, holdsWhole = false
        /// How fast the body grows. Nil in states that were saved before there was this.
        var growth: Growth?
        var speed = 1.0
        var sinceMemory = 0.0
    }

    private(set) var state: State
    /// How fast it lives: 1 is its natural pace. Changes take effect gradually. Kept within 0.1 to 4.
    public var speed = 1.0
    /// Width of the picture over its height, by which it composes.
    /// What no picture can have is ignored.
    public var aspect = 16.0 / 9 {
        didSet { if !ViewScout.isSound(aspect: aspect) { aspect = oldValue } }
    }
    private let seed: UInt64
    /// Whether it has gone on from a save and not yet seen whether that suits the world.
    private var isUnproven = false

    public init(seed: UInt64) {
        self.seed = seed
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
    /// Whether it has arrived where it shows the whole body, as the user asked.
    public var isShowingWhole: Bool { state.shot.map { $0.isStaying && $0.isOrdered == true } ?? false }
    public var isStaying: Bool { state.shot?.isStaying ?? false }
    /// Direction toward the key light, for the renderer.
    public var light: SIMD3<Double> { state.body?.light ?? CameraBody.usualLight }
    /// For handing over to the user: `ManualCamera(taking: director.body)`.
    public var body: CameraBody? { state.body }
    /// Seconds of its own time so far.
    public var time: Double { state.time }

    /// For the `TemporalDirector`.
    public func observation(of world: WorldView) -> Observation {
        Observation(behaviour: movement, scale: (state.body?.focusDistance ?? world.span) / world.span, bodyRadius: world.radius,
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
    static let stateVersion = 3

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
        guard let data, let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == Self.stateVersion, saved.state.isSound else { return }
        state = saved.state
        speed = state.speed
        isUnproven = true
    }

    // MARK: Moving

    /// Longer than this a frame cannot have taken: after a stall it goes on from where it was.
    static let longestFrame = 0.1

    /// Moves on by `dt` real seconds and says where the camera is now. Costs some tens of microseconds. `world` may be
    /// seconds old; hand over a new one whenever there is one.
    public func update(world: WorldView, dt: Double) -> CameraPose {
        if isUnproven {
            isUnproven = false
            if !state.suits(world) { state = State(random: RandomStream(seed: seed, label: "camera")) }
        }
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
        think(in: world, body, for: dt)
        let aim = lead(body, in: world, for: dt)
        body.follow(aim, in: world, for: dt)
        state.body = body
        remember(in: world, body, for: dt)
        return body.pose
    }

    private func begin(in world: WorldView) {
        let turn = state.random.range(0, 2 * .pi), direction = simd_normalize(SIMD3(cos(turn), state.random.range(0.05, 0.35), sin(turn)))
        let scout = ViewScout(world: world, aspect: aspect), view = scout.whole(from: direction, fovY: 0.6, share: 1)
        state.body = CameraBody(position: view.eye, forward: view.subject - view.eye, fovY: 0.6, focusDistance: simd_distance(view.eye, view.subject))
        (state.anchor, state.radius, state.tick) = (world.center, world.radius, world.tick)
        state.memory.seeWhole(world, from: view.eye, at: state.time)
        // It first looks at what there is.
        let berth = 0.3 * world.radius, side = state.random.unit() < 0.5 ? 1.0 : -1.0
        let points = (0...10).map { view.subject + simd_quatd(angle: side * 0.07 * Double($0), axis: SIMD3(0, 1, 0)).act(view.eye - view.subject) * (1 - 0.012 * Double($0)) }
        var shot = Shot(behaviour: .establish, key: .body, limb: 0, what: "the whole organism", why: "to see what there is", travel: Route([view.eye]), stay: Route(points),
                        pace: 0.05, stayTime: 20, gazeFrom: view.subject, gaze: view.subject, gazeEnd: view.subject, fovY: 0.6, bank: 0, place: SIMD2(0.05, 0) - Planner.balance(of: scout.picture(from: view.eye, toward: view.subject, fovY: 0.6).mass),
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
        // When the lead passes on it looks at what it looks at for only as long as it takes to think of a way there.
        if shot.isStaying, shot.isOrdered != true, !state.holdsWhole, world.region(shot.key)?.isPassing != true,
           world.regions.contains(where: { state.memory.awaits($0) }) {
            shot.stayTime = min(shot.stayTime, max(shot.elapsed + Self.forethought, 1))
        }
        shot.barrier = barrier(on: shot, from: shot.along, in: world)
        state.shot = shot
        // Nor may the next way be barred before it has been begun.
        if let plan = state.plan, plan.stage == .ready || plan.stage == .gaze, let next = plan.shot, barrier(on: next, from: 0, in: world) != nil {
            state.plan = .detour(of: next, by: .zero)
            state.plan?.isOrdered = plan.isOrdered
        }
    }

    /// How much of what its subject has done since it was planned a shot goes along with. A newborn soon outgrows any view of
    /// it that does not go along from the first.
    private func tie(of shot: Shot, at progress: Double) -> Double {
        if shot.isStaying { return 1 }
        let early = shot.key.kind == .body ? WorldView.loneliness(ofRadius: shot.bodyRadius) * smooth(shot.elapsed / 8) : 0
        return max(smooth(progress), early)
    }

    /// Where a point of a shot's way is by now, a share `progress` along it: the subject has moved, and the body has grown.
    private func moved(_ point: SIMD3<Double>, of shot: Shot, at progress: Double) -> SIMD3<Double> {
        let tied = tie(of: shot, at: progress), growth = shot.key.kind == .body ? pow(WorldView.widening(from: shot.bodyRadius, to: state.radius), tied) : 1
        let point = shot.anchor + (point - shot.anchor) * growth + tied * (state.anchor - shot.anchor)
        if shot.isStaying { return state.anchor + (point - state.anchor) * shot.wideness }
        // To where all of it will be in view, not where it would have been.
        return shot.showsAll ? state.anchor + (point - state.anchor) * pow(shot.wideness, smooth(progress)) : point
    }

    /// How far along its way tissue lies across it or so near that the camera could not pass, if anywhere beyond `start`.
    private func barrier(on shot: Shot, from start: Double, in world: WorldView) -> Double? {
        let way = shot.isStaying ? shot.stay : shot.travel, isBegun = state.shot?.key == shot.key && shot.elapsed > 0
        guard way.length > 0 else { return nil }
        // One that has not begun is where it was planned.
        func place(_ point: SIMD3<Double>, _ s: Double) -> SIMD3<Double> { isBegun ? moved(point, of: shot, at: s / way.length) : point }
        var last = place(way.place(at: start).point, start), passed = start
        for index in way.index(beyond: start)..<way.points.count {
            let s = way.length(to: index), next = place(way.points[index], s), step = next - last, length = simd_length(step)
            guard length > 1e-9 else { continue }
            let hits = world.tree.cast(from: last, along: step / length, within: length)
            if hits.limb != nil || hits.sheet != nil { return passed }
            let focus = shot.isStaying ? simd_distance(next, shot.gaze) : shot.look(at: s / way.length)?.distance ?? 1
            // Out of a cramped place it has a way of its own.
            if s - start > 1.5, let near = world.tree.nearest(to: next, within: 0.6 * CameraBody.hardBerth(focus: focus), padded: false), near.distance < 0.6 * CameraBody.hardBerth(focus: focus) { return passed }
            (last, passed) = (next, s)
        }
        return nil
    }

    /// Where the middle of the subject is, as far as that is known.
    private func center(of shot: Shot, in world: WorldView) -> SIMD3<Double>? {
        shot.isFollowing ? world.tip(of: shot.limb).map { $0 + shot.tipOffset } : world.region(shot.key)?.center
    }

    /// Whether it is time to look for something else, and if so a little of that.
    private func think(in world: WorldView, _ body: CameraBody, for dt: Double) {
        if let shot = state.shot, let plan = state.plan, !plan.isOrdered || plan.isDetour, !shot.isStaying, !isEnding(shot) {
            // What held it up on its way has passed.
            state.plan = nil
        }
        if state.plan == nil {
            guard state.isOrdered || state.shot.map({ isEnding($0) }) ?? true else { return }
            if let shot = state.shot, !shot.isStaying, !shot.isLost, shot.barrier != nil, state.dull < 3, !state.isOrdered {
                state.plan = .detour(of: shot, by: state.anchor - shot.anchor)
                // By whatever way it gets there, it is what the user asked for.
                state.plan?.isOrdered = shot.isOrdered == true
            } else {
                // What was asked for and could not be reached is still asked for.
                state.plan = Plan(isOrdered: state.isOrdered || state.holdsWhole || state.shot.map { $0.isOrdered == true && !$0.isStaying } ?? false)
            }
            state.thought = 0
        }
        guard var plan = state.plan else { return }
        // By its own time and not by frames, so that it has done when it must. Faster if it is held up.
        let isLate = state.shot.map { $0.isStaying && $0.elapsed > $0.stayTime } ?? false
        let isPressed = isLate || state.shot.map { !$0.isStaying || $0.isLost || state.stuck > 1.5 } ?? true
        state.thought = min(state.thought + dt * (isPressed ? 60 : 40), isLate ? 8 : 4)
        while plan.stage != .ready, state.thought >= 1 {
            state.thought -= 1
            let planner = Planner(world: world, scout: ViewScout(world: world, aspect: aspect), body: body, memory: state.memory, grammar: state.grammar,
                                  time: state.time, insideUntil: state.insideUntil, hasBeenInside: state.hasBeenInside)
            planner.step(&plan, &state.random)
        }
        state.plan = plan
        guard plan.stage == .ready, let shot = plan.shot, state.shot.map({ isOver($0) }) ?? true || plan.isOrdered && state.isOrdered else { return }
        if !plan.isOrdered, !plan.isDetour, world.region(shot.key)?.isPassing != true, let sought = plan.sought {
            // It looked for a view of a passing, and found none.
            for region in world.regions where sought.contains(region.key) && state.memory.awaits(region) { state.memory.miss(region.key) }
        }
        begin(shot, in: world, body, isDetour: plan.isDetour)
    }

    /// Seconds before the end of a stay at which it begins to think about the next movement.
    private static let forethought = 11.0

    private func isEnding(_ shot: Shot) -> Bool {
        if shot.isLost || state.stuck > 1.5 || isDull(shot, for: 3) || shot.barrier != nil { return true }
        return shot.isStaying ? shot.elapsed > shot.stayTime - Self.forethought : shot.elapsed > 300
    }

    /// Whether there has been nothing to see for so long. A movement is first given time to turn to where there is something.
    private func isDull(_ shot: Shot, for seconds: Double) -> Bool {
        // On its way into a hall or a curl it passes close by much that hides the view for a moment.
        let patience = !shot.isStaying && state.clear > 0.12 && (shot.key.kind == .vault || shot.key.kind == .coil) ? 2.5 : 1
        return state.dull > patience * seconds && (shot.isStaying || shot.elapsed > 16)
    }

    private func isOver(_ shot: Shot) -> Bool {
        if shot.isLost || state.stuck > 4 || isDull(shot, for: 6) || shot.barrier != nil { return true }
        return shot.isStaying ? shot.elapsed >= shot.stayTime : shot.elapsed > 300
    }

    private func begin(_ next: Shot, in world: WorldView, _ body: CameraBody, isDetour: Bool) {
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
        shot.barrier = barrier(on: shot, from: 0, in: world)
        (state.shot, state.plan, state.stuck, state.hidden) = (shot, nil, 0, 0)
        state.dull = 0
        if shot.key.kind == .body { state.isOrdered = false }
        // The same movement goes on.
        if isDetour { return }
        state.grammar.record(shot.behaviour, at: state.time)
        state.hasBeenInside = state.hasBeenInside && shot.key.kind != .body
        if state.insideUntil > 0, state.time >= state.insideUntil { (state.insideUntil, state.hasBeenInside) = (-1, true) }
        // Now and then it goes in to stay for some minutes, until it no longer knows how large everything is.
        if shot.behaviour == .traverse, state.insideUntil < 0, state.time - state.insideSince > 500, !state.holdsWhole, state.random.unit() < 0.7 {
            state.insideUntil = state.time + state.random.range(200, 380)
            state.insideSince = state.insideUntil
        }
    }

    /// Moves the goal along its way, and says what the body should do.
    private func lead(_ body: CameraBody, in world: WorldView, for dt: Double) -> CameraBody.Aim {
        guard var shot = state.shot else {
            // Taken over from someone, with nothing in mind yet: it slows down to a gentle drift.
            let drift = 0.02 * body.focusDistance * body.right
            return CameraBody.Aim(position: body.position + 1.2 * body.velocity, velocity: drift, forward: body.forward, fovY: body.fovY, focus: body.focusDistance, berth: 0.3 * body.focusDistance)
        }
        // Where the subject is now.
        let region = world.region(shot.key), showsAll = shot.isStaying && shot.isOrdered == true
        var pace = state.growth ?? Growth()
        pace.see(world, after: dt)
        state.growth = pace
        let before = (radius: state.radius, wideness: shot.wideness)
        if shot.isTied, let center = center(of: shot, in: world) {
            // Where it will be by now: it has gone on since it was seen.
            let now = center + min(state.time - state.seenAt, 2) * state.drift, error = now - state.anchor
            let wanted = clamped(state.drift + 0.35 * error, to: 0.2 * body.focusDistance)
            state.anchorRate += (wanted - state.anchorRate) * (1 - exp(-dt / 1.5))
        } else {
            state.anchorRate *= exp(-dt / 1.5)
        }
        state.anchor += state.anchorRate * dt
        if shot.key.kind == .body { state.radius += (world.radius - state.radius) * (1 - exp(-dt / (world.isYoung ? 1.5 : 4))) }

        let way = shot.isStaying ? shot.stay : shot.travel, progress = way.length > 0 ? min(shot.along / way.length, 1) : 1
        let tied = tie(of: shot, at: progress), growth = shot.key.kind == .body ? pow(WorldView.widening(from: shot.bodyRadius, to: state.radius), tied) : 1
        let subjectShift = state.anchor - shot.anchor
        if shot.showsAll {
            // It has grown since, or the window has another form. And it will have grown by the time the eye is there.
            let growth = WorldView.widening(from: shot.bodyRadius, to: state.radius)
            func here(_ point: SIMD3<Double>) -> SIMD3<Double> { shot.anchor + (point - shot.anchor) * growth + subjectShift }
            let middle = here(shot.gaze), offset = here(shot.stay.place(at: shot.isStaying ? shot.along : 0).point) - middle, distance = max(simd_length(offset), 1e-6)
            let needed = Planner.wholeView(of: world, aspect: aspect, fovY: body.fovY).distance(from: middle, to: offset / distance) / distance
            shot.wanted = min(max(needed * pace.ahead(by: 2.5).factor, 1), Shot.widest)
        }
        shot.wideness += (shot.wanted - shot.wideness) * (1 - exp(-dt / (shot.showsAll && shot.wanted > shot.wideness ? 2 : 7)))

        // How fast: by how far away things are.
        let place = way.place(at: shot.along), goal = moved(place.point, of: shot, at: progress)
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
        // Up to what bars its way it goes ever more slowly.
        if let barrier = shot.barrier { wanted = min(wanted, 0.3 * max(barrier - 2 * CameraBody.hardBerth(focus: body.focusDistance) - shot.along, 0)) }
        // It does not hurry off to where it is not looking yet, and it waits for the body.
        let lag = simd_distance(goal, body.position), slack = 0.12 * body.focusDistance + 0.05
        wanted *= max(0, 1 - lag / slack * 0.7)
        // Nor faster than its gaze can follow, or it would look past everything.
        if !shot.isStaying, let ahead = state.refuge.map({ simd_normalize($0 - body.position) }) ?? shot.look(at: progress)?.way {
            wanted *= 1 - 0.95 * smooth((acos(min(max(simd_dot(ahead, body.forward), -1), 1)) - 0.2) / 0.4)
        }
        state.goalSpeed += (wanted - state.goalSpeed) * (1 - exp(-dt / (wanted < state.goalSpeed ? 1.2 : 2.6)))
        shot.along = min(shot.along + state.goalSpeed * dt, way.length)
        shot.elapsed += dt
        // While it draws back from what grows it is not held up, only behind.
        if lag > slack, !shot.showsAll || simd_length(body.velocity) < 0.03 * body.focusDistance { state.stuck += dt } else { state.stuck = max(0, state.stuck - 2 * dt) }

        // What lies ahead may have changed since the way was made.
        if !shot.isStaying {
            state.tended = (state.tended + 1) % 10
            let index = min(way.index(beyond: shot.along) + state.tended, way.points.count - 1), point = way.points[index]
            shot.travel.yield(at: index, in: world.tree, berth: shot.berth, ends: (max(near, 0.05), shot.stayBerth * 2),
                              shift: moved(point, of: shot, at: way.length(to: index) / max(way.length, 1e-9)) - point)
        }

        // What to look at.
        // Into a vault its gaze rises for the first two thirds, and then rests there.
        let drift = smooth(min(shot.elapsed / (shot.key.kind == .vault ? 0.66 * shot.stayTime : shot.stayTime), 1))
        var look: SIMD3<Double>, focus: Double, isArriving = true
        if shot.isStaying {
            let point = moved(shot.gaze + gazeShift + drift * (shot.gazeEnd - shot.gaze), of: shot, at: 1)
            // The gaze comes some two seconds behind while it goes around. That is as good as any other picture, but not if all of the body has to be in it.
            let eye = showsAll ? body.position + body.velocity / 0.55 : body.position
            (look, focus) = (simd_normalize(point - eye), simd_distance(point, body.position))
        } else {
            // At last it looks to where the subject is now.
            let to = subject - body.position, distance = max(simd_length(to), 1e-6)
            // A newborn it keeps in view all the way: there is nothing else, and it outgrows whatever was composed.
            let last = max(smooth((shot.sense(at: progress) - 0.8) / 0.16), shot.key.kind == .body ? WorldView.loneliness(ofRadius: shot.bodyRadius) : 0)
            let composed = shot.look(at: progress) ?? (simd_normalize(shot.gazeFrom - body.position), simd_distance(shot.gazeFrom, body.position))
            look = turned(composed.way, toward: to / distance, by: last)
            focus = exp(log(composed.distance) * (1 - last) + log(distance) * last)
            isArriving = last > 0.5
        }
        // A stay with little to see is cut short, unless it is still on its way nearer to a great web.
        let isNearing = shot.isStaying && region?.isGreatWeb == true && shot.wideness > shot.wanted + 0.05
        if shot.isStaying, !isNearing, state.dull > 2 || state.refuge != nil { shot.stayTime = min(shot.stayTime, shot.elapsed + 4) }
        let wasElsewhere = state.refuge != nil
        seekRefuge(from: body, instead: look, at: shot.isStaying ? focus...focus : nil, isArriving: isArriving,
                   unless: isNearing || showsAll || world.isNewborn || state.holdsWhole || isArriving && state.dull < 2 && simd_dot(look, body.forward) > 0.75, in: world)
        if let refuge = state.refuge { (look, focus) = (simd_normalize(refuge - body.position), max(simd_distance(refuge, body.position), CameraBody.Limits.nearestFocus)) }

        // Only now it has come to what it went to see.
        if shot.isStaying, wasElsewhere, state.refuge == nil, let region, state.memory.visit(region.key)?.lastTime ?? -1e12 < state.time - shot.elapsed - 0.001 {
            state.memory.begin(region, from: body.position, at: state.time)
        }

        // A small thing before the haze it looks at from nearer.
        if shot.isStaying, shot.key.kind == .tip || shot.key.kind == .limb, state.clear < 0.11, !world.isNewborn { shot.wanted = min(shot.wanted, 0.65) }

        // Where in the picture: off the middle, and with room ahead of what is growing.
        var wantedPlace = shot.place
        if let heading = region?.heading, shot.behaviour == .follow {
            let flat = SIMD2(simd_dot(heading, body.right), simd_dot(heading, body.up))
            wantedPlace = -0.3 * flat
        }
        state.place += (wantedPlace - state.place) * (1 - exp(-dt / 5))
        let share = shot.isStaying ? 1 : smooth((shot.sense(at: progress) - 0.4) / 0.55), half = tan(body.fovY / 2)
        // Movement never quite stops: where it can hardly go on, its gaze wanders in a slow circle.
        state.pace += (simd_length(body.velocity) / body.focusDistance - state.pace) * (1 - exp(-dt))
        state.sway += (smooth((0.014 - state.pace) / 0.006) - state.sway) * (1 - exp(-dt / 0.8))
        state.swayAngle = (state.swayAngle + 0.26 * state.sway.squareRoot() * dt).truncatingRemainder(dividingBy: 2 * .pi)
        let sway = (showsAll ? 0.02 * min(aspect, 1) : 0.055) * state.sway * (cos(state.swayAngle) * body.right + sin(state.swayAngle) * body.up)
        let forward = simd_normalize(look - share * half * (state.place.x * body.right + state.place.y * body.up) + sway)

        // If something stands before the subject for long, that is what is in focus.
        var sharp = focus
        let hit = world.tree.cast(from: body.position, along: look, within: focus).limb?.distance ?? focus
        state.hidden += ((hit < 0.55 * focus ? 1 : 0) - state.hidden) * (1 - exp(-dt / 2.5))
        if state.hidden > 0.6 { sharp = max(hit, 0.12 * focus) }
        // And if what stands before it fills much of the picture, wherever, then that.
        watchFront(from: body, before: focus, in: world, for: dt)
        // Also if tissue closes in on it, if what stands before it takes up much of the picture, or if all lies in the haze.
        let isCramped = near < 0.5 * CameraBody.hardBerth(focus: body.focusDistance)
        // But the skin of a stout limb is to fill the picture.
        let isWall = shot.key.kind == .skin && isArriving
        let isDull = shot.isOrdered != true && !world.isNewborn && (shot.isStaying && (isCramped || state.hidden > 0.7 && region?.isWithin != true) || state.front > 0.4 || state.filled > 0.975 && !isWall || !isNearing && state.clear < (isArriving ? 0.09 : 0.04))
        state.dull = isDull ? state.dull + dt : max(state.dull - 2 * dt, 0)
        let nearness = smooth((state.front - 0.22) / 0.2)
        // If all that is in view lies in the haze behind what should be in focus, then rather that.
        let far = smooth((0.16 - state.clear) / 0.1)
        if far > 0, !shot.isStaying, state.depth > log(sharp) { sharp = exp(log(sharp) + (min(state.depth, log(sharp) + 2.5) - log(sharp)) * far) }
        if nearness > 0 { sharp = exp(log(sharp) + (min(state.frontDepth, log(sharp)) - log(sharp)) * nearness) }

        if !shot.isStaying, shot.along >= way.length * 0.9995 {
            (shot.isStaying, shot.along, shot.elapsed) = (true, 0, 0)
            if let region, state.refuge == nil { state.memory.begin(region, from: body.position, at: state.time) }
            if let region, region.isGreatWeb {
                (shot.wanted, state.dull) = (approach(to: region, on: shot, in: world), 0)
                // If there is no way nearer, it stays no longer than its way along the web lets it move.
                if shot.wanted > 0.95 { shot.stayTime = min(shot.stayTime, Shot.longestStay(on: shot.stay, at: subjectDistance)) }
            }
        }
        state.shot = shot
        var drawingBack = SIMD3<Double>.zero
        if shot.showsAll {
            let further = tied * log(WorldView.widening(from: before.radius, to: state.radius)) + (shot.isStaying ? 1 : smooth(progress)) * log(shot.wideness / before.wideness)
            drawingBack = max(further, 0) / dt * (goal - state.anchor)
        }
        return CameraBody.Aim(position: goal, velocity: state.goalSpeed * place.tangent * growth + tied * state.anchorRate + drawingBack, forward: forward,
                              bank: shot.bank * (shot.isStaying ? 1 : smooth(progress)), fovY: shot.fovY, focus: sharp,
                              berth: shot.isStaying ? shot.stayBerth : min(shot.berth, 0.9 * shot.room + 0.5 * shot.along), lightFloor: shot.lightFloor)
    }

    /// How near a stay may go to a great web, as a share of how far it was planned: until what the limbs leave open of it
    /// takes up some two fifths of the height, if the way there is free.
    private func approach(to web: Region, on shot: Shot, in world: WorldView) -> Double {
        let half = tan(shot.fovY / 2) * simd_distance(shot.stay.place(at: 0).point, shot.gaze), wish = min(max(1.3 * web.size / half, 0.4), 1)
        for step in 0..<6 {
            let share = wish + (1 - wish) * Double(step) / 6
            let isFree = shot.stay.points.allSatisfy { point in
                let from = point + state.anchor - shot.anchor, to = state.anchor + (from - state.anchor) * share, length = simd_distance(from, to)
                guard length > 1e-9 else { return true }
                let berth = 2 * CameraBody.hardBerth(focus: simd_distance(to, state.anchor))
                if let near = world.tree.nearest(to: to, within: berth), near.distance < berth { return false }
                let hits = world.tree.cast(from: from, along: (to - from) / length, within: length)
                return hits.limb == nil && hits.sheet == nil
            }
            if isFree { return share }
        }
        return 1
    }

    /// While there is little but water in view, it looks around, one direction in each frame, and turns to where there is
    /// something, rather near than far around, since it turns slowly. That place it keeps in view until what was planned
    /// shows about as much, or, when it arrives, anything.
    private func seekRefuge(from body: CameraBody, instead planned: SIMD3<Double>, at focus: ClosedRange<Double>?, isArriving: Bool, unless isNeedless: Bool, in world: WorldView) {
        let scout = ViewScout(world: world, aspect: aspect), depths = 0.5...max(1.5 * world.radius, 1), off = acos(min(max(simd_dot(planned, body.forward), -1), 1))
        func picture(_ way: SIMD3<Double>, _ depths: ClosedRange<Double>) -> ViewScout.Picture {
            scout.picture(from: body.position, toward: body.position + way, fovY: body.fovY, columns: 6, rows: 4, depths: depths)
        }
        if !isNeedless, state.refuge == nil, state.tried == 0 {
            // Now and then it sees whether there will be anything in a moment.
            guard state.rays % 16 < 2, picture(turned(body.forward, toward: planned, by: min(0.2 / max(off, 1e-6), 1)), focus ?? depths).clear < 0.1 else { return }
        }
        guard !isNeedless else {
            (state.refuge, state.found, state.tried, state.foundIsPlanned) = (nil, nil, 0, false)
            return
        }
        let ring = [(0.5, 6), (1.0, 8), (1.7, 8), (2.4, 6)], index = state.tried
        // First what was planned, then what it has, then all around.
        var way: SIMD3<Double>? = planned, bonus = isArriving ? 1 : state.refuge == nil ? 0.15 : 0.35
        if index == 1 {
            (way, bonus) = (state.refuge.map { simd_normalize($0 - body.position) }, 0.25)
        } else if index > 1 {
            var place = index - 2, turn = 0
            while place >= ring[turn].1 { (place, turn) = (place - ring[turn].1, turn + 1) }
            let angle = 2 * .pi * (Double(place) + 0.5 * Double(turn)) / Double(ring[turn].1), out = cos(angle) * body.right + sin(angle) * body.up
            (way, bonus) = (cos(ring[turn].0) * body.forward + sin(ring[turn].0) * out, 0)
            if abs(way!.y) > 0.85 { way = nil }
        }
        if let way {
            let picture = picture(way, index == 0 ? focus ?? depths : depths)
            let clear = picture.clear - picture.blocked, worth = min(clear / 0.4, 1) - 0.5 * acos(min(max(simd_dot(way, body.forward), -1), 1)) + bonus
            if clear > 0.12, let depth = picture.depth, state.found == nil || worth > state.foundWorth {
                (state.found, state.foundWorth) = (body.position + max(exp(depth), 0.5) * way, worth)
                state.foundIsPlanned = index == 0
            }
        }
        state.tried += 1
        guard state.tried == 30 else { return }
        if state.foundIsPlanned || state.found != nil { state.refuge = state.foundIsPlanned ? nil : state.found }
        (state.tried, state.found, state.foundIsPlanned) = (0, nil, false)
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
            let hits = world.tree.cast(from: body.position, along: way, within: max(12 * focus, 60)), first = [hits.limb, hits.sheet].compactMap { $0?.distance }.min()
            let hit = first.flatMap { $0 < 0.5 * focus ? $0 : nil }
            if let first { state.depth += (log(max(first, 0.05)) - state.depth) * gain }
            state.filled += ((first == nil ? 0 : 1) - state.filled) * gain * 0.6
            state.clear += ((first.map { ViewScout.clearness(at: $0 / body.focusDistance) } ?? 0) - state.clear) * gain * 0.6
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
        if let shot = state.shot, let region = world.region(shot.key), shot.isStaying, state.refuge == nil {
            state.memory.dwell(on: region, from: body.position, for: seconds, at: state.time)
        }
        if body.focusDistance > 1.3 * world.radius, simd_dot(simd_normalize(world.center - body.position), body.forward) > 0.95 {
            state.memory.seeWhole(world, from: body.position, at: state.time)
        }
    }
}

extension Director.State {
    /// Whether every number is one that it could have come to by itself, so that all can be reckoned with.
    var isSound: Bool {
        let times = -1e12...1e12, shares = -1e-6...1.000001, spans = 0...1e6
        return (body?.isSound ?? true) && (shot?.isSound ?? true) && (plan?.isSound ?? true) && memory.isSound && grammar.isSound && (growth?.isSound ?? true)
            && (0...1e12).contains(time) && [seenAt, insideUntil, insideSince].allSatisfy(times.contains) && (0.05...4).contains(speed) && (0.5...1e5).contains(radius)
            && [hidden, front, filled, clear, sway].allSatisfy(shares.contains) && [dull, stuck, sinceMemory].allSatisfy(spans.contains) && (0...8).contains(thought)
            && (0...1e4).contains(goalSpeed) && abs(frontDepth) < 20 && abs(depth) < 20 && (0...4096).contains(rays) && (0...10).contains(tended) && (0...100).contains(pace) && (0...7).contains(swayAngle)
            && simd_length(place) < 3 && simd_length(drift) < 5.01 && isPlace(anchor) && simd_length(anchorRate) < 1e4 && [seen, refuge, found].allSatisfy { $0.map(isPlace) ?? true } && (0..<30).contains(tried) && abs(foundWorth) < 10
    }

    /// Whether it belongs to this organism, or to one like it: all that it goes by is near, and it does not stand in tissue.
    func suits(_ world: WorldView) -> Bool {
        guard let body else { return true }
        // The hand of the user may have led it as far out as it goes. Of itself it would never go there.
        let shots = [shot, plan?.shot].compactMap { $0 }, ways = [body.position] + shots.flatMap { $0.travel.points }
        let goals = [anchor] + shots.flatMap { $0.stay.points + [$0.anchor, $0.gaze, $0.gazeEnd] }
        // A newborn is looked at from further away, for its size.
        let size = max(world.radius, world.remoteness / 4)
        func areWithin(_ places: [SIMD3<Double>], _ radii: Double) -> Bool { places.allSatisfy { simd_distance($0, world.center) < radii * size } }
        // From out there it may even have looked away from the body, as far as it can focus.
        return areWithin(ways, 1.1 * ManualCamera.furthest) && areWithin(shots.map(\.gazeFrom), 2.2 * ManualCamera.furthest) && areWithin(goals, 5) && body.focusDistance < 2 * ManualCamera.furthest * size
            && world.distance(to: body.position, within: 1) ?? 1 > 0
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
