import Foundation
import Testing
import simd
@testable import MorphoCore

@Suite struct TrajectoryTests {
    private func grown(_ config: SimConfig, to length: Double, seed: UInt64 = 1) -> Organism {
        let organism = Organism(seed: seed, config: config)
        organism.advance(ticks: Int((length / config.growthVelocity / config.timeStep).rounded()))
        return organism
    }

    /// Curvature of the lattice cell that starts at `node`, from the turn of the tangent.
    private func curvature(_ branch: Branch, _ node: Int) -> Double {
        let a = branch.nodes[node], b = branch.nodes[node + 1]
        let sine = simd_length(simd_cross(a.frame.tangent, b.frame.tangent))
        return atan2(sine, simd_dot(a.frame.tangent, b.frame.tangent)) / (b.s - a.s)
    }

    @Test func aSectionIsAGoldenSpiral() {
        var config = SimConfig.referenceLaw
        config.torsion = 0
        let root = grown(config, to: 30).root
        // A plane log spiral turns through ln(R/R0)/b while its radius of curvature
        // opens from R0 to R = R0 + b·s.
        let start = root.nodes[0].frame
        for node in root.nodes where node.s > 1 {
            let opened = 1 + Golden.spiralB * node.s / config.sectionStartRadius
            let angle = log(opened) / Golden.spiralB
            #expect(abs(simd_dot(node.frame.tangent, start.tangent) - cos(angle)) < 1e-3)
        }
        // Distance from the pole grows by φ per quarter turn, i.e. in step with R.
        let s0 = config.sectionStartRadius / Golden.spiralB
        let spiral = GoldenSpiral(a: 1)
        for (s, t) in [(0.0, 10.0), (5, 30), (12, 25)] {
            let from = spiral.point(theta: spiral.theta(arcLength: s0 + s))
            let to = spiral.point(theta: spiral.theta(arcLength: s0 + t))
            let chord = simd_distance(root.sample(at: s).position, root.sample(at: t).position)
            #expect(abs(chord - simd_distance(from, to)) < 1e-3)
        }
    }

    @Test func sectionsReopenWithoutLeavingTheCurvatureRange() {
        var config = SimConfig.referenceLaw
        config.fibonacciUnit = 1000  // one long limb without children
        let root = grown(config, to: 89).root
        let curvatures = (0..<(root.nodes.count - 1)).map { curvature(root, $0) }
        #expect(curvatures.max()! <= 1 / config.sectionStartRadius)
        #expect(curvatures.min()! >= 0.99 / config.sectionEndRadius)
        // It opens, tightens again and reopens.
        let rising = zip(curvatures, curvatures.dropFirst()).map { $1 > $0 + 1e-9 }
        let restarts = zip(rising, rising.dropFirst()).filter { !$0 && $1 }.count
        #expect(restarts == 2)
        // And does so without a jump.
        let jumps = zip(curvatures, curvatures.dropFirst()).map { abs($1 - $0) }
        #expect(jumps.max()! < 0.02)
    }

    @Test(arguments: [SimConfig.referenceLaw, .standard])
    func tangentsAreContinuous(config: SimConfig) {
        var config = config
        config.yolk = 2200  // no shortage, so no closing spirals, which bend more
        let organism = grown(config, to: 55)
        // No cell turns by more than the tightest curvature allows, for any scale.
        let limit = 1.01 * config.latticeSpacing / (config.sectionStartRadius * (1 - config.formVariation))
        var sharpest = 0.0, twist = 0.0
        for branch in organism.branches {
            for (a, b) in zip(branch.nodes, branch.nodes.dropFirst()) {
                sharpest = max(sharpest, acos(min(1, simd_dot(a.frame.tangent, b.frame.tangent))))
                // Parallel transport carries the normal without turning it about the tangent.
                let carried = a.frame.transported(to: b.frame.tangent)
                twist = max(twist, simd_distance(carried.normal, b.frame.normal))
            }
        }
        #expect(sharpest < limit, "sharpest \(sharpest)")
        #expect(twist < 1e-9, "twist \(twist)")
    }

    @Test func nodesLieOnAnArcLengthLattice() {
        let organism = grown(.standard, to: 45)
        for branch in organism.branches {
            let spacing = organism.config.latticeSpacing * branch.scale
            #expect(branch.nodes.last!.s <= branch.length)
            #expect(branch.length < Double(branch.nodes.count) * spacing)
            for (k, node) in branch.nodes.enumerated() {
                #expect(node.s == Double(k) * spacing)
                #expect(node.radius > 0)
            }
            for (a, b) in zip(branch.nodes, branch.nodes.dropFirst()) {
                #expect(b.birth > a.birth)
                let chord = simd_distance(a.position, b.position)
                #expect(chord <= spacing * (1 + 1e-9) && chord > spacing * 0.999)
            }
        }
    }

