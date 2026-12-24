import Foundation
import simd
import Testing
@testable import MorphoCamera
@testable import MorphoCore

@Suite struct YouthTests {
    /// What the application shows of the first minute: the body's height as a share of that of the picture, how far off the eye
    /// is, and what it does.
    @Test(arguments: [1, 4, 21, 396631521]) func aNewbornIsSmallInALargeDarkSpace(seed: Int) {
        let organism = Organism(seed: UInt64(seed), config: .standard), observer = WorldObserver()
        let director = Director(seed: UInt64(seed))
        var time = TemporalDirector(), world = WorldView(observer.look(at: organism)), pending = 0.0, frames: [(pose: CameraPose, dt: Double)] = []
        var shares: [Double] = [], distances: [Double] = [], isWhole = true
        for index in 0..<1800 {
            pending += time.advance(for: director.observation(of: world), mode: .cinematic, dt: 1.0 / 30) / 30
            let ticks = Int(pending / organism.config.timeStep)
            if ticks > 0 { organism.advance(ticks: ticks); pending -= Double(ticks) * organism.config.timeStep }
            if index % 20 == 0 { world = WorldView(observer.look(at: organism)) }
            let pose = director.update(world: world, dt: 1.0 / 30), distance = simd_distance(pose.position, world.center)
            frames.append((pose, 1.0 / 30))
            shares.append(world.radius / (distance * tan(pose.fovY / 2)))
            distances.append(distance)
            if world.isNewborn { isWhole = isWhole && director.target?.kind == .body }
        }
        // At first a point in the dark, and after ten seconds still about a third of the picture. In the end it fills it; as
        // the share is that of a ball around the body, which is slimmer, little of it is cut off even at a moment's 1.3.
        #expect(shares[30] < 0.15, "\(shares[30])")
        #expect(shares[300] < 0.35, "\(shares[300])")
        #expect(shares.max()! < 1.3, "\(shares.max()!)")
        #expect(shares[1799] > 0.5, "\(shares[1799])")
        // The eye is never nearer than at first by much, and at last further off.
        #expect(distances.min()! > 0.85 * distances[0] && distances[1799] > distances[0])
        #expect(isWhole)
        // And it goes without a jump.
        let motion = Motion(frames)
        #expect(motion.speed < 0.2 && motion.focus < 0.2, "\(motion)")
    }

    /// From the size of some great limbs on, all is as if there were no youth.
    @Test func grownBodiesAreFramedByTheirSizeAlone() {
        for radius in [26.0, 47, 95] {
            #expect(WorldView.remoteness(ofRadius: radius) == 0)
            #expect(WorldView.loneliness(ofRadius: radius) == 0)
            #expect(WorldView.widening(from: radius, to: 100) == 100 / radius)
        }
        let grown = straightLimb(to: 60)
        #expect(grown.radius > 30)
        #expect(grown.withdrawn(12) == 12 && grown.span == grown.radius && !grown.isNewborn)
    }

    /// A body grows faster than the eye goes back, so that it fills more and more of the picture.
    @Test func theEyeEasesBackLessThanTheBodyGrows() {
        for radius in stride(from: 1.0, to: 26, by: 0.5) {
            let step = WorldView.widening(from: radius, to: radius + 0.5)
            #expect(step < (radius + 0.5) / radius)
            #expect(step > 0.97)
        }
    }
}
