import Foundation
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

@Suite struct PassingTests {
    /// Walls of limbs all around the place of a passing, and some great limbs around those.
    private static func thicket() -> ([WorldSample.Limb], [SIMD4<Float>], BioEvent) {
        var ends: [(SIMD3<Float>, SIMD3<Float>, Float)] = [(SIMD3(-0.8, 0, 0), SIMD3(0.8, 0, 0), 0.2)]
        for wall in [-1, 1] as [Float] {
            for at in stride(from: Float(-6), through: 6, by: 1.5) {
                ends.append((SIMD3(at, 5 * wall, -7), SIMD3(at, 5 * wall, 7), 1.05))
                ends.append((SIMD3(5 * wall, at, -7), SIMD3(5 * wall, at, 7), 1.05))
                ends.append((SIMD3(at, -7, 5 * wall), SIMD3(at, 7, 5 * wall), 1.05))
            }
        }
        // And some great limbs around it.
        for index in 0..<8 {
            let angle = Float(index) * .pi / 4
            ends.append((SIMD3(14 * cos(angle), -25, 14 * sin(angle)), SIMD3(30 * cos(angle + 0.8), 25, 30 * sin(angle + 0.8)), 1))
        }
        let limbs = ends.enumerated().map { index, end in
            WorldSample.Limb(id: index, parent: nil, lineage: index, generation: 0, scale: 1, radius: Double(end.2), length: Double(simd_distance(end.0, end.1)), velocity: 0, glow: 1,
                             vigor: 1, porosity: 0, bornAt: 0, attachS: 0, isLiving: true, isDormant: false, isRegeneration: false, isEngulfed: false, childCount: 0,
                             tipDirection: .zero, points: 5 * index..<5 * index + 5)
        }
        let points = ends.flatMap { end in (0..<5).map { SIMD4(end.0 + Float($0) / 4 * (end.1 - end.0), end.2) } }
        let event = BioEvent(id: "PASSING-000001", kind: .passing, time: 1000, branch: 0, position: .zero, magnitude: 1, membrane: nil, fan: nil)
        return (limbs, points, event)
    }

    /// Only a plan that has looked for a view of the passing can have failed to find one: not one that was under way, or had given up looking for what grows, when that came to
    /// pass.
    @Test(arguments: [UInt64](1...3)) func aPlanMadeBeforeThePassingIsNoTry(seed: UInt64) throws {
        let (limbs, points, event) = Self.thicket()
        func world(_ round: Int, _ events: [BioEvent]) -> WorldView {
            WorldView(WorldSample(tick: 100_000 + 30 * round, time: 1000 + 0.1 * Double(round), revision: 1 + round, limbs: limbs, points: points, sheets: [], events: events))
        }
        let director = Director(seed: seed), dt = 1.0 / 30
        var round = 0, now = world(0, [])
        func looksForGrowth(_ plan: Plan) -> Bool { !plan.isOrdered && !plan.isDetour && (plan.behaviour == .observe && plan.stage != .choose || plan.failed.contains(.observe)) }
        while director.state.plan.map(looksForGrowth) != true, round < 300_000 {
            _ = director.update(world: now, dt: dt)
            round += 1
        }
        try #require(director.state.plan.map(looksForGrowth) == true)
        now = world(1, [event])
        #expect(now.regions.contains { $0.isPassing })
        round = 0
        // Until that plan is carried out.
        while director.state.plan != nil, round < 3000 {
            _ = director.update(world: now, dt: dt)
            round += 1
        }
        #expect(director.state.plan == nil && director.state.memory.missed == nil, "\(String(describing: director.state.memory.missed))")
        // Those that come after it are tries.
        while director.state.memory.missed == nil, round < 30_000 {
            _ = director.update(world: now, dt: dt)
            round += 1
        }
        #expect(director.state.memory.missed?.map(\.count) == [1])
    }

    /// The lead has passed on within a thicket so dense that there is no way to a view of it. The camera tries a few times, and then lives on as ever.
    @Test func aPassingWithoutAViewIsLetBe() {
        let (limbs, points, event) = Self.thicket()
        // The body goes on living, and so there is a new world to think about every second and a half.
        func world(_ round: Int) -> WorldView {
            WorldView(WorldSample(tick: 100_000 + 30 * round, time: 1000 + 0.1 * Double(round), revision: 1 + round, limbs: limbs, points: points, sheets: [], events: [event]))
        }
        var now = world(0)
        #expect(now.regions.contains { $0.isPassing })

        let director = Director(seed: 3), dt = 1.0 / 30
        var stays: [(begin: Double, seconds: Double)] = [], wasStaying = false, shown = 0
        for index in 0..<900 * 30 {
            if index % 45 == 44 { now = world(index / 45) }
            _ = director.update(world: now, dt: dt)
            if director.target.flatMap({ now.region($0) })?.isPassing == true { shown += 1 }
            if director.isStaying {
                if !wasStaying { stays.append((Double(index) * dt, 0)) }
                stays[stays.count - 1].seconds += dt
            }
            wasStaying = director.isStaying
        }
        let late = stays.dropLast().filter { $0.begin > 300 }.map(\.seconds)
        #expect(late.count > 4 && shown == 0)
        // None is cut short any more: most last longer than it takes to think of the next.
        #expect(late.filter { $0 > 13 }.count * 2 > late.count, "\(late)")
    }
}
