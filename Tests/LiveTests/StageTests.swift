import Foundation
import Metal
import MorphoCamera
import MorphoRender
import Testing
import simd
@testable import MorphoCore
@testable import MorphoLive

func grown(seed: UInt64, ticks: Int, config: SimConfig = .standard) -> Organism {
    let organism = Organism(seed: seed, config: config)
    organism.advance(ticks: ticks)
    return organism
}

extension SimulationRunner {
    func digestNow() -> (tick: Int, digest: UInt64) {
        let done = DispatchSemaphore(value: 0)
        var result = (0, UInt64(0))
        digest { result = ($0, $1); done.signal() }
        done.wait()
        return (result.0, result.1)
    }
}

@Suite struct StageTests {
    private func stage(seed: UInt64 = 1, ticks: Int = 1500) -> Stage {
        Stage(SimulationRunner(organism: grown(seed: seed, ticks: ticks), life: UUID()).arrive())
    }

    /// Waits until the organism has done what it was asked for, as a display would not.
    private func settle(_ stage: Stage) { while !stage.isPaused, stage.runner.tick < stage.clock.goal(rate: stage.temporal.rate) { usleep(500) } }

    /// Whether it comes to that. The limit is only for what would never do so.
    private func wait(_ isDone: () -> Bool) -> Bool {
        let end = Date() + 60
        while !isDone() {
            guard Date() < end else { return false }
            usleep(500)
        }
        return true
    }

