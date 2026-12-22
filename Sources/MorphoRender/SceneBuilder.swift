import Dispatch
import MorphoCore
import simd

/// Turns a living organism into updates for the renderer. It looks at the organism on whatever
/// thread owns that, and changes nothing in it. What it returns can be handed to another thread.
///
/// The first delta, and the first for another organism, replaces everything. Later ones contain
/// only the limbs that changed: new nodes at the tip, radii where they are different, and collars
/// where a limb or what it rises from has another shape.
public final class SceneBuilder {
    private weak var organism: Organism?
    private var revision = 0
    private var tick = 0
    /// When everything was sent last, and after how many ticks that is done again, see `SceneClock`.
    private var wholeTick = 0
    var renewal = SceneClock.renewal
    private(set) var forms: [BranchID: LimbForm] = [:]
    /// How far up its line of ancestors a limb may still be inside of one.
    private static let ancestry = 5

    public init() {}

    public func delta(from organism: Organism) -> SceneDelta {
        let isDue = organism.tick - wholeTick >= renewal
        let retired = organism === self.organism && !isDue ? organism.retiredBranches(since: revision) : nil
        let isWhole = retired == nil
        if isWhole {
            forms = [:]
            wholeTick = organism.tick
        }
        self.organism = organism
        let base = isWhole ? nil : revision, previousTick = isWhole ? nil : tick
        let changed = isWhole ? organism.branches : organism.changedBranches(since: revision).map { organism.branch(id: $0)! }
        revision = organism.revision
        tick = organism.tick

        let removed = (retired ?? []).filter { forms[$0] != nil }
        for id in removed { forms.removeValue(forKey: id)!.mother.flatMap { forms[$0] }?.children.removeAll { $0 == id } }

        // The forms themselves.
        for branch in changed where forms[branch.id] == nil {
            forms[branch.id] = LimbForm(branch, timeStep: organism.config.timeStep)
            if let mother = branch.parent { forms[mother]!.children.append(branch.id) }
        }
        let updated = withThickenedMothers(changed, in: organism)
        let updatedForms = updated.map { forms[$0.id]! }
        Self.inParallel(updated.count) { index in
            updatedForms[index].update(from: updated[index], tick: organism.tick, previousTick: previousTick) {
                organism.branch(id: $0)!
            }
        }

        // Where they rise from each other.
        var unrooted: Set<BranchID> = isWhole ? Set(forms.keys) : []
        if !isWhole { for form in updatedForms where !form.changedLeaves.isEmpty { addTouched(by: form, to: &unrooted) } }
        let rooting = unrooted.sorted().map { forms[$0]! }
        let ancestors = rooting.map(ancestors(of:))
        var results = [Rooting](repeating: Rooting(), count: rooting.count)
        results.withUnsafeMutableBufferPointer { buffer in
            let buffer = UncheckedBuffer(buffer)
            Self.inParallel(rooting.count) { buffer.base[$0] = Rooting(of: rooting[$0], on: ancestors[$0]) }
        }
        let rerooted = zip(rooting, results).filter { $0.take($1, tick: tick, previousTick: previousTick) }.map(\.0.id)

        let known = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        let updates = Set(known.keys).union(rerooted).sorted().map { id in
            limbUpdate(forms[id]!, known[id] ?? organism.branch(id: id)!, isUpdated: known[id] != nil, economyTime: organism.economyTime)
        }
        return SceneDelta(base: base, revision: revision, tick: tick, timeStep: organism.config.timeStep,
                          limbs: updates, removed: removed)
    }

    private func limbUpdate(_ form: LimbForm, _ branch: Branch, isUpdated: Bool, economyTime: Double) -> LimbUpdate {
        let firstShape = isUpdated ? form.firstNewShape : form.shapes.count
        let hasNewNodes = firstShape < form.shapes.count, hasNewGirths = isUpdated && form.hasNewGirths
        return LimbUpdate(
            id: form.id, host: form.rooting.host, record: form.record(of: branch, tick: tick, economyTime: economyTime), firstShape: firstShape,
            shapes: Array(form.shapes[firstShape...]),
            origins: hasNewNodes ? Array(form.origins[(firstShape / NodeStore.nodesPerPage)...]) : [],
            girths: hasNewGirths ? form.girths : [],
            bounds: hasNewNodes || hasNewGirths ? form.bounds : nil, collar: form.rooting.collar)
    }

    /// Also the mothers whose girth depends on that of a changed child, see `carryStoutChildren`.
    private func withThickenedMothers(_ changed: [Branch], in organism: Organism) -> [Branch] {
        let ids = Set(changed.map(\.id))
        var mothers: Set<BranchID> = []
        for branch in changed {
            guard let id = branch.parent, !ids.contains(id) else { continue }
            let mother = organism.branch(id: id)!
            if forms[id]!.stoutChildren.contains(branch.id)
                || branch.tissueRadius(at: 0) > mother.tissueRadius(at: branch.attachS) { mothers.insert(id) }
        }
        return changed + mothers.sorted().map { organism.branch(id: $0)! }
    }

    /// The mother first.
    private func ancestors(of form: LimbForm) -> [LimbForm] {
        var ancestors: [LimbForm] = []
        while ancestors.count < Self.ancestry, let id = (ancestors.last ?? form).mother { ancestors.append(forms[id]!) }
        return ancestors
    }

    /// Adds the limbs whose rooting may be different since `form` has changed: the limb itself, and
    /// those of its near descendants that have a changed stretch in their region.
    private func addTouched(by form: LimbForm, to unrooted: inout Set<BranchID>) {
        unrooted.insert(form.id)
        let leaves = form.changedLeaves.map { form.bounds[0, $0] }
        func visit(_ limb: LimbForm, depth: Int) {
            for id in limb.children {
                let child = forms[id]!
                if !unrooted.contains(id) {
                    let base = SIMD3<Float>(child.positions[1]), region = Float(child.rooting.region)
                    if leaves.contains(where: {
                        simd_distance($0.center, base) < region + $0.reach + $0.girth * LimbForm.excess + 0.01
                    }) { unrooted.insert(id) }
                }
                if depth < Self.ancestry { visit(child, depth: depth + 1) }
            }
        }
        visit(form, depth: 1)
    }

    private static func inParallel(_ count: Int, _ work: (Int) -> Void) {
        let batch = 16
        guard count > batch else { return (0..<count).forEach(work) }
        DispatchQueue.concurrentPerform(iterations: (count + batch - 1) / batch) { index in
            for item in (index * batch)..<min((index + 1) * batch, count) { work(item) }
        }
    }
}

/// Every element is written by one thread only.
private struct UncheckedBuffer<Element>: @unchecked Sendable {
    let base: UnsafeMutablePointer<Element>

    init(_ buffer: UnsafeMutableBufferPointer<Element>) {
        base = buffer.baseAddress ?? UnsafeMutablePointer(bitPattern: 1)!
    }
}
