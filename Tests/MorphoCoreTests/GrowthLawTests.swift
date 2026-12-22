import Foundation
import Testing
import simd
@testable import MorphoCore

/// What the branching law decides about one branch.
struct Birth: Equatable {
    let id: BranchID
    let parent: BranchID?
    let ordinal: Int
    let time: Double
    let attachS: Double
    let position: SIMD3<Double>

    init(_ branch: Branch) {
        id = branch.id
        parent = branch.parent
        ordinal = branch.childOrdinal
        time = branch.bornAt
        attachS = branch.attachS
        position = branch.nodes[0].position
    }
}

@Suite struct GrowthLawTests {
    /// Grows an organism until its root, at the default unit scale, reaches `length`.
    private func grown(_ config: SimConfig, to length: Double, seed: UInt64 = 1) -> Organism {
        let organism = Organism(seed: seed, config: config)
        organism.advance(ticks: Int((length / config.growthVelocity / config.timeStep).rounded()))
        return organism
    }

    private func childLengths(_ branch: Branch, in organism: Organism) -> [Double] {
        branch.children.map { organism.branch(id: $0)!.length }
    }

    private func expectLengths(_ actual: [Double], _ expected: [Double],
                               sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(actual.count == expected.count, sourceLocation: sourceLocation)
        for (a, e) in zip(actual, expected) {
            #expect(abs(a - e) < 1e-9, "\(actual) is not \(expected)", sourceLocation: sourceLocation)
        }
    }

    /// Number of branches when a branch of the reference law reaches `length`, by the
    /// recurrence itself: one plus everything descended from each milestone passed.
    private func referenceCount(_ length: Int) -> Int {
        var total = 1
        var (threshold, following) = (5, 8)
        while threshold <= length {
            total += referenceCount(length - threshold)
            (threshold, following) = (following, threshold + following)
        }
        return total
    }

    // SPEC §05, the worked example.
    @Test func theSpecificationExampleHolds() {
        let organism = Organism(seed: 1, config: .referenceLaw)
        let root = organism.root
        func advance(toLength length: Double) {
            while root.length < length - 1e-6 { organism.step() }
        }

        advance(toLength: 4.9)
        #expect(root.children.isEmpty)

        advance(toLength: 5)
        expectLengths(childLengths(root, in: organism), [0])

        advance(toLength: 8)
        expectLengths(childLengths(root, in: organism), [3, 0])

        advance(toLength: 13)
        expectLengths(childLengths(root, in: organism), [8, 5, 0])
        // "Those children have begun producing descendants."
        expectLengths(childLengths(organism.branch(id: root.children[0])!, in: organism), [3, 0])
        expectLengths(childLengths(organism.branch(id: root.children[1])!, in: organism), [0])

        advance(toLength: 21)
        expectLengths(childLengths(root, in: organism), [16, 13, 8, 0])
        let generations = Set(organism.branches.filter { $0.length > 0 }.map(\.generation))
        #expect(generations.isSuperset(of: [0, 1, 2, 3]))
        #expect(root.previousThreshold == 21)
        #expect(root.nextThreshold == 34)
        #expect(abs(root.length - 21) < 1e-9)
    }

    @Test(arguments: [4, 5, 13, 21, 34, 40, 55])
    func populationFollowsTheRecurrence(length: Int) {
        // Half a step beyond, so that no milestone lies on the final instant.
        var config = SimConfig.referenceLaw
        config.timeStep = (Double(length) + 0.5) / config.growthVelocity / 7
        let organism = Organism(seed: 1, config: config)
        organism.advance(ticks: 7)
        #expect(organism.branches.count == referenceCount(length))
    }

    /// The standard organism without the two influences that respond to its state at each
    /// step, and so depend on the timestep.
    private static let unguided: SimConfig = {
        var config = SimConfig.standard
        config.steeringStrength = 0
        config.thickening = 0
        return config
    }()

