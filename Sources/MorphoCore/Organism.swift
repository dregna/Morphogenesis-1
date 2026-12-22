import simd

/// The living whole: one seed and everything that has grown from it. Development is a
/// pure function of the seed, the configuration and the number of steps.
public final class Organism {
    public let config: SimConfig
    public private(set) var tick = 0
    /// Simulation time in seconds.
    public var time: Double { Double(tick) * config.timeStep }
    /// In ascending ID order.
    public private(set) var branches: [Branch]
    /// The branches a step has to visit, in ascending ID order: those with a positive
    /// velocity, and those stopped since the latest step. The others cost nothing.
    private var growing: [Branch]
    private var nextID: BranchID = 1
    /// Increases with every change. Remember it to ask later what has changed since.
    public private(set) var revision = 1

    public var root: Branch { branches[0] }

    /// `seed` takes precedence over `config.seed`.
    public init(seed: UInt64, config: SimConfig) {
        var config = config
        config.seed = seed
        self.config = config
        let upright = Frame(tangent: SIMD3(0, 1, 0), normal: SIMD3(1, 0, 0))
        let root = Branch(id: 0, origin: .init(lineage: 0, frame: upright,
                                               random: RandomStream(seed: seed, label: "growth-0")),
                          config: config)
        root.revision = revision
        branches = [root]
        growing = root.velocity > 0 ? [root] : []
    }

    public func advance(ticks: Int) {
        for _ in 0..<ticks { step() }
    }

    /// Grows every active branch by one timestep. Children that emerge within the step
    /// use what remains of it, and so may their own children.
    public func step() {
        let end = Double(tick + 1) * config.timeStep

        var births = BirthQueue()
        var stopped: [Branch] = []
        for branch in growing {
            branch.beginStep()
            if branch.velocity == 0 { stopped.append(branch) }
            if branch.nextBirthTime <= end { births.insert(branch) }
        }
        if !stopped.isEmpty { growing.removeAll { $0.velocity == 0 } }

        while let parent = births.popFirst() {
            let origin = parent.passMilestone(childID: nextID, seed: config.seed, config: config)
            let child = Branch(id: nextID, origin: origin, config: config)
            nextID += 1
            branches.append(child)
            growing.append(child)
            for branch in [parent, child] where branch.nextBirthTime <= end { births.insert(branch) }
        }

        for branch in growing {
            branch.grow(to: end, config: config)
        }
        markChanged(growing + stopped)
        tick += 1
    }

    public func branch(id: BranchID) -> Branch? {
        let index = branches.firstIndex(notBelow: id)
        return index < branches.count && branches[index].id == id ? branches[index] : nil
    }

    /// The branches whose geometry or attributes changed after `revision`, ascending.
    public func changedBranches(since revision: Int) -> [BranchID] {
        branches.lazy.filter { $0.revision > revision }.map(\.id)
    }

    /// Changes how fast a branch grows from now on; zero suspends it.
    func setVelocity(_ velocity: Double, of branch: Branch) {
        guard velocity != branch.velocity else { return }
        branch.changeVelocity(to: velocity, at: time)
        markChanged([branch])
        // A stopped branch stays listed until the next step has brought its previous
        // length up to date.
        let index = growing.firstIndex(notBelow: branch.id)
        if velocity > 0, index == growing.count || growing[index] !== branch {
            growing.insert(branch, at: index)
        }
    }

    /// Records a change of geometry or attributes, so that `changedBranches` reports it.
    private func markChanged(_ branches: [Branch]) {
        revision += 1
        for branch in branches { branch.revision = revision }
    }

    /// A hash of all biological state by exact bit patterns.
    public func stateDigest() -> UInt64 {
        var digest = StateDigest()
        digest.add(config.seed)
        digest.add(tick)
        digest.add(time)
        digest.add(nextID)
        digest.add(branches.count)
        branches.forEach { $0.digest(into: &digest) }
        return digest.value
    }
}

/// Branches due to reach a milestone, by time and then by ID.
private struct BirthQueue {
    /// Descending, so that the first is cheap to remove.
    private var entries: [Branch] = []

    mutating func popFirst() -> Branch? {
        entries.popLast()
    }

    mutating func insert(_ branch: Branch) {
        let key = (branch.nextBirthTime, branch.id)
        let index = entries.partitioningIndex { ($0.nextBirthTime, $0.id) < key }
        entries.insert(branch, at: index)
    }
}

extension Array {
    /// Binary search: the first index at which `predicate` holds, given that it holds
    /// for every element after one for which it does.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if predicate(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

private extension Array where Element == Branch {
    func firstIndex(notBelow id: BranchID) -> Int {
        partitioningIndex { $0.id >= id }
    }
}
