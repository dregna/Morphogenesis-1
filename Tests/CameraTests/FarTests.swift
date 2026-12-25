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
        #expect(here.regions.count > 30 && here.regions.map(\.key) == there.regions.map(\.key))
        for (a, b) in zip(here.regions, there.regions) {
            #expect(simd_distance(a.center + shift, b.center) < 1e-3 && abs(a.radius - b.radius) < 1e-3, "\(a.key)")
            #expect(a.samples.count == b.samples.count && zip(a.samples, b.samples).allSatisfy { simd_distance($0 + shift, $1) < 1e-3 }, "\(a.key)")
            #expect((a.stand == nil) == (b.stand == nil) && a.stand.map { simd_distance($0 + shift, b.stand!) < 1e-2 } ?? true, "\(a.key)")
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

    /// A minute's journey over the same growth goes the same way. What a camera chooses may hang on the last digit; so far it does not.
    @Test func theCameraGoesTheSameWayFarAway() async {
        let lives = await Self.lives.value, shift = Self.shift, dt = 1.0 / 30
        let copies = [lives.here, lives.there].map { organism in
            var reader = ByteReader(organism.frozen().encode(), version: SaveFile.formatVersion)
            return try! Organism(reading: &reader)
        }
        copies[1].economy.environment.move(by: shift)
        let directors = (0..<2).map { _ in Director(seed: 5) }, observers = (0..<2).map { _ in WorldObserver() }
        var worlds = zip(observers, copies).map { WorldView($0.look(at: $1)) }, apart = 0.0, turned = 0.0, sizes = 0.0, way = 0.0, last: SIMD3<Double>?
        for index in 0..<60 * 30 {
            if index % 45 == 44 {
                for copy in copies { copy.advance(ticks: 30) }
                worlds = zip(observers, copies).map { WorldView($0.look(at: $1)) }
            }
            let poses = zip(directors, worlds).map { $0.update(world: $1, dt: dt) }
            apart = max(apart, simd_distance(poses[0].position + shift, poses[1].position) / poses[0].focusDistance)
            turned = max(turned, simd_distance(poses[0].forward, poses[1].forward))
            sizes = max(sizes, abs(poses[0].focusDistance / poses[1].focusDistance - 1))
            way += last.map { simd_distance($0, poses[0].position) } ?? 0
            last = poses[0].position
        }
        #expect(way > 20 && directors[0].target == directors[1].target)
        #expect(apart < 0.01 && turned < 0.01 && sizes < 0.01, "\(apart) of the distance in focus, \(turned), \(sizes)")
        // What it has to remember is saved, and taken up again out there.
        let state = directors[1].saved(), other = Director(seed: 9, restoring: state)
        let poses = [directors[1], other].map { $0.update(world: worlds[1], dt: dt) }
        #expect(simd_distance(poses[0].position, poses[1].position) < 1e-6)
    }
}