    @Test(arguments: [SimConfig.referenceLaw, unguided])
    func developmentDoesNotDependOnTheTimestep(config: SimConfig) {
        func organism(_ factor: Double) -> Organism {
            var stepped = config
            stepped.timeStep = config.timeStep * factor
            let result = Organism(seed: 3, config: stepped)
            result.advance(ticks: Int(2048 / factor))
            return result
        }
        let reference = organism(1)
        #expect(reference.branches.count > 100)
        for factor in [0.5, 16, 2048] {
            let other = organism(factor)
            #expect(other.time == reference.time)
            #expect(other.branches.map(Birth.init) == reference.branches.map(Birth.init), "dt × \(factor)")
            #expect(other.branches.map(\.length) == reference.branches.map(\.length), "dt × \(factor)")
            #expect(other.branches.map(\.nodes) == reference.branches.map(\.nodes), "dt × \(factor)")
        }
    }

    // Velocities and units that are not round make simultaneous births differ by rounding.
    @Test func simultaneousBirthsKeepTheirOrderAtAnyTimestep() {
        var config = SimConfig.referenceLaw
        config.growthVelocity = 0.137
        config.fibonacciUnit = 0.731
        func births(_ timeStep: Double, _ ticks: Int) -> [Birth] {
            config.timeStep = timeStep
            let organism = Organism(seed: 1, config: config)
            organism.advance(ticks: ticks)
            return organism.branches.map(Birth.init)
        }
        // A step that ends exactly on the simultaneous births at parent length 13.
        let instant = 13 * config.fibonacciUnit / config.growthVelocity
        let whole = births(instant * 4, 1)
        #expect(whole.count > 100)
        #expect(births(instant, 4) == whole)
        #expect(births(instant / 64, 256) == whole)
    }

    // Births that coincide by the law must tie exactly, however the velocity rounds.
    @Test(arguments: [0.2, 0.137, 0.3, 1.0 / 7], [1, Golden.phi])
    func lawfulTiesAreBrokenByParent(velocity: Double, scaleRatio: Double) {
        var config = SimConfig.referenceLaw
        config.growthVelocity = velocity
        config.childScaleRatio = scaleRatio
        let organism = grown(config, to: 45)
        // Developmental age at birth in whole units: the milestones along the ancestry.
        var ages = [0]
        for branch in organism.branches.dropFirst() {
            ages.append(ages[branch.parent!] + Int(Fibonacci.value(5 + branch.childOrdinal)))
        }
        var ties = 0
        for (a, b) in zip(organism.branches.dropFirst(), organism.branches.dropFirst(2)) {
            #expect((ages[a.id], a.parent!) < (ages[b.id], b.parent!))
            if ages[a.id] == ages[b.id] {
                ties += 1
                #expect(a.bornAt == b.bornAt)
            }
        }
        #expect(ties > 100)
    }

