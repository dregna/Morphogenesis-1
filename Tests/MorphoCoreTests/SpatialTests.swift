import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct SpatialTests {
    private struct Ball {
        var position: SIMD3<Double>, radius: Double, branch: Int, node: Int
    }

    private func balls(_ count: Int, seed: UInt64 = 1, about center: SIMD3<Double> = .zero) -> [Ball] {
        var random = RandomStream(seed: seed, label: "balls")
        return (0..<count).map { index in
            Ball(position: center + SIMD3(random.range(-9, 9), random.range(-9, 9), random.range(-9, 9)),
                 radius: 0.01 * exp(random.range(0, 6)), branch: index % 17, node: index)
        }
    }

    private func expected(_ balls: [Ball], _ point: SIMD3<Double>, _ reach: Double) -> [Int] {
        balls.filter { simd_distance($0.position, point) <= $0.radius + reach }
            .sorted { ($0.branch, $0.node) < ($1.branch, $1.node) }.map(\.node)
    }

    /// A life without a centre goes some three million units in a year. The second place lies where the hash changes the origin of
    /// its coordinates, in all three directions.
    @Test(arguments: [.zero, SIMD3(2048, -2048, 6144), SIMD3(3e6, -1e5, 2.5e5), SIMD3(-1e8, 1e8, 3)] as [SIMD3<Double>])
    func queriesFindExactlyWhatIsInReach(about center: SIMD3<Double>) {
        var hash = SpatialHash()
        var balls = balls(3000, about: center)
        var handles = balls.map {
            hash.insert(position: $0.position, radius: $0.radius, branch: $0.branch, node: $0.node)
        }
        func check() {
            #expect(zip(balls, handles).allSatisfy { simd_distance(hash.position(of: $1), $0.position) < 3e-4 })
            var random = RandomStream(seed: 9, label: "points")
            for index in 0..<150 {
                let point = center + SIMD3(random.range(-12, 12), random.range(-12, 12), random.range(-12, 12))
                let reach = [0, 0.3, 1, 4, 40][index % 5]
                let found = hash.query(point, reach: reach).map(\.node)
                if center == .zero {
                    #expect(found == expected(balls, point, reach))
                } else {
                    // Places are kept to a ten-thousandth or so: what lies within reach by that much is found, and nothing beyond.
                    let possible = expected(balls, point, reach + 3e-4)
                    #expect(Set(expected(balls, point, reach - 3e-4)).isSubset(of: found) && possible.filter(Set(found).contains) == found)
                }
            }
            #expect(hash.count == balls.count)
        }
        check()
        // Tissue thickens …
        for index in balls.indices where index % 3 == 0 {
            balls[index].radius *= 2.7
            hash.setRadius(balls[index].radius, of: handles[index])
        }
        check()
        // … disappears, and leaves room for more.
        for index in balls.indices.reversed() where index % 4 == 1 {
            hash.remove(handles.remove(at: index))
            balls.remove(at: index)
        }
        check()
        for var ball in self.balls(500, seed: 2, about: center) {
            ball.node += 10_000
            balls.append(ball)
            _ = hash.insert(position: ball.position, radius: ball.radius, branch: ball.branch, node: ball.node)
        }
        check()
    }

    /// Limbs are numbered for as long as a life lasts: at ten times the usual rate of births, 3e11 of them in a hundred years.
    /// Fans go by negative numbers.
    @Test(arguments: [Int(Int32.max) - 8, 300_000_000_000, -300_000_000_000])
    func namesNeverRunOut(first: Int) {
        let balls = balls(2000)
        var early = SpatialHash(), late = SpatialHash()
        for ball in balls {
            _ = early.insert(position: ball.position, radius: ball.radius, branch: ball.branch, node: ball.node)
            _ = late.insert(position: ball.position, radius: ball.radius, branch: first + ball.branch, node: ball.node)
        }
        for ball in balls.prefix(100) {
            let known = early.query(ball.position, reach: 1), found = late.query(ball.position, reach: 1)
            #expect(found.map(\.branch) == known.map { first + $0.branch } && found.map(\.node) == known.map(\.node))
            #expect(found.map(\.position) == known.map(\.position) && found.map(\.radius) == known.map(\.radius))
        }
        // Neither number spills into the other.
        let node = SpatialHash.Entry.nodeLimit - 1, place = SIMD3<Double>(50, 0, 0)
        for (branch, node) in [(first, node), (first + 1, 0), (first - 1, node)] {
            _ = late.insert(position: place, radius: 0.1, branch: branch, node: node)
        }
        let found = late.query(place, reach: 0)
        #expect(found.map(\.branch) == [first - 1, first, first + 1] && found.map(\.node) == [node, node, 0])
        #expect(Set(found.indices.map { a in found.indices.filter { found[a] == found[$0] } }) == [[0], [1], [2]])
    }

    @Test func resultsDoNotDependOnTheOrderOfInsertion() {
        let balls = balls(2000)
        func filled(_ balls: [Ball]) -> SpatialHash {
            var hash = SpatialHash()
            for ball in balls {
                _ = hash.insert(position: ball.position, radius: ball.radius, branch: ball.branch, node: ball.node)
            }
            return hash
        }
        let a = filled(balls), b = filled(balls.reversed())
        for ball in balls.prefix(100) {
            #expect(a.query(ball.position, reach: 1) == b.query(ball.position, reach: 1))
        }
    }

    @Test(arguments: [SimConfig.referenceLaw, .standard])
    func nearestSurfaceAgreesWithExhaustiveSearch(config: SimConfig) {
        let organism = Organism(seed: 1, config: config)
        organism.advance(ticks: 1703)
        #expect(organism.branches.count > 80)
        var random = RandomStream(seed: 1, label: "points")
        for index in 0..<60 {
            // Around the organism, and close to its tips.
            var point = SIMD3(random.range(-12, 12), random.range(-5, 20), random.range(-12, 12))
            if index % 2 == 0 {
                let branch = organism.branches[index]
                point = branch.sample(at: branch.length).position + point * 0.02
            }
            var nearest = Double.infinity
            for branch in organism.branches {
                let count = max(1, Int(branch.length / branch.scale * 40))
                // Walk the nodes, which is quick, before looking closely.
                let rough = branch.nodes.map { simd_distance($0.position, point) - $0.radius }.min()!
                guard rough < nearest + 0.2 else { continue }
                for k in 0...count {
                    let here = branch.sample(at: branch.length * Double(k) / Double(count))
                    nearest = min(nearest, simd_distance(here.position, point) - here.radius)
                }
            }
            let found = organism.nearestSurface(to: point, within: 100)
            #expect(found != nil)
            #expect(abs(found!.distance - nearest) < 2e-3, "\(found!.distance) \(nearest)")
            let limited = organism.nearestSurface(to: point, within: nearest - 0.01)
            #expect(limited == nil)
        }
    }

    // MARK: Steering

    private func view(_ neighbours: [Steering.Neighbour] = []) -> Steering {
        Steering(frame: Frame(tangent: SIMD3(0, 1, 0), normal: SIMD3(1, 0, 0)), spiral: .zero, scale: 0.5,
                 birthDirection: SIMD3(0, 1, 0), neighbours: neighbours)
    }

    private func curvature(_ steering: Steering, _ config: SimConfig = .standard) -> SIMD2<Double> {
        // The inherited variation is noise; average it out.
        var random = RandomStream(seed: 1, label: "test")
        return (0..<400).reduce(.zero) { sum, _ in sum + steering.curvature(config: config, random: &random) } / 400
    }

    @Test func inFreeSpaceTheSpiralIsLeftAlone() {
        #expect(simd_length(curvature(view())) < 0.02)
    }

    @Test func tipsTurnAwayFromTissueAndTowardEnergy() {
        // In the frame, the first component is +x and the second (0, 1, 0) × (1, 0, 0) = −z.
        let ahead = simd_normalize(SIMD3<Double>(1, 1, 0))
        let blocked = curvature(view([.init(direction: ahead, proximity: 0.7, weight: 1)]))
        #expect(blocked.x < -0.1)
        #expect(abs(blocked.y) < 0.03)
        // Finer tissue matters less, distant tissue too.
        let fine = curvature(view([.init(direction: ahead, proximity: 0.7, weight: 0.2)]))
        let far = curvature(view([.init(direction: ahead, proximity: 0.2, weight: 1)]))
        #expect(fine.x < 0 && fine.x > blocked.x / 2)
        #expect(far.x < 0 && far.x > blocked.x / 2)

        var hungry = view()
        hungry.energyOpportunity = SIMD3(0, 0, -1)
        #expect(curvature(hungry).y > 0.05)
        #expect(abs(curvature(hungry).x) < 0.03)
    }

    @Test func steeringIsBoundedAndScalesWithItsStrength() {
        var config = SimConfig.standard
        let wall = (0..<50).map { k in
            Steering.Neighbour(direction: simd_normalize(SIMD3<Double>(1, 0.5, Double(k) / 50 - 0.5)), proximity: 1, weight: 1)
        }
        let normal = simd_length(curvature(view(wall)))
        config.steeringStrength = 0.1
        #expect(simd_length(curvature(view(wall), config)) < 0.3 * normal)
        config.steeringStrength = 1000
        #expect(simd_length(curvature(view(wall), config)) <= config.steeringCurvature / 0.5 + 1e-12)
        config.steeringStrength = 0
        #expect(curvature(view(wall), config) == .zero)
    }

    @Test func theOrderOfNeighboursIsImmaterial() {
        let near = balls(200).map {
            Steering.Neighbour(direction: simd_normalize($0.position), proximity: 0.5 + $0.position.x / 20, weight: 1)
        }
        #expect(curvature(view(near)) == curvature(view(near.reversed())))
    }

    /// Mean curvature of steering and spiral, and the share of tips that lie in the
    /// tissue of another limb.
    private func crowding(strength: Double, seed: UInt64) -> (steering: Double, spiral: Double, buried: Double) {
        var config = SimConfig.standard
        config.steeringStrength = strength
        let organism = Organism(seed: seed, config: config)
        organism.advance(ticks: 2400)
        var result = (steering: 0.0, spiral: 0.0, buried: 0.0)
        for branch in organism.branches {
            let tip = branch.sample(at: branch.length).position
            result.steering += simd_length(branch.steering) * branch.scale
            result.spiral += simd_length(branch.tipBend - branch.steering) * branch.scale
            let inside = organism.tissue.query(tip, reach: 0).contains { $0.branch != branch.id }
            if inside && branch.length > 3 * branch.scale { result.buried += 1 }
        }
        result.buried /= Double(organism.branches.count)
        return result
    }

    @Test func steeredTipsFindMoreRoomWhileTheSpiralDominates() {
        var with = 0.0, without = 0.0
        for seed in 1...8 as ClosedRange<UInt64> {
            let steered = crowding(strength: 1, seed: seed)
            #expect(steered.steering < steered.spiral / 2)
            #expect(steered.steering > 0)
            with += steered.buried
            without += crowding(strength: 0, seed: seed).buried
        }
        #expect(with < 0.95 * without, "buried tips: \(with / 8) steered, \(without / 8) not")
    }
}