    @Test func samplesAgreeWithNodesAndTip() {
        let organism = grown(.standard, to: 33.37)
        for branch in organism.branches where branch.length > 0 {
            for node in branch.nodes { #expect(branch.sample(at: node.s) == node) }
            // The partial tip is what the finished cell will contain.
            let tip = branch.sample(at: branch.length)
            #expect(abs(tip.s - branch.length) < 1e-12)
            #expect(abs(tip.birth - organism.time) < 1e-6)
            #expect(simd_distance(tip.position, branch.nodes.last!.position) <= tip.s - branch.nodes.last!.s + 1e-12)
            // Out of range clamps to the ends.
            #expect(branch.sample(at: branch.length + 1) == tip)
            #expect(branch.sample(at: -1) == branch.nodes[0])
        }
        // Sampling between nodes is continuous across cell borders.
        let root = organism.root
        for k in 1..<(root.nodes.count - 1) {
            let below = root.sample(at: root.nodes[k].s - 1e-9)
            #expect(simd_distance(below.position, root.nodes[k].position) < 1.1e-9)
            #expect(simd_distance(below.frame.normal, root.nodes[k].frame.normal) < 1e-8)
        }
    }

    @Test func aSampleDoesNotMoveAsTheTipGrowsPast() {
        let organism = grown(.standard, to: 10.03)
        let root = organism.root
        let s = root.length
        let before = root.sample(at: s)
        organism.advance(ticks: 100)
        let after = root.sample(at: s)
        #expect(before.position == after.position)
        #expect(before.frame == after.frame)
    }

    @Test func childrenLeaveAtTheDepartureAngle() {
        let config = SimConfig.referenceLaw
        let organism = grown(config, to: 34)
        for child in organism.branches.dropFirst() {
            let parent = organism.branch(id: child.parent!)!
            let along = simd_dot(parent.sample(at: child.attachS).frame.tangent, child.nodes[0].frame.tangent)
            #expect(abs(acos(along) - config.departureAngle) < 1e-9)
        }
        #expect(Set(organism.branches.map(\.windingSense)) == [1, -1])
    }

    @Test func steeringBendsTheTipTowardItsBias() {
        let free = grown(.referenceLaw, to: 4.9), steered = Organism(seed: 1, config: .referenceLaw)
        let bias = SIMD2(0.0, -0.3)
        steered.root.steering = bias
        steered.advance(ticks: free.tick)
        let start = free.root.nodes[0].frame
        let offset = steered.root.sample(at: 1).position - free.root.sample(at: 1).position
        #expect(simd_dot(offset, start.binormal) < -0.1)
        #expect(abs(simd_dot(offset, start.normal)) < 0.02)
    }

    /// Extents of the point cloud along its principal axes, ascending.
    private func principalExtents(_ points: [SIMD3<Double>]) -> [Double] {
        let mean = points.reduce(SIMD3.zero, +) / Double(points.count)
        var m = simd_double3x3()
        for p in points {
            let d = p - mean
            m += simd_double3x3(columns: (d * d.x, d * d.y, d * d.z))
        }
        // Jacobi rotations.
        var axes = matrix_identity_double3x3
        for _ in 0..<30 {
            for (p, q) in [(0, 1), (0, 2), (1, 2)] where abs(m[p][q]) > 1e-300 {
                let angle = 0.5 * atan2(2 * m[p][q], m[q][q] - m[p][p])
                var r = matrix_identity_double3x3
                r[p][p] = cos(angle); r[q][q] = cos(angle)
                r[q][p] = sin(angle); r[p][q] = -sin(angle)
                m = r.transpose * m * r
                axes = axes * r
            }
        }
        return (0..<3).map { axis in
            let values = points.map { simd_dot($0, axes[axis]) }
            return values.max()! - values.min()!
        }.sorted()
    }

    /// Two limbs may agree in every number of their closing sections and yet bend differently,
    /// so the digest must tell an open sweep from a fiddlehead by itself.
    @Test func theDigestTellsAnOpenEndFromAFiddlehead() throws {
        var random = RandomStream(seed: 1, label: "trajectory")
        let config = SimConfig.standard
        var open = Trajectory(scale: 1, sense: 1, config: config, random: &random)
        let tip = Trajectory.ClosingTip(length: 0, radius: 0.2, bend: .zero, nextNode: 0, spacing: config.latticeSpacing,
                                        steering: .zero)
        _ = open.sweep(from: tip, milestones: { _ in .infinity }, config: config)
        #expect(open.endsOpen)

        // The same with nothing but that flag turned, which is private: the one byte that
        // makes it a fiddlehead and leaves all else as it was.
        try #require(_isPOD(Trajectory.self))
        let variants = (0..<MemoryLayout<Trajectory>.size).compactMap { offset -> Trajectory? in
            var copy = open
            let isSet = withUnsafeMutableBytes(of: &copy) { bytes in
                guard bytes[offset] == 1 else { return false }
                bytes[offset] = 0
                return true
            }
            return isSet && !copy.endsOpen && copy.closingStart == open.closingStart ? copy : nil
        }
        try #require(variants.count == 1)
        func digest(_ trajectory: Trajectory) -> UInt64 {
            var digest = StateDigest()
            trajectory.digest(into: &digest)
            return digest.value
        }
        #expect(digest(open) != digest(variants[0]))
    }

    @Test(arguments: [SimConfig.referenceLaw, .standard], [1, 2, 3] as [UInt64])
    func growthSpansThreeDimensions(config: SimConfig, seed: UInt64) {
        let organism = grown(config, to: 45, seed: seed)
        let whole = principalExtents(organism.branches.flatMap { $0.nodes.map(\.position) })
        #expect(whole[0] > 0.15 * whole[2], "organism \(whole)")
        // A long limb is not a plane curve either.
        let limb = principalExtents(organism.root.nodes.map(\.position))
        #expect(limb[0] > 0.15 * limb[2], "root \(limb)")
    }
}
