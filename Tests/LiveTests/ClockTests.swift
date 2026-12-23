import Foundation
import Testing
@testable import MorphoLive

@Suite struct ClockTests {
    @Test func itGoesOnSmoothlyAndWaitsForTheOrganism() {
        var clock = LifeClock(tick: 100, timeStep: 0.1), last = clock.time
        for frame in 0..<300 {
            clock.advance(by: 1.0 / 30, rate: 3, upTo: 10_000)
            #expect(abs(clock.time - last - 0.1) < 1e-9, "\(frame)")
            last = clock.time
        }
        // The organism is late: the clock stands, and afterwards does not hurry.
        let latest = Int(clock.time / 0.1) + 1
        for _ in 0..<60 { clock.advance(by: 1.0 / 30, rate: 3, upTo: latest) }
        #expect(abs(clock.time - Double(latest) * 0.1) < 1e-9)
        last = clock.time
        clock.advance(by: 1.0 / 30, rate: 3, upTo: 10_000)
        #expect(abs(clock.time - last - 0.1) < 1e-9)
    }

    @Test func aStallIsNotMadeUpFor() {
        var clock = LifeClock(tick: 0, timeStep: 0.1)
        clock.advance(by: 3600, rate: 10, upTo: .max / 2)
        #expect(clock.time == LifeClock.longestFrame * 10)
        // And what the organism is asked for stays near what is shown.
        #expect(clock.goal(rate: 10) - Int(clock.time / 0.1) == 30)
    }

    @Test func aPauseIsGentleAndComplete() {
        var clock = LifeClock(tick: 0, timeStep: 0.1), last = 0.0, step = 1.0 / 30
        func go(_ frames: Int) { for _ in 0..<frames { (last, step) = (clock.time, clock.time); clock.advance(by: 1.0 / 30, rate: 1, upTo: 100_000); step = clock.time - last } }
        go(30)
        clock.isPaused = true
        go(1)
        #expect(step > 0.02 && step < 1.0 / 30)
        go(90)
        #expect(step == 0 && clock.flow == 0)
        clock.isPaused = false
        go(1)
        #expect(step > 0 && step < 0.01)
        go(90)
        #expect(clock.flow == 1)
    }

    @Test func nonsenseChangesNothing() {
        var clock = LifeClock(tick: 5, timeStep: 0.1)
        for (dt, rate) in [(Double.nan, 1), (-1, 1), (0, 1), (.infinity, 1), (0.1, Double.nan), (0.1, -2), (0.1, .infinity)] { clock.advance(by: dt, rate: rate, upTo: 99) }
        clock.advance(by: 0.1, rate: 1, upTo: 2)
        #expect(clock.time == 0.5)
    }

    @Test func updatesComeAtAboutTheSamePaceAtEveryRate() {
        let clock = LifeClock(tick: 0, timeStep: 0.1)
        #expect([0.25, 1, 2, 5, 10].map { clock.stepsPerUpdate(rate: $0) } == [1, 1, 2, 5, 10])
    }
}

@Suite struct ResolutionTests {
    /// A GPU whose time depends on the pixels by a law that the control does not know exactly.
    private func run(_ control: inout ResolutionControl, seconds: Double, fixed: Double, perPicture: Double, noise: Double = 0) -> (changes: Int, late: Int) {
        var changes = 0, late = 0
        for frame in 0..<Int(seconds * 30) {
            let time = fixed + perPicture * control.scale * control.scale + noise * sin(Double(frame) * 1.7), before = control.step
            control.add(gpuTime: time, dt: 1.0 / 30)
            #expect(abs(control.step - before) <= 1)
            changes += control.step == before ? 0 : 1
            late += time > control.budget ? 1 : 0
        }
        return (changes, late)
    }

    @Test func itFindsAPlaceAndStaysThere() {
        for (fixed, perPicture) in [(0.008, 0.032), (0.004, 0.050), (0.016, 0.020)] {
            var control = ResolutionControl(budget: 0.030)
            _ = run(&control, seconds: 20, fixed: fixed, perPicture: perPicture, noise: 0.001)
            #expect(fixed + perPicture * control.scale * control.scale < 0.030)
            let settled = run(&control, seconds: 120, fixed: fixed, perPicture: perPicture, noise: 0.001)
            #expect(settled.changes == 0 && settled.late == 0)
        }
    }

