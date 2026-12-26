import Foundation
import Testing
import simd
@testable import MorphoCamera
@testable import MorphoCore

/// The views that the camera goes to seek.
@Suite struct ViewTests {
    /// Eight limbs that lean together from a ring on the ground and cross high above its middle, and a long one that goes away from there.
    static let hall = limbs((0..<8).map { index -> (SIMD3<Double>, SIMD3<Double>) in
        let a = Double(index) * .pi / 4, foot = SIMD3(cos(a), 0, sin(a))
        return (11 * foot - SIMD3(0, 7, 0), -3.5 * foot + SIMD3(0, 10 + 0.8 * Double(index), 0))
    } + [(SIMD3(-13, -8, 1), SIMD3(13, -8, 1))])

    /// A place beneath them, from where one sees them overhead; and one looks there along the hall first.
    @Test func itFindsWhereLimbsArchOverhead() throws {
        let vaults = Self.hall.regions.filter { $0.key.kind == .vault }
        #expect(vaults.contains { simd_normalize($0.foot! - $0.stand!).y < 0.3 })
        for vault in vaults {
            let stand = try #require(vault.stand), foot = try #require(vault.foot), up = simd_normalize(vault.center - stand), along = simd_normalize(foot - stand)
            #expect(up.y > 0.7 && up.y < 0.9, "it looks up by \(up.y)")
            // Only over open water does it begin higher.
            #expect(along.y > 0 && along.y < up.y - 0.1 && simd_dot(simd_normalize(SIMD3(up.x, 0, up.z)), simd_normalize(SIMD3(along.x, 0, along.z))) > 0.95)
            #expect(hypot(stand.x, stand.z) < 11 && stand.y < 5)
        }
        // Two limbs are no roof.
        let flat = limbs((0..<2).map { (SIMD3(4 * Double($0), -8, 0), SIMD3(4 * Double($0), 8, 0)) })
        #expect(!flat.regions.contains { $0.key.kind == .vault })
    }

    /// From where it comes to stand there may be nothing below, though there was from the place that was found. Then its gaze begins higher.
    @Test func itsGazeDoesNotBeginInEmptyWater() throws {
        let wall = limbs((-8...8).map { (SIMD3(0, -15, 1.2 * Double($0)), SIMD3(0, 15, 1.2 * Double($0))) })
        let scout = ViewScout(world: wall, aspect: 16.0 / 9), eye = SIMD3(8.0, 0, 0), roof = SIMD3(0.0, 9, 0)
        func clear(_ gaze: SIMD3<Double>) -> Double { scout.picture(from: eye, toward: gaze, fovY: 0.9).clear }
        let outward = SIMD3(1.0, 0.2, 0.3)
        try #require(clear(eye + 15 * simd_normalize(outward)) < 0.1 && clear(roof) > 0.25)
        #expect(clear(scout.firstGaze(from: eye, along: outward, risingTo: roof, fovY: 0.9)) > 0.1)
        // Where there is something to see it begins low.
        let inward = SIMD3(-1.0, 0.1, 0)
        try #require(clear(eye + 15 * simd_normalize(inward)) > 0.25)
        let gaze = scout.firstGaze(from: eye, along: inward, risingTo: roof, fovY: 0.9)
        #expect(simd_dot(simd_normalize(gaze - eye), simd_normalize(inward)) > 0.999)
    }

    /// It goes in there, and while it glides on beneath the arches its gaze rises slowly into the roof.
    @Test func itLooksUpSlowlyInAHall() throws {
        var seen = 0
        for seed in 1...6 as ClosedRange<UInt64> {
            let director = Director(seed: seed)
            var stay: [CameraPose] = [], frames: [(pose: CameraPose, dt: Double)] = []
            for _ in 0..<600 * 30 {
                let pose = director.update(world: Self.hall, dt: 1.0 / 30)
                frames.append((pose, 1.0 / 30))
                if director.isStaying, director.target?.kind == .vault { stay.append(pose) } else if !stay.isEmpty { break }
            }
            guard stay.count > 30 * 30 else { continue }
            seen += 1
            let heights = stay.map(\.forward.y), most = heights.max()!
            #expect(heights[0] < most - 0.12 && most > 0.68, "from \(heights[0]) to \(most)")
            // For a good part of the time it looks into the roof.
            #expect(heights.filter { $0 > 0.6 }.count > stay.count / 4)
            #expect(simd_distance(stay[0].position, stay.last!.position) > 0.5)
            let motion = Motion(frames)
            #expect(motion.spin <= 1.001 * CameraBody.Limits.spin && motion.speed <= 1.001 * CameraBody.Limits.speed && motion.acceleration <= 1.001 * CameraBody.Limits.acceleration)
            #expect(motion.roll <= 1.001 * CameraBody.Limits.roll)
        }
        #expect(seen >= 4, "only \(seen) of 6 journeys came to stay in it")
    }
}