    @Test(arguments: [SimConfig.referenceLaw, .standard])
    func identifiersFollowBirthTimeThenParent(config: SimConfig) {
        let organism = grown(config, to: 45)
        #expect(organism.branches.map(\.id) == Array(0..<organism.branches.count))
        var ties = 0
        for (a, b) in zip(organism.branches.dropFirst(), organism.branches.dropFirst(2)) {
            #expect(a.bornAt < b.bornAt || (a.bornAt == b.bornAt && a.parent! < b.parent!))
            ties += a.bornAt == b.bornAt ? 1 : 0
        }
        if config == .referenceLaw { #expect(ties > 10) }
    }

    @Test(arguments: [SimConfig.referenceLaw, .standard])
    func everyMilestoneProducesExactlyOneChild(config: SimConfig) {
        let organism = grown(config, to: 45)
        for branch in organism.branches {
            let children = branch.children.map { organism.branch(id: $0)! }
            #expect(children.map(\.childOrdinal) == Array(0..<children.count))
            let unit = config.fibonacciUnit * branch.genome[.thresholdScale] * branch.scale
            #expect(children.map(\.attachS) == children.indices.map { unit * Fibonacci.value(5 + $0) })
            #expect(branch.nextThreshold == unit * Fibonacci.value(5 + children.count))
            #expect(branch.previousThreshold <= branch.length && branch.length <= branch.nextThreshold)
            for child in children {
                #expect(child.parent == branch.id)
                #expect(child.generation == branch.generation + 1)
                #expect(child.pathDistanceAtBase == branch.pathDistanceAtBase + child.attachS)
                #expect(child.lineage == organism.root.lineage)
            }
        }
        let listed = organism.branches.flatMap(\.children).sorted()
        #expect(listed == Array(1..<organism.branches.count))
    }

    // With the finer spacing milestones coincide with nodes; with the other they do not.
    @Test(arguments: [SimConfig.referenceLaw, .standard], [0.1, 0.137])
    func childrenStartExactlyOnTheirParents(law: SimConfig, spacing: Double) {
        var config = law
        config.latticeSpacing = spacing
        config.yolk = 2200  // no shortage; births are interpolated between nodes at a steady speed
        let organism = grown(config, to: 45)
        for child in organism.branches.dropFirst() {
            let parent = organism.branch(id: child.parent!)!
            let origin = parent.sample(at: child.attachS)
            #expect(simd_distance(child.nodes[0].position, origin.position) < 1e-9)
            #expect(abs(child.bornAt - origin.birth) < 1e-6)
            #expect(abs(simd_distance(child.nodes[0].position, parent.nodes[child.attachNode].position)
                        - (child.attachS - parent.nodes[child.attachNode].s)) < 1e-4)
            #expect(parent.nodes[child.attachNode].s <= child.attachS)
            if child.attachNode + 1 < parent.nodes.count {
                #expect(parent.nodes[child.attachNode + 1].s > child.attachS)
            }
        }
    }

    /// Azimuths of successive children about the parent's transported frame.
    private func azimuthSteps(_ parent: Branch, in organism: Organism) -> [Double] {
        let azimuths = parent.children.map { id -> Double in
            let child = organism.branch(id: id)!
            let frame = parent.sample(at: child.attachS).frame
            let tangent = child.nodes[0].frame.tangent
            return atan2(simd_dot(tangent, frame.binormal), simd_dot(tangent, frame.normal))
        }
        return zip(azimuths, azimuths.dropFirst()).map { a, b in
            (b - a).truncatingRemainder(dividingBy: 2 * .pi) + (b < a ? 2 * .pi : 0)
        }
    }

    @Test func successiveChildrenTurnByTheGoldenAngle() {
        let organism = grown(.referenceLaw, to: 45)
        let steps = organism.branches.flatMap { azimuthSteps($0, in: organism) }
        #expect(steps.count > 50)
        for step in steps { #expect(abs(step - Golden.goldenAngle) < 1e-9) }
    }

    @Test func standardDeviationsFromTheGoldenAngleAreSmallAndPresent() {
        let config = SimConfig.standard
        let organism = grown(config, to: 45)
        let errors = organism.branches.flatMap { azimuthSteps($0, in: organism) }
            .map { abs($0 - Golden.goldenAngle) }
        #expect(errors.count > 50)
        #expect(errors.max()! <= config.goldenAngleVariation + 1e-9)
        #expect(errors.max()! > config.goldenAngleVariation / 2)
    }

    @Test func parentsKeepGrowingAfterEveryBirth() {
        let organism = Organism(seed: 1, config: .standard)
        for _ in 0..<1500 {
            let before = organism.branches.map(\.length)
            organism.step()
            for (branch, length) in zip(organism.branches, before) {
                #expect(branch.length > length)
                #expect(branch.previousLength == length)
            }
        }
        #expect(organism.branches.count > 50)
    }

    @Test func scaleShrinksByPhiTowardAFloor() {
        var config = SimConfig.standard
        config.yolk = 2200  // no shortage while the law is under test
        let organism = grown(config, to: 55)
        for child in organism.branches.dropFirst() {
            let parent = organism.branch(id: child.parent!)!
            let ratio = parent.scale / child.scale
            #expect(ratio > 1 && ratio <= Golden.phi)
            #expect(child.scale > config.minimumScale)
            #expect(child.velocity == config.growthVelocity * child.genome[.growthVelocity] * child.scale)
            #expect(child.radius < parent.radius)
        }
        #expect(organism.branches.map(\.generation).max()! >= 6)
    }

    @Test func aChangeOfVelocityKeepsLengthAndMovesTheNextMilestone() {
        let organism = grown(.referenceLaw, to: 4)
        let root = organism.root
        organism.setVelocity(0.05, of: root)
        #expect(abs(root.length - 4) < 1e-9)
        organism.advance(ticks: 199)
        #expect(root.children.isEmpty)
        organism.advance(ticks: 2)
        #expect(root.children.count == 1)
        #expect(abs(organism.branch(id: 1)!.bornAt - 40) < 1e-6)

        organism.setVelocity(0, of: root)
        let length = root.length
        #expect(root.previousLength < length)  // still that of the latest step
        organism.step()
        #expect(root.previousLength == length)
        organism.advance(ticks: 1000)
        #expect(root.length == length)
        #expect(root.previousLength == length)
        #expect(root.children.count == 1)
    }

    @Test func stateBecomesGrowingWithTheFirstChild() {
        let organism = grown(.referenceLaw, to: 21)
        for branch in organism.branches {
            #expect(branch.state == (branch.children.isEmpty ? .embryonic : .growing))
        }
    }

    @Test func sameSeedSameDigest() {
        func digest(_ seed: UInt64, _ ticks: Int) -> UInt64 {
            let organism = Organism(seed: seed, config: .standard)
            organism.advance(ticks: ticks)
            return organism.stateDigest()
        }
        #expect(digest(7, 1500) == digest(7, 1500))
        #expect(digest(7, 1500) != digest(8, 1500))
        #expect(digest(7, 1500) != digest(7, 1501))
        #expect(digest(7, 0) != digest(8, 0))
    }

    @Test func differentSeedsGrowDifferentForms() {
        let a = grown(.standard, to: 21, seed: 7), b = grown(.standard, to: 21, seed: 8)
        let tips = [a, b].map { $0.root.sample(at: $0.root.length).position }
        #expect(simd_distance(tips[0], tips[1]) > 0.1)
    }

    @Test func revisionsReportWhatChanged() {
        let organism = grown(.referenceLaw, to: 7.9)
        #expect(organism.changedBranches(since: 0) == [0, 1])
        #expect(organism.changedBranches(since: organism.revision).isEmpty)

        // A change of velocity shows at once, and only if there is one.
        let branch = organism.branch(id: 1)!
        var seen = organism.revision
        organism.setVelocity(branch.velocity, of: branch)
        #expect(organism.changedBranches(since: seen).isEmpty)
        organism.setVelocity(0, of: branch)
        #expect(organism.changedBranches(since: seen) == [1])

        // The next step still changes its previous length; after that it is at rest.
        seen = organism.revision
        organism.step()
        #expect(organism.changedBranches(since: seen) == [0, 1])
        seen = organism.revision
        organism.advance(ticks: 10)
        #expect(organism.changedBranches(since: seen) == [0, 2])

        seen = organism.revision
        organism.setVelocity(0.2, of: branch)
        #expect(organism.changedBranches(since: seen) == [1])
        seen = organism.revision
        organism.step()
        #expect(organism.changedBranches(since: seen) == [0, 1, 2])
    }

    @Test func stoppingAndRestartingBetweenStepsLosesNoGrowth() {
        let organism = grown(.referenceLaw, to: 4), untouched = grown(.referenceLaw, to: 4)
        organism.setVelocity(0, of: organism.root)
        organism.setVelocity(0.2, of: organism.root)
        for each in [organism, untouched] { each.advance(ticks: 100) }
        #expect(abs(organism.root.length - untouched.root.length) < 1e-9)
        #expect(abs(organism.root.previousLength - untouched.root.previousLength) < 1e-9)
        #expect(organism.branches.count == untouched.branches.count)
    }

    @Test func missingBranchesAreNil() {
        let organism = grown(.referenceLaw, to: 8)
        #expect(organism.branch(id: 2)?.id == 2)
        #expect(organism.branch(id: 3) == nil)
        #expect(organism.branch(id: -1) == nil)
    }
}
