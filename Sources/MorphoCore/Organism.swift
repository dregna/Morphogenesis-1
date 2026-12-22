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
    private var nextMembraneID = 1
    /// In ascending ID order.
    public internal(set) var fans: [Fan] = []
    private var nextFanID = 1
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
    public private(set) var revision = 1
    /// The latest retirements by revision.
    private var retirements: [(revision: Int, ids: [BranchID])] = []

    public var root: Branch { branches[0] }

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
        // By identity rather than ID, so that births elsewhere do not shift its turn.
        structureTurns[Int(branch.identity % UInt64(structureTurns.count))].append(branch)
        branch.settle(in: &tissue)
    }

    /// Brings a new branch to life and gives it a start from its parent's store.
    func emerge(_ origin: Branch.Origin) -> Branch {
        let child = Branch(id: nextID, origin: origin, config: config)
        nextID += 1
        branches.append(child)
        growing.append(child)
        welcome(child)
        if config.energyLimited, let mother = child.mother {
            // It starts with what its mother can give, and in her condition.
            child.energy = min(child.energy, mother.energy / 2)
            mother.energy -= child.energy
            // She must not die before the next accounts find the child.
            mother.ledger.livingChildren += 1
            child.vigor = mother.vigor
            child.outlook = mother.outlook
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
        // They have faded by now: a sheet lets go long before a dead limb is gone.
        let orphans = retired.flatMap(\.membranes)
        if !orphans.isEmpty { loseMembranes(Set(orphans).sorted()) }
        let bared = retired.flatMap(\.fans)
        if !bared.isEmpty { loseFans(bared.sorted()) }
        let ids = Set(retired.map(\.id))
        for branch in retired {
            branch.tissueHandles.forEach { tissue.remove($0) }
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
            let origin = parent.passMilestone(childID: nextID, config: config, tissue: &tissue)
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
            for branch in sensing { branch.sense(tissue, veil: veil, config: config, buffer: &buffer) }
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

    // MARK: Membranes

    public func membrane(id: Int) -> Membrane? {
        membraneIndex(id: id).map { membranes[$0] }
    }

    private func membraneIndex(id: Int) -> Int? {
        let index = membranes.partitioningIndex { $0.id >= id }
        return index < membranes.count && membranes[index].id == id ? index : nil
    }

    /// The membranes that changed after `revision`, ascending. Those that are gone are not
    /// among them: they are no longer in `membranes`, and `revision` has risen.
    ///
    /// Reported in the step in which they happen: formation, and any change of the ranges.
    /// Reported once they have moved by more than 0.05 since the last report: `tension`,
    /// `perforation`, `ruffle`, `vitality` and `tear`. Lengths once they have moved by
    /// more than 3 % of what was reported: `size`, and `thickness`, by no less than 0.001 ×
    /// `size`. `age` and `energy` change all the time and are never reported.
    public func changedMembranes(since revision: Int) -> [Int] {
        membranes.lazy.filter { $0.revision > revision }.map(\.id)
    }

    func addMembrane(_ site: MembraneSite, seed: UInt32) -> Int {
        var membrane = Membrane(id: nextMembraneID, site: site, seed: seed)
        nextMembraneID += 1
        revision += 1
        membrane.revision = revision
        membranes.append(membrane)
        site.a.membranes.append(membrane.id)
        site.b.membranes.append(membrane.id)
        return membrane.id
    }

    func markMembranesChanged(_ indices: [Int]) {
        revision += 1
        for index in indices { membranes[index].revision = revision }
    }

    /// `ids` must be of present membranes.
    func removeMembranes(_ ids: [Int]) {
        for id in ids {
            let membrane = membranes.remove(at: membraneIndex(id: id)!)
            membrane.handles.forEach { veil.remove($0) }
            for end in [membrane.branchA, membrane.branchB] { branch(id: end)?.membranes.removeAll { $0 == id } }
        }
        revision += 1
    }

    // MARK: Fans

    public func fan(id: Int) -> Fan? {
        fanIndex(id: id).map { fans[$0] }
    }

    private func fanIndex(id: Int) -> Int? {
        let index = fans.partitioningIndex { $0.id >= id }
        return index < fans.count && fans[index].id == id ? index : nil
    }

    /// The fans that changed after `revision`, ascending. Those that are gone are not among
    /// them: they are no longer in `fans`, and `revision` has risen.
    ///
    /// Reported in the step in which they happen: formation, and any growth of a rib. The
    /// attributes that fans share with membranes are reported as `changedMembranes` says.
    public func changedFans(since revision: Int) -> [Int] {
        fans.lazy.filter { $0.revision > revision }.map(\.id)
    }

    func addFan(_ site: FanSite, ribs: [Fan.Rib], seed: UInt32) -> Int {
        var fan = Fan(id: nextFanID, site: site, ribs: ribs, seed: seed)
        nextFanID += 1
        revision += 1
        fan.revision = revision
        fans.append(fan)
        site.branch.fans.append(fan.id)
        return fan.id
    }

    func markFansChanged(_ indices: [Int]) {
        revision += 1
        for index in indices { fans[index].revision = revision }
    }

    /// `ids` must be of present fans.
    func removeFans(_ ids: [Int]) {
        for id in ids {
            let fan = fans.remove(at: fanIndex(id: id)!)
            fan.handles.forEach { veil.remove($0) }
            branch(id: fan.branch)?.fans.removeAll { $0 == id }
        }
        revision += 1
    }

    /// Every mutation on the way from the founder to this branch, oldest first.
    public func mutationHistory(of id: BranchID) -> [(branch: BranchID, mutation: Mutation)] {
        var history: [(branch: BranchID, mutation: Mutation)] = []
        var next = branch(id: id)
        while let current = next {
            history += current.mutations.reversed().map { (current.id, $0) }
            next = current.parent.flatMap { branch(id: $0) }
        }
        return history.reversed()
    }

    /// The branch surface nearest to `point`, if any is within `limit`. The distance is
    /// negative inside the tissue. Equal distances go to the lower ID. Membranes and
    /// fans do not count.
    public func nearestSurface(to point: SIMD3<Double>, within limit: Double)
        -> (distance: Double, branch: BranchID)? {
        // Search outward, so that the cost depends on how near the surface is.
        var reach = min(limit, 0.25)
        while true {
            if let found = nearestSurface(to: point, searching: reach), found.distance <= reach { return found }
            if reach >= limit { return nil }
            reach = min(limit, reach * 2)
        }
    }

    /// Finds the nearest surface provided that it is at most `reach` away.
    private func nearestSurface(to point: SIMD3<Double>, searching reach: Double)
        -> (distance: Double, branch: BranchID)? {
        // A ball stands for the tissue up to the next one, which is no thicker. Its radius
        // may lag behind by the growth since the branch's last turn, in which tissue widens
        // by less than the length grown.
        let fastest = config.growthVelocity * Trait.growthVelocity.range.upperBound
        let lag = fastest * config.timeStep * Double(config.structureInterval)
        // The founder's horn is the exception: it widens by less than half the distance.
        let gap = config.latticeSpacing * Double(Branch.tissueStride) * 1.5
        // Decaying tissue may already be a little thinner than its balls.
        let slack = 0.05
        var near: [SpatialHash.Entry] = []
        tissue.collect(around: point, reach: reach + gap + lag, into: &near)
        // No ball is nearer than the surface, which rules out most of what was found.
        func clearance(_ entry: SpatialHash.Entry) -> Double {
            simd_distance(entry.position, point) - Double(entry.radius)
        }
        let atMost = (near.lazy.filter { $0.radius > 0 }.map(clearance).min() ?? 0) + slack
        var candidates: [(bound: Double, branch: Branch, node: Int)] = []
        for entry in near where clearance(entry) - gap - lag <= atMost && entry.radius > 0 {
            let branch = self.branch(id: entry.branch)!
            let bound = clearance(entry) - (gap + lag) * branch.scale
            if bound <= atMost { candidates.append((bound, branch, entry.node)) }
        }
        candidates.sort { ($0.bound, $0.branch.id, $0.node) < ($1.bound, $1.branch.id, $1.node) }

        var best: (distance: Double, branch: BranchID)?
        for candidate in candidates {
            if let best, candidate.bound > best.distance { break }
            guard let distance = candidate.branch.surfaceDistance(
                to: point, fromNode: candidate.node, limit: best?.distance ?? reach) else { continue }
            if best == nil || (distance, candidate.branch.id) < best! { best = (distance, candidate.branch.id) }
        }
        return best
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