    @Test func itGoesBackToFullSizeWhenThereIsRoom() {
        var control = ResolutionControl(budget: 0.030)
        _ = run(&control, seconds: 20, fixed: 0.01, perPicture: 0.04)
        #expect(control.step > 0)
        _ = run(&control, seconds: 60, fixed: 0.006, perPicture: 0.012)
        #expect(control.scale == 1)
        // What is easy is left alone.
        #expect(run(&control, seconds: 60, fixed: 0.006, perPicture: 0.012).changes == 0)
    }

    @Test func itEndsSomewhereAndIgnoresNonsense() {
        var control = ResolutionControl(budget: 0.030)
        _ = run(&control, seconds: 60, fixed: 0.2, perPicture: 0.2)
        #expect(control.isAtLowest && control.scale > 0.59)
        let before = control
        for (time, dt) in [(Double.nan, 0.03), (-1, 0.03), (0.1, 0), (0.1, .nan), (.infinity, 0.1)] { control.add(gpuTime: time, dt: dt) }
        #expect(control == before)
    }

    @Test func sizesHaveTheShapeOfTheWindow() {
        #expect(ResolutionControl.size(profile: .interactive, window: SIMD2(5120, 2880)) == SIMD2(1920, 1080))
        #expect(ResolutionControl.size(profile: .interactive, window: SIMD2(1920, 1080)) == SIMD2(1920, 1080))
        // Never more than there is to see.
        #expect(ResolutionControl.size(profile: .exhibition(), window: SIMD2(1600, 900)) == SIMD2(1600, 900))
        for window in [SIMD2(3000, 1000), SIMD2(1200, 2400), SIMD2(5120, 1440), SIMD2(1, 1), SIMD2(0, 0)] {
            for step in [1.0, 0.7] {
                let size = ResolutionControl.size(profile: .interactive, window: window, scale: step)
                #expect(size.x % 2 == 0 && size.y % 2 == 0 && size.x * size.y <= 1920 * 1084)
                if window.x > 100 { #expect(abs(Double(size.x) / Double(size.y) / (Double(window.x) / Double(window.y)) - 1) < 0.01) }
            }
        }
    }

    @Test func framesKeepAPaceThatTheDisplayHas() {
        func pace(_ rate: Double) -> Int { FramePacer(refresh: 1 / rate).refreshesPerFrame }
        #expect([24, 30, 50, 59.94, 60, 75, 120, 144].map { pace($0) } == [1, 1, 2, 2, 2, 3, 4, 5])
        #expect(FramePacer(refresh: 0).refresh == 1.0 / 60 && FramePacer(refresh: .nan).refresh == 1.0 / 60)
    }

    @Test func whatIsTooSlowGetsAnEvenPaceOfItsOwn() {
        var pacer = FramePacer(refresh: 1.0 / 60)
        // As long as there are other means it keeps to its aim.
        for _ in 0..<100 { pacer.add(gpuTime: 0.08, dt: 0.08, canYield: true) }
        #expect(pacer.refreshesPerFrame == 2)
        for _ in 0..<100 { pacer.add(gpuTime: 0.08, dt: 0.08, canYield: false) }
        #expect(pacer.refreshesPerFrame == 6)
        for _ in 0..<600 { pacer.add(gpuTime: 0.02, dt: pacer.interval, canYield: false) }
        #expect(pacer.refreshesPerFrame == 2)
    }
}

@Suite struct FrameLogTests {
    @Test func itCountsWhatCameLate() {
        var log = FrameLog(), time = 0.0
        for frame in 0..<100 {
            time += frame == 50 ? 0.1 : 1.0 / 30
            log.add(at: time, meant: 1.0 / 30, refresh: 1.0 / 60)
        }
        #expect(log.summary.frames == 99 && log.summary.dropped == 4)
        #expect(abs(log.summary.p95 - 33.333) < 0.01 && abs(log.summary.worst - 100) < 0.01)
        log.pause()
        log.add(at: time + 60, meant: 1.0 / 30, refresh: 1.0 / 60)
        #expect(log.summary.frames == 99 && log.summary.worst < 101)
        #expect(FrameLog().summary == FrameLog.Summary())
    }

    @Test func sharesAreOfTheSortedTimes() {
        let summary = FrameLog.Summary(of: (1...100).reversed().map { Double($0) / 1000 })
        #expect(abs(summary.p95 - 95) < 1e-9 && abs(summary.p99 - 99) < 1e-9 && abs(summary.worst - 100) < 1e-9 && abs(summary.mean - 50.5) < 1e-9)
    }
}
