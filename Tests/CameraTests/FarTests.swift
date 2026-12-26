import Foundation
import TestLives
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

/// The camera about a body that has gone three million units on its way, as it does in a year, beside the same body near the origin.
@Suite struct FarTests {
    /// The body lies across a corner of the blocks in which places are kept.
    static let shift = SIMD3<Double>(59, -27, 5) * 51_200

    private struct Lives: @unchecked Sendable {
        let here: Organism, there: Organism
        let worldHere: WorldView, worldThere: WorldView
    }
    private static let lives = Task.detached { () -> Lives in
        let lives = (0..<2).map { _ in Organism(seed: 3, config: .hastyEndless) }
        for life in lives { life.advance(ticks: 24_000) }
        lives[1].move(by: shift)
        return Lives(here: lives[0], there: lives[1], worldHere: WorldView(of: lives[0]), worldThere: WorldView(of: lives[1]))
    }

    @Test func theWorldIsTheSameFarAway() async {
        let lives = await Self.lives.value, (here, there) = (lives.worldHere, lives.worldThere), shift = Self.shift
        #expect(simd_distance(here.center + shift, there.center) < 1e-3 && abs(here.radius - there.radius) < 1e-3)
        #expect(zip(here.hull, there.hull).allSatisfy { simd_distance($0 + shift, $1) < 1e-2 })
        #expect(here.regions.contains { $0.foot != nil })
        #expect(here.regions.count > 30 && here.regions.map(\.key) == there.regions.map(\.key))
        for (a, b) in zip(here.regions, there.regions) {
            // A hall is measured by rays, and one that grazes a limb makes more of the last digit.
            let slack = a.key.kind == .vault ? 0.02 : 1e-3
            #expect(simd_distance(a.center + shift, b.center) < slack && abs(a.radius - b.radius) < slack, "\(a.key)")
            #expect(a.samples.count == b.samples.count && zip(a.samples, b.samples).allSatisfy { simd_distance($0 + shift, $1) < slack }, "\(a.key)")
            #expect((a.stand == nil) == (b.stand == nil) && a.stand.map { simd_distance($0 + shift, b.stand!) < 1e-2 } ?? true, "\(a.key)")
            #expect((a.foot == nil) == (b.foot == nil) && a.foot.map { simd_distance($0 + shift, b.foot!) < slack } ?? true, "\(a.key)")
        }
        #expect(here.roadmap.places.count == there.roadmap.places.count)
        #expect(zip(here.roadmap.places, there.roadmap.places).allSatisfy { simd_distance($0.position + shift, $1.position) < 1e-2 })
        for limb in lives.here.branches {
            let tip = limb.sample(at: limb.length).position
            #expect(simd_distance(here.tip(of: limb.id)! + shift, there.tip(of: limb.id)!) < 1e-3)
            for index in 0..<4 {
                let place = tip + 2 * evenDirection(index, of: 4), a = here.distance(to: place, within: 5), b = there.distance(to: place + shift, within: 5)
                #expect(abs((a ?? 5) - (b ?? 5)) < 1e-3, "limb \(limb.id)")
            }
        }
    }

    /// A minute's journey over the same growth goes the same way. Where little is in view, whether a single ray grazes a limb or misses it decides if the
    /// camera looks about for something else, and from then on its pace differs. That hangs on the last digit wherever the body is. So up to there it must
    /// be the same way, and after that no further off than twice what a third body tells. That was moved by 200 units only, the least that leaves it in the
    /// same cells of the water.
    @Test func theCameraGoesTheSameWayFarAway() async {
        let lives = await Self.lives.value, aside = SIMD3<Double>(200, 0, 0), shifts = [.zero, Self.shift, aside], dt = 1.0 / 30
        let copies = [lives.here, lives.there, lives.here].map { organism in
            var reader = ByteReader(organism.frozen().encode(), version: SaveFile.formatVersion)
            return try! Organism(reading: &reader)
        }
        copies[1].economy.environment.move(by: Self.shift)
        copies[2].move(by: aside)
        let directors = copies.map { _ in Director(seed: 5) }, observers = copies.map { _ in WorldObserver() }
        var worlds = zip(observers, copies).map { WorldView($0.look(at: $1)) }, way = 0.0, last: SIMD3<Double>?
        // Of the far body and of the one aside: how far from the way of the first in all, and by how much until the search differs, and when that was.
        var apart = [0.0, 0.0], early = [0.0, 0.0], parted: [Double?] = [nil, nil]
        for index in 0..<60 * 30 {
            if index % 45 == 44 {
                for copy in copies { copy.advance(ticks: 30) }
                worlds = zip(observers, copies).map { WorldView($0.look(at: $1)) }
            }
            let poses = zip(directors, worlds).map { $0.update(world: $1, dt: dt) }
            for other in 0..<2 {
                let a = poses[0], b = poses[other + 1], (one, two) = (directors[0].state, directors[other + 1].state)
                let gap = max(simd_distance(a.position + shifts[other + 1], b.position) / a.focusDistance, simd_distance(a.forward, b.forward), abs(a.focusDistance / b.focusDistance - 1))
                if (one.refuge == nil) != (two.refuge == nil) || one.tried != two.tried { parted[other] = parted[other] ?? Double(index) * dt }
                if parted[other] == nil { early[other] = max(early[other], gap) }
                apart[other] = max(apart[other], gap)
                #expect(directors[0].target == directors[other + 1].target, "at \(Double(index) * dt) s")
            }
            way += last.map { simd_distance($0, poses[0].position) } ?? 0
            last = poses[0].position
        }
        #expect(way > 20)
        #expect(early[0] < 0.003 && parted[0] ?? 60 > 20, "\(early) until \(parted) s")
        #expect(apart[0] < 0.01 + 2 * apart[1], "\(apart[0]), and \(apart[1]) by rounding alone")
        print("the journey far away and aside: until \(parted) s apart by \(early), in all by \(apart)")
        // What it has to remember is saved, and taken up again out there.
        let state = directors[1].saved(), other = Director(seed: 9, restoring: state)
        let poses = [directors[1], other].map { $0.update(world: worlds[1], dt: dt) }
        #expect(simd_distance(poses[0].position, poses[1].position) < 1e-6)
    }
}