    /// SPEC §28: the same seed and the same simulated time give the same organism, whatever is done with frames, camera and quality.
    @Test(arguments: [UInt64(1), 4])
    func howItIsWatchedDoesNotBearOnTheOrganism(seed: UInt64) async {
        var ends: [(tick: Int, digest: UInt64)] = []
        for way in 0..<3 {
            let stage = stage(seed: seed)
            var chance = RandomStream(seed: UInt64(way), label: "camera")
            stage.timeMode = way == 1 ? .realTime : .cinematic
            stage.director.speed = way == 2 ? 4 : 1
            for frame in 0..<900 {
                // Even, uneven, and with long stalls.
                let dt = way == 0 ? 1.0 / 60 : way == 1 ? chance.range(0.005, 0.2) : (frame % 100 == 99 ? 3 : 1.0 / 24)
                _ = stage.advance(by: dt)
                _ = stage.takeDue()
                if way == 1 {
                    if frame == 100 { stage.takeInHand() }
                    if frame == 300 { stage.steer { $0.orbit(right: 1, up: 0.3); $0.zoom(by: 0.4) } }
                    if frame == 500 { stage.letGo(); stage.startOver() }
                    if frame == 600 { stage.runner.freeze(camera: nil, render: nil) { _, _ in } }
                }
                if way == 2, frame % 200 == 0 { stage.isPaused.toggle() }
                if way == 2, frame == 450 { stage.frameWholeBody() }
                if frame % 7 == 0 { settle(stage) }
            }
            stage.runner.stop()
            ends.append(stage.runner.digestNow())
        }
        #expect(Set(ends.map(\.tick)).count > 1 && ends.allSatisfy { $0.tick > 1600 })
        for end in ends { #expect(grown(seed: seed, ticks: end.tick).stateDigest() == end.digest) }
    }

    /// What is on display lies between two states that the scene knows, and the updates that lead there come in order and without a gap.
    @Test func theSceneIsAlwaysThereForTheMomentShown() {
        let stage = stage()
        var reached = 0, from = -1, revision: Int?, last = -1.0, still = 0, lead = Double.infinity
        for frame in 0..<600 {
            let moment = stage.advance(by: 1.0 / 30)
            for delta in stage.takeDue() {
                #expect(delta.base == nil || delta.base == revision)
                (from, reached, revision) = (delta.base == nil ? delta.tick : reached, delta.tick, delta.revision)
            }
            #expect(moment.time <= Double(reached) * 0.1 + 1e-9 && moment.time >= Double(from) * 0.1 - 1e-6, "frame \(frame)")
            still += moment.time == last ? 1 : 0
            last = moment.time
            // Twenty seconds go by here in two or three, for which an organism on a busy machine has no time. So it is given what it needs for what it
            // was asked. How far that is ahead is what a viewer has before anything stands still.
            guard wait({ stage.runner.isAtRest }) else {
                Issue.record("at frame \(frame) the organism does not get where it was told to")
                return
            }
            lead = min(lead, (Double(stage.runner.tick) * 0.1 - moment.time) / stage.rate)
        }
        // It never had to wait for an organism that did what it was asked to, and that was asked in time: more than one update ahead.
        #expect(still == 0 && lead > LifeClock.updateInterval, "\(still) still, \(lead) s ahead")
    }

    @Test func aPauseHoldsTheLifeAndNotTheCamera() {
        let stage = stage()
        for _ in 0..<60 { _ = stage.advance(by: 1.0 / 30); _ = stage.takeDue() }
        stage.isPaused = true
        for _ in 0..<90 { _ = stage.advance(by: 1.0 / 30); _ = stage.takeDue(); usleep(1000) }
        usleep(200_000)
        let tick = stage.runner.tick, before = stage.advance(by: 1.0 / 30)
        for _ in 0..<90 { _ = stage.advance(by: 1.0 / 30) }
        let after = stage.advance(by: 1.0 / 30)
        #expect(stage.runner.tick == tick && after.time == before.time && after.pose.position != before.pose.position)
        stage.isPaused = false
        for _ in 0..<60 { _ = stage.advance(by: 1.0 / 30); usleep(2000) }
        #expect(stage.runner.tick > tick)
    }

    @Test func theCameraIsHandedOverWithoutAJump() {
        let stage = stage()
        var last = stage.advance(by: 1.0 / 30).pose
        func goOn(_ frames: Int, _ most: Double) {
            for _ in 0..<frames {
                let pose = stage.advance(by: 1.0 / 30).pose
                #expect(simd_distance(pose.position, last.position) < most * last.focusDistance && simd_dot(pose.forward, last.forward) > 0.999)
                last = pose
            }
        }
        goOn(200, 0.02)
        stage.takeInHand()
        #expect(stage.isManual)
        goOn(30, 0.02)
        stage.frameWholeBody()
        goOn(60, 0.1)
        stage.letGo()
        #expect(!stage.isManual)
        goOn(60, 0.1)
    }

    /// A lost scene is asked for once, and nothing of the old one comes after.
    @Test func aLostSceneIsReplacedByAWholeOne() {
        let stage = stage()
        for _ in 0..<30 { _ = stage.advance(by: 1.0 / 30); _ = stage.takeDue(); usleep(1000) }
        stage.startOver()
        stage.startOver()
        #expect(stage.takeDue().isEmpty)
        var deltas: [SceneDelta] = []
        for _ in 0..<100 where deltas.isEmpty { _ = stage.advance(by: 1.0 / 30); deltas += stage.takeDue(); usleep(5000) }
        #expect(deltas.first?.base == nil && deltas.first != nil)
        for _ in 0..<60 { _ = stage.advance(by: 1.0 / 30); deltas += stage.takeDue(); usleep(1000) }
        #expect(deltas.count > 3 && deltas.dropFirst().allSatisfy { $0.base != nil })
    }

    @Test func howItWasWatchedIsSaved() {
        let stage = stage()
        stage.timeMode = .realTime
        for _ in 0..<100 { _ = stage.advance(by: 1.0 / 30) }
        stage.takeInHand()
        stage.steer { $0.zoom(by: 0.5); $0.orbit(right: 0.7, up: 0) }
        for _ in 0..<100 { _ = stage.advance(by: 1.0 / 30) }
        let saved = stage.saved(profile: .exhibition), here = stage.manual!.body
        let again = Stage(SimulationRunner(organism: grown(seed: 1, ticks: 1500), life: UUID()).arrive(), camera: saved.camera, render: saved.render)
        #expect(again.timeMode == .realTime && again.savedProfile == .exhibition && again.temporal == stage.temporal && !again.isManual)
        let pose = again.advance(by: 1.0 / 30).pose
        #expect(simd_distance(pose.position, here.position) < 0.05 * here.focusDistance && simd_dot(pose.forward, here.forward) > 0.999)
        // Whatever cannot be read is no reason not to show the life.
        let blank = Stage(SimulationRunner(organism: grown(seed: 1, ticks: 100), life: UUID()).arrive(), camera: Data([1]), render: Data("{}".utf8), time: .realTime)
        #expect(blank.timeMode == .realTime && blank.savedProfile == nil && blank.temporal == TemporalDirector())
    }
}
