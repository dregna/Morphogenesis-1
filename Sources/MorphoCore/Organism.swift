import simd

/// The living whole: one seed and everything that has grown from it. Development is a
/// pure function of the seed, the configuration and the number of steps. Steering and
/// structure respond to the organism as it stands at each step, so their results depend
/// on the timestep; without them, equal times give equal organisms at any timestep.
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
    /// All branches by the step, modulo `structureInterval`, at which they adapt their
    /// structure. Each list is in ascending ID order.
    private var structureTurns: [[Branch]]
    /// Where the organism is, for steering and for `nearestSurface`.
    var tissue = SpatialHash()
    /// In ascending ID order.
    public internal(set) var membranes: [Membrane] = []
    /// How many branches each limb on a leading axis bears, itself included. Worked out from the branches when a life is loaded.
    private(set) var families: [BranchID: Int] = [:]
    var nextMembraneID = 1
    /// In ascending ID order.
    public internal(set) var fans: [Fan] = []
    var nextFanID = 1
    /// Where membranes and fans are, for steering and for the growth of fans. An entry's
    /// `branch` is the membrane's ID, or the fan's with a minus sign.
    var veil = SpatialHash()
    private(set) var nextID: BranchID = 1
    /// The living economy; idle unless `config.energyLimited`.
    var economy: Economy
    /// Time at which branches' `pulsePhase` was last brought up to date.
    public var economyTime: Double { economy.time }
    /// The biological event log.
    public internal(set) var events = EventLog()
    private(set) var archive = ArchiveQueue()
    /// Increases with every change. Remember it to ask later what has changed since.
    public internal(set) var revision = 1
    /// The latest retirements by revision.
    private var retirements: [(revision: Int, ids: [BranchID])] = []

    /// The limb to which all that live are joined.
    public var root: Branch {
        guard config.succession != nil else { return branches[0] }
        return branches.first { $0.isLiving && $0.feeder == nil && !$0.isCollapsing } ?? branches[0]
    }

    /// `seed` takes precedence over `config.seed`.
    public init(seed: UInt64, config: SimConfig, founder: Genome = Genome()) {
        var config = config
        config.seed = seed
        precondition(config.structureInterval > 0, "the structure interval must be positive")
        precondition(config.economyInterval > 0, "the economy interval must be positive")
        self.config = config
        economy = Economy(config: config)
        let upright = Frame(tangent: SIMD3(0, 1, 0), normal: SIMD3(1, 0, 0))
        let root = Branch(id: 0, origin: .init(lineage: 0, frame: upright, identity: seed, genome: founder,
                                               random: RandomStream(seed: seed, label: "growth")),
                          config: config)
        root.revision = revision
        branches = [root]
        growing = root.velocity > 0 ? [root] : []
        structureTurns = Array(repeating: [], count: config.structureInterval)
        welcome(root)
    }

    private func welcome(_ branch: Branch) {
        assignTurn(to: branch)
        branch.settle(in: &tissue)
    }

    private func assignTurn(to branch: Branch) {
        // By identity rather than ID, so that births elsewhere do not shift its turn.
        structureTurns[Int(branch.identity % UInt64(structureTurns.count))].append(branch)
    }

    /// All that has to be saved, as it is now. What follows from it is left out; see
    /// `init(reading:)`.
    func frozen() -> FrozenOrganism {
        FrozenOrganism(config: config, counters: [tick, nextID, revision, nextMembraneID, nextFanID],
                       retirements: retirements, economy: economy, events: events, archive: archive,
                       membranes: membranes, fans: fans, branches: branches, tissue: tissue)
    }

    /// Takes up a life where `FrozenOrganism.encode` left it. Throws a `SaveError` if anything
    /// is wrong with what it reads.
    init(reading reader: inout ByteReader) throws {
        config = try SimConfig(reading: &reader)
        tick = try reader.int(in: 0...Plausible.count, "tick")
        nextID = try reader.int(in: Plausible.ids, "next branch")
        revision = try reader.int(in: 0...Plausible.count, "revision")
        nextMembraneID = try reader.int(in: Plausible.ids, "next membrane")
        nextFanID = try reader.int(in: Plausible.ids, "next fan")
        for _ in 0..<(try reader.count(ofSize: 16, "retirements")) {
            let revision = try reader.int(in: 0...self.revision, "revision")
            let count = try reader.count(ofSize: 8, "retired branches")
            retirements.append((revision, try (0..<count).map { _ in try reader.int(in: Plausible.ids, "branch") }))
        }
        try reader.require(retirements.count <= Self.retirementMemory, "number of retirements")
        economy = try Economy(reading: &reader, config: config)
        events = try EventLog(reading: &reader)
        archive = try ArchiveQueue(reading: &reader)

        // Branches in order of ID, so that each finds its mother.
        let lines = try (0..<reader.count(ofSize: 124, "branches")).map { _ in try Centreline(reading: &reader) }
        try reader.require(!lines.isEmpty, "no branches")
        branches = []
        growing = []
        structureTurns = Array(repeating: [], count: config.structureInterval)
        let now = Double(tick) * config.timeStep
        for line in lines {
            let branch = try Branch(reading: &reader, line: line, find: { self.branch(id: $0) }, config: config, now: now)
            try reader.require(branch.id > branches.last?.id ?? -1 && branch.id < nextID && branch.revision <= revision,
                               "order of branches")
            branches.append(branch)
            if let family = branch.family { families[family, default: 0] += 1 }
            assignTurn(to: branch)
            // Those that have just stopped are to be visited once more.
            if branch.velocity > 0 || branch.previousLength != branch.length { growing.append(branch) }
        }
        try reader.require(branches.contains(where: \.isLiving), "nothing lives")
        // Whoever takes over the lead stands where the stump of the other ends.
        for branch in branches {
            guard let id = branch.successor, branch.children.contains(id), let heir = self.branch(id: id) else { continue }
            try reader.require(heir.attachS == branch.stump, "successor of branch \(branch.id)")
        }
        for branch in branches {
            let radii = try stride(from: 0, to: branch.line.count, by: Branch.tissueStride).map { _ in
                Double(try reader.float())
            }
            try reader.require(radii.allSatisfy { $0 >= 0 && $0 <= Plausible.radius }, "radius")
            branch.settle(in: &tissue, radii: radii)
        }

        membranes = try (0..<reader.count(ofSize: 200, "membranes")).map { _ in try Membrane(reading: &reader) }
        for index in membranes.indices {
            let membrane = membranes[index]
            guard let a = branch(id: membrane.branchA), let b = branch(id: membrane.branchB), a !== b,
                  membrane.id < nextMembraneID, index == 0 || membranes[index - 1].id < membrane.id,
                  membrane.rangeA.end <= a.length + a.spacing, membrane.rangeB.end <= b.length + b.spacing,
                  membrane.rangeA.length <= 1.001 * config.membraneLength * membrane.size,
                  membrane.revision <= revision else { throw SaveError.corrupt("membrane \(membrane.id)") }
            for branch in [a, b] { branch.membranes.append(membrane.id) }
            hang(&membranes[index], a, b)
        }
        fans = try (0..<reader.count(ofSize: 1000, "fans")).map { _ in try Fan(reading: &reader) }
        for index in fans.indices {
            let fan = fans[index]
            guard let limb = branch(id: fan.branch), fan.id < nextFanID, index == 0 || fans[index - 1].id < fan.id,
                  fan.root.end <= limb.length + limb.spacing, fan.root.length > 0,
                  fan.revision <= revision else { throw SaveError.corrupt("fan \(fan.id)") }
            limb.fans.append(fan.id)
            hang(&fans[index], on: limb)
        }
    }

    /// Brings a new branch to life and gives it a start from its parent's store.
    func emerge(_ origin: Branch.Origin) -> Branch {
        let child = Branch(id: nextID, origin: origin, config: config)
        nextID += 1
        branches.append(child)
        if let family = child.family { families[family, default: 0] += 1 }
        growing.append(child)
        welcome(child)
        if config.energyLimited, let mother = child.mother {
            // It starts with what its mother can give, and in her condition.
            let due = child.energy
            child.energy = min(due, mother.energy / 2)
            mother.energy -= child.energy
            // She must not die before the next accounts find the child.
            mother.ledger.livingChildren += 1
            child.vigor = mother.vigor
            child.outlook = mother.outlook
            if bearsBud(mother, endowment: due > 0 ? child.energy / due : 1) {
                setVelocity(0, of: child)
                child.state = .dormant
                // It has not moved yet, so the next step has nothing to bring up to date.
                growing.removeLast()
            }
        }
        if !child.mutations.isEmpty {
            economy.mutations += child.mutations.count
            let largest = child.mutations.map { abs($0.to / $0.from - 1) }.max()!
            events.record(.mutation, time: origin.time, branch: child, magnitude: largest)
        }
        return child
    }

    /// Removes branches whose tissue is gone, and archives them.
    func retire(_ retired: [Branch]) {
        // They have faded by now: a sheet lets go long before a dead limb is gone. Where what has grown stays, they are forgotten with it.
        let orphans = retired.flatMap(\.membranes)
        if !orphans.isEmpty { loseMembranes(Set(orphans).sorted()) }
        let bared = retired.flatMap(\.fans)
        if !bared.isEmpty { loseFans(bared.sorted()) }
        let ids = Set(retired.map(\.id))
        for branch in retired {
            branch.tissueHandles.forEach { tissue.remove($0) }
            if let family = branch.family { families[family] = families[family].flatMap { $0 > 1 ? $0 - 1 : nil } }
            archive.append(ArchivedBranch(branch, at: time))
        }
        branches.removeAll { ids.contains($0.id) }
        for turn in structureTurns.indices { structureTurns[turn].removeAll { ids.contains($0.id) } }
        growing.removeAll { ids.contains($0.id) }
        revision += 1
        retirements.append((revision, retired.map(\.id)))
        if retirements.count > Self.retirementMemory { retirements.removeFirst() }
    }

    private static let retirementMemory = 256

    /// The records of retired branches since the last call, oldest first. At most
    /// 4,096 wait here; if nobody asks, the oldest are lost.
    public func drainArchive() -> [ArchivedBranch] { archive.drain() }

    /// The branches that ceased to exist after `revision`, or nil if that is too long ago
    /// to tell; then compare with `branches`.
    public func retiredBranches(since revision: Int) -> [BranchID]? {
        if retirements.count == Self.retirementMemory, retirements[0].revision > revision + 1 { return nil }
        return retirements.filter { $0.revision > revision }.flatMap(\.ids)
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
            let origin = parent.passMilestone(childID: nextID, isHeir: expectsHeir(from: parent), config: config, tissue: &tissue)
            let child = emerge(origin)
            events.record(.branch, time: origin.time, branch: child)
            for branch in [parent, child] where branch.nextBirthTime <= end { births.insert(branch) }
        }

        var sensing: [Branch] = []
        for branch in growing where branch.grow(to: end, config: config, tissue: &tissue) {
            sensing.append(branch)
        }
        tick += 1
        // Only now that all tissue is in place, so that no tip sees more of the step than
        // another.
        if config.steeringStrength > 0 {
            var buffer: [SpatialHash.Entry] = []
            let source = config.succession?.dusk == nil ? nil : root.line.landmark(near: max(root.rear, 0))
            for branch in sensing { branch.sense(tissue, veil: veil, source: source, config: config, buffer: &buffer) }
        }
        for branch in growing where branch.length == branch.closingLength && branch.velocity > 0 { settle(branch) }
        markChanged(growing)
        if !stopped.isEmpty { markChanged(stopped) }
        if config.thickening > 0 { adaptStructure() }
        if config.energyLimited { runEconomy() }
    }

    /// Lets the branches whose turn it is adapt their radii to what they carry.
    private func adaptStructure() {
        var changed: [Branch] = []
        // Children before their parents.
        for branch in structureTurns[tick % structureTurns.count].reversed() where branch.isLiving {
            let children = branch.children.map { self.branch(id: $0)! }
            if branch.strengthen(children: children, time: time, config: config) {
                changed.append(branch)
            } else if branch.velocity == 0 {
                continue
            }
            branch.refresh(&tissue)
        }
        if !changed.isEmpty { markChanged(changed) }
    }

    public func branch(id: BranchID) -> Branch? {
        let index = branches.firstIndex(notBelow: id)
        return index < branches.count && branches[index].id == id ? branches[index] : nil
    }

    /// The branches that changed after `revision`, ascending. Retired ones are not among
    /// them; see `retiredBranches(since:)`.
    ///
    /// Reported in the step in which they happen: birth, growth, a change of velocity, a
    /// change of `state`, `children`, `scars`, `diedAt`, `fusedTo`, `isEngulfed` or
    /// `closingLength`, and radii that adapt to a new load or age, which they do in steps
    /// of about 1%.
    ///
    /// Reported once they have moved far enough since the last report, which is checked
    /// every `economyInterval` steps: `glow`, `vigor`, `damage` and `porosity` by more than
    /// 0.05, `pulseVelocity` by more than 0.1, and `decay`, with the radii that follow from
    /// it, by more than 0.01.
    ///
    /// `energy` and `pulsePhase` change all the time and are never reported for their own
    /// sake. The phase follows from `pulseVelocity` and `economyTime`.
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
    func markChanged(_ branches: [Branch]) {
        revision += 1
        for branch in branches { branch.revision = revision }
    }

    /// Every mutation on the way from the founder to this branch, oldest first. In a life with a `Succession` the oldest limbs are gone,
    /// and with them the beginning of the list: it goes back as far as there are limbs in one line, dead ones and those that the lead has
    /// passed on from included.
    public func mutationHistory(of id: BranchID) -> [(branch: BranchID, mutation: Mutation)] {
        var history: [(branch: BranchID, mutation: Mutation)] = []
        var next = branch(id: id)
        while let current = next {
            history += current.mutations.reversed().map { (current.id, $0) }
            next = current.forebear.flatMap { branch(id: $0) }
        }
        return history.reversed()
    }

    /// A hash of all state that bears on the future or records the past, by exact bit
    /// patterns. Left out is what only serves observers: revisions, what was last
    /// reported, and the records waiting in the archive, which depend on who collects them.
    /// No observer can change the digest.
    public func stateDigest() -> UInt64 {
        var digest = StateDigest()
        config.digest(into: &digest)
        digest.add(tick)
        digest.add(time)
        digest.add(nextID)
        digest.add(branches.count)
        branches.forEach { $0.digest(into: &digest, tissue: tissue) }
        // Those that the next step has to visit, some of which may have just stopped.
        growing.forEach { digest.add($0.id) }
        digest.add(nextMembraneID)
        digest.add(membranes.count)
        membranes.forEach { $0.digest(into: &digest) }
        digest.add(nextFanID)
        digest.add(fans.count)
        fans.forEach { $0.digest(into: &digest) }
        for branch in branches {
            digest.add(branch.fanCount)
            digest.add(branch.fanRestUntil)
        }
        economy.digest(into: &digest)
        events.digest(into: &digest)
        digest.add(archive.total)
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
