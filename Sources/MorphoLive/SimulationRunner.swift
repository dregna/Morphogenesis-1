import Dispatch
import Foundation
import MorphoCamera
import MorphoCore
import MorphoRender

/// Lets one organism live on a queue of its own, and hands out what others need in order to show it, to look at it and to
/// save it. Nobody else ever touches the organism.
///
/// It is told how many steps to have taken and never how to take them: whatever the frame rate, the camera or the quality,
/// the same number of steps gives the same organism.
public final class SimulationRunner: @unchecked Sendable {
    /// What changes in the scene from one state of the organism to a later one.
    public struct Update: Sendable {
        /// The steps taken at the former state, and at the latter.
        public let from: Int, to: Int
        public let delta: SceneDelta
    }

    /// All that is needed for the first picture of a life.
    public struct Arrival: Sendable {
        public let runner: SimulationRunner
        public let scene: Update
        public let world: WorldView
    }

    /// Seconds of work so far, and how often.
    public struct Costs: Equatable, Sendable {
        public var steps = 0.0, updates = 0.0, looks = 0.0, worlds = 0.0, freezes = 0.0, reports = 0.0
        /// The longest that the queue was busy with one update and its steps.
        public var longestUpdate = 0.0
        public var stepCount = 0, updateCount = 0, lookCount = 0, freezeCount = 0, reportCount = 0
    }

    private struct State {
        var tick: Int
        var goal = 0, stepsPerUpdate = 1
        var updates: [Update] = []
        var world: WorldView?
        var isWorking = false, isThinking = false, hasToLook = false, hasToStartOver = false, isStopped = false
        var costs = Costs()
    }

    /// The same as in the saves of this life.
    public let life: UUID
    public let seed: UInt64
    public let timeStep: Double
    private let organism: Organism
    private let builder = SceneBuilder(), observer = WorldObserver()
    private let queue = DispatchQueue(label: "morphogenesis.organism", qos: .userInitiated)
    private let thinking = DispatchQueue(label: "morphogenesis.world", qos: .userInitiated)
    private let lock = NSLock()
    private var state: State
    /// Updates that may wait to be fetched. Nobody fetches them any more if there are so many.
    private static let mostWaiting = 16

    /// From now on nobody else may use the organism.
    public init(organism: Organism, life: UUID) {
        (self.organism, self.life, seed, timeStep) = (organism, life, organism.config.seed, organism.config.timeStep)
        state = State(tick: organism.tick)
    }

    /// Steps that the organism has taken.
    public var tick: Int { lock.withLock { state.tick } }
    public var costs: Costs { lock.withLock { state.costs } }

    /// Makes the whole scene and the first look, which takes some hundred milliseconds. Once, before all else.
    public func arrive() -> Arrival {
        queue.sync {
            let delta = builder.delta(from: organism)
            return Arrival(runner: self, scene: Update(from: organism.tick, to: organism.tick, delta: delta), world: WorldView(observer.look(at: organism)))
        }
    }

    /// Lets the organism live until it has taken `goal` steps, with an update of the scene after every few.
    public func live(until goal: Int, stepsPerUpdate: Int) {
        change {
            $0.goal = max($0.goal, goal)
            $0.stepsPerUpdate = max(stepsPerUpdate, 1)
        }
    }

    /// Asks for a new look at the organism, for `takeWorld`.
    public func look() { change { $0.hasToLook = true } }

    /// The updates since the last call, in order.
    public func takeUpdates() -> [Update] {
        let updates = lock.withLock {
            defer { state.updates = [] }
            return state.updates
        }
        if !updates.isEmpty { change { _ in } }
        return updates
    }

    /// The latest look, once.
    public func takeWorld() -> WorldView? {
        lock.withLock {
            defer { state.world = nil }
            return state.world
        }
    }

    /// The next update replaces the whole scene. For when the renderer has lost it.
    public func startOver() {
        change {
            $0.hasToStartOver = true
            $0.updates = []
        }
    }

