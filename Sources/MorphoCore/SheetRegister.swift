/// How membranes and fans come to belong to the organism, are found, and are let go.
extension Organism {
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
}