    /// Hands over everything about the organism as it is now, and the records of branches that have retired since the last time. `then` is
    /// called on the organism's queue and should go elsewhere for all that takes time.
    public func freeze(note: String = "", camera: Data?, render: Data?, then: @escaping (FrozenSave, [ArchivedBranch]) -> Void) {
        queue.async { [self] in
            let start = DispatchTime.now()
            let frozen = SaveFile(organism: organism, life: life, camera: camera, render: render).frozen(note: note), records = organism.drainArchive()
            lock.withLock {
                state.costs.freezes += start.seconds
                state.costs.freezeCount += 1
            }
            then(frozen, records)
        }
    }

    /// The steps taken and `Organism.stateDigest`, on the organism's queue.
    public func digest(then: @escaping (Int, UInt64) -> Void) { queue.async { [self] in then(organism.tick, organism.stateDigest()) } }

    /// What is to be known about the organism now. Reads, and changes nothing. `then` is called on the organism's queue.
    public func report(then: @escaping (BodyReport) -> Void) {
        queue.async { [self] in
            let start = DispatchTime.now(), report = BodyReport(of: organism)
            lock.withLock {
                state.costs.reports += start.seconds
                state.costs.reportCount += 1
            }
            then(report)
        }
    }

    /// The way from this branch back to the seed. Empty if it is gone. Reads, and changes nothing.
    public func trace(_ branch: BranchID, then: @escaping ([Ancestor]) -> Void) { queue.async { [self] in then(Ancestor.line(of: branch, in: organism)) } }

    /// Whether everything that it was asked for is done, so that what comes of it does not depend on who is faster.
    public var isAtRest: Bool { lock.withLock { !state.isWorking && !state.isThinking && Self.next(state) == nil } }

    /// The organism takes no further step. It can still be saved.
    public func stop() { lock.withLock { state.isStopped = true } }

    // MARK: Work

    private enum Task { case steps(Int), look, wholeScene }

    private func change(_ body: (inout State) -> Void) {
        let begins = lock.withLock { () -> Bool in
            body(&state)
            guard !state.isWorking, Self.next(state) != nil else { return false }
            state.isWorking = true
            return true
        }
        if begins { queue.async { self.work() } }
    }

    private static func next(_ state: State) -> Task? {
        if state.isStopped { return nil }
        if state.hasToStartOver { return .wholeScene }
        if state.hasToLook, !state.isThinking { return .look }
        return state.tick < state.goal && state.updates.count < mostWaiting ? .steps(min(state.stepsPerUpdate, state.goal - state.tick)) : nil
    }

    /// One piece of work, and then whatever else has been waiting for the queue meanwhile.
    private func work() {
        let task = lock.withLock { () -> Task? in
            let task = Self.next(state)
            if task == nil { state.isWorking = false }
            if case .wholeScene = task { state.hasToStartOver = false }
            if case .look = task { (state.hasToLook, state.isThinking) = (false, true) }
            return task
        }
        guard let task else { return }
        let start = DispatchTime.now()
        switch task {
        case .steps(let count):
            let from = organism.tick
            organism.advance(ticks: count)
            let stepped = start.seconds, delta = builder.delta(from: organism), whole = start.seconds
            deliver(Update(from: from, to: organism.tick, delta: delta)) {
                $0.steps += stepped
                $0.stepCount += count
                $0.updates += whole - stepped
                $0.updateCount += 1
                $0.longestUpdate = max($0.longestUpdate, whole)
            }
        case .wholeScene:
            builder.startOver()
            deliver(Update(from: organism.tick, to: organism.tick, delta: builder.delta(from: organism))) { $0.updates += start.seconds }
        case .look:
            let sample = observer.look(at: organism)
            lock.withLock {
                state.costs.looks += start.seconds
                state.costs.lookCount += 1
            }
            thinking.async { [self] in
                let start = DispatchTime.now(), world = WorldView(sample)
                change {
                    $0.world = world
                    $0.isThinking = false
                    $0.costs.worlds += start.seconds
                }
            }
        }
        queue.async { self.work() }
    }

    private func deliver(_ update: Update, _ count: (inout Costs) -> Void) {
        lock.withLock {
            state.tick = organism.tick
            // Nobody wants what comes before a new beginning.
            if !state.hasToStartOver { state.updates.append(update) }
            count(&state.costs)
        }
    }
}

extension DispatchTime {
    /// Seconds since then.
    var seconds: Double { Double(DispatchTime.now().uptimeNanoseconds - uptimeNanoseconds) / 1e9 }
}
