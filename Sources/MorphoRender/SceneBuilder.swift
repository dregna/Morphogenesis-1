import Dispatch
import Foundation
import MorphoCore
import simd

/// Turns a living organism into updates for the renderer. It looks at the organism on whatever
/// thread owns that, and changes nothing in it. What it returns can be handed to another thread.
///
/// The first delta, and the first for another organism, replaces everything. Later ones contain
/// only the limbs that changed: new nodes at the tip, radii where they are different, and collars
/// where a limb or what it rises from has another shape. Webs and fans come along as they change.
public final class SceneBuilder {
    private weak var organism: Organism?
    private var life = UUID()
    private var revision = 0
    private var tick = 0
    /// When everything was sent last, and after how many ticks that is done again, see `SceneClock`.
    private var wholeTick = 0
    var renewal = SceneClock.renewal
    private(set) var forms: [BranchID: LimbForm] = [:]
    private(set) var sheets: [SheetKey: SheetForm] = [:]
    /// The fans that limbs run out into, and how far they do so.
    private var endings: [BranchID: (share: Float, length: Float)] = [:]
    /// How far up its line of ancestors a limb may still be inside of one.
    private static let ancestry = 5

    public init() {}

    /// The next delta replaces everything. To be called when the renderer has lost its scene: webs and fans then go
    /// on from where they were seen last, which a new builder could not know.
    public func startOver() { hasToStartOver = true }
    private var hasToStartOver = false

    public func delta(from organism: Organism) -> SceneDelta {
        let isDue = organism.tick - wholeTick >= renewal || hasToStartOver || !origin.suits(organism), isKnown = organism === self.organism
        let retired = isKnown && !isDue ? organism.retiredBranches(since: revision) : nil
        let isWhole = retired == nil
        if isWhole {
            (forms, endings) = ([:], [:])
            if !isKnown || organism.tick < tick { (sheets, life) = ([:], UUID()) }
            hasToStartOver = false
            wholeTick = organism.tick
            origin = SceneOrigin(for: organism)
        }
        self.organism = organism
        let base = isWhole ? nil : revision, previousTick = isWhole ? nil : tick, sheetTick = isWhole && sheets.isEmpty ? nil : tick
        let revisionBefore = revision
        let changed = isWhole ? organism.branches : organism.changedBranches(since: revision).map { organism.branch(id: $0)! }
        revision = organism.revision
        tick = organism.tick

        let removed = (retired ?? []).filter { forms[$0] != nil }
        for id in removed { forms.removeValue(forKey: id)!.mother.flatMap { forms[$0] }?.children.removeAll { $0.id == id } }

        // The forms themselves.
        for branch in changed where forms[branch.id] == nil {
            let form = LimbForm(branch, timeStep: organism.config.timeStep, origin: origin)
            forms[branch.id] = form
            if let mother = branch.parent { forms[mother]!.children.append(form) }
        }
        // An heir stands by itself once the axis that bore it has withered up to there.
        for branch in changed {
            guard let form = forms[branch.id], form.mother != branch.parent else { continue }
            form.mother.flatMap { forms[$0] }?.children.removeAll { $0 === form }
            form.mother = branch.parent
        }
        let updated = withThickenedMothers(changed, in: organism)
        let updatedForms = updated.map { forms[$0.id]! }
        Self.inParallel(updated.count) { index in
            let front = organism.witheringFront(on: updated[index])
            updatedForms[index].front = Float(front)
            updatedForms[index].room = EndRoom(of: updated[index], front: front, in: organism)
            updatedForms[index].update(from: updated[index], tick: organism.tick, previousTick: previousTick) {
                organism.branch(id: $0)!
            }
        }

        // Where they rise from each other.
        var unrooted = isWhole ? Array(forms.values) : []
        if !isWhole {
            round += 1
            for form in updatedForms where !form.changedLeaves.isEmpty || form.mother == nil && form.rooting.host != nil {
                addTouched(by: form, to: &unrooted)
            }
            // Also what still rose from a limb that is gone, further up than its mother.
            if !removed.isEmpty {
                let gone = Set(removed)
                for form in forms.values where form.touchedIn != round && form.rooting.host.map(gone.contains) ?? false {
                    form.touchedIn = round
                    unrooted.append(form)
                }
            }
        }
        let rooting = unrooted.sorted { $0.id < $1.id }
        var results = [Rooting](repeating: Rooting(), count: rooting.count)
        results.withUnsafeMutableBufferPointer { buffer in
            let buffer = UncheckedBuffer(buffer)
            Self.inParallel(rooting.count) { buffer.base[$0] = Rooting(of: rooting[$0], on: self.ancestors(of: rooting[$0])) }
        }
        let rerooted = zip(rooting, results).filter { $0.take($1, tick: tick, previousTick: previousTick) }.map(\.0.id)

        let (changedSheets, removedSheets, reended) = updateSheets(of: organism, since: revisionBefore, isWhole: isWhole, previousTick: sheetTick)
        let known = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        let updates = Set(known.keys).union(rerooted).union(reended).sorted().map { id in
            limbUpdate(forms[id]!, known[id] ?? organism.branch(id: id)!, isUpdated: known[id] != nil)
        }
        return SceneDelta(base: base, revision: revision, tick: tick, timeStep: organism.config.timeStep, origin: origin, hasDusk: organism.config.succession?.dusk != nil,
                          heirs: Set(organism.branches.lazy.filter { $0.isHeirOfItsMother || $0.parent == nil && $0.generation > 0 }.map(\.id)), life: life,
                          limbs: updates, removed: removed, sheets: changedSheets, removedSheets: removedSheets)
    }

    private func limbUpdate(_ form: LimbForm, _ branch: Branch, isUpdated: Bool) -> LimbUpdate {
        let firstShape = isUpdated ? form.firstNewShape : form.shapes.count
        let hasNewNodes = firstShape < form.shapes.count, hasNewGirths = isUpdated && form.hasNewGirths
        return LimbUpdate(
            id: form.id, host: form.rooting.host, record: form.record(of: branch, tick: tick, ending: endings[form.id] ?? (0, 0)), firstShape: firstShape,
            shapes: Array(form.shapes[firstShape...]),
            origins: hasNewNodes ? Array(form.origins[(firstShape / NodeStore.nodesPerPage)...]) : [],
            girths: hasNewGirths ? form.girths : [],
            bounds: hasNewNodes || hasNewGirths ? form.bounds : nil, collar: form.rooting.collar)
    }

    /// Also returns the limbs whose ends have to be drawn another way for it.
    private func updateSheets(of organism: Organism, since revision: Int, isWhole: Bool, previousTick: Int?) -> ([SheetUpdate], [SheetKey], Set<BranchID>) {
        // The organism tells of small changes later, and not of the last one before a sheet is gone.
        func wants(_ key: SheetKey) -> Bool {
            guard !isWhole, let form = sheets[key] else { return true }
            return form.vitality < Self.failing || SheetForm.isFading(form.limbs, in: organism)
        }
        let changedWebs = Set(isWhole ? [] : organism.changedMembranes(since: revision)), changedFans = Set(isWhole ? [] : organism.changedFans(since: revision))
        let webs = organism.membranes.filter { changedWebs.contains($0.id) || wants(SheetKey(isFan: false, id: $0.id)) }
        let fans = organism.fans.filter { changedFans.contains($0.id) || wants(SheetKey(isFan: true, id: $0.id)) }
        let removed = sheets.keys.filter { $0.isFan ? organism.fan(id: $0.id) == nil : organism.membrane(id: $0.id) == nil }.sorted()
        for key in removed { sheets[key] = nil }

        var reended: Set<BranchID> = []
        func form(_ key: SheetKey) -> SheetForm {
            let form = sheets[key] ?? SheetForm(key)
            sheets[key] = form
            return form
        }
        var updates = webs.map { form(SheetKey(isFan: false, id: $0.id)).update(from: $0, in: organism, previousTick: previousTick, origin: origin.place) }
        updates += fans.map { form(SheetKey(isFan: true, id: $0.id)).update(from: $0, in: organism, previousTick: previousTick, origin: origin.place) }

        var now: [BranchID: (share: Float, length: Float)] = [:]
        for fan in organism.fans where fan.place == .end {
            let grown = min(max(fan.reach / (2 * fan.gauge), 0), 1), sound = min(max(2.5 * fan.vitality, 0), 1)
            now[fan.branch] = (Float(grown * sound), Float(fan.root.length))
        }
        for id in Set(now.keys).union(endings.keys) where forms[id] != nil {
            let share = now[id]?.share ?? 0, before = endings[id]?.share ?? 0
            // Only what is to be seen.
            if abs(share - before) > 0.01 || (share != before && (share == 0 || share == 1)) { reended.insert(id) } else if endings[id] != nil { now[id]?.share = before }
        }
        endings = now
        return (updates, isWhole ? [] : removed, reended)
    }

    /// Sheets of less vitality are looked at every time.
    private static let failing: Float = 0.3

    /// Also the mothers whose girth depends on that of a changed child, see `carryStoutChildren`, or the way in which their end is broken off.
    private func withThickenedMothers(_ changed: [Branch], in organism: Organism) -> [Branch] {
        let ids = Set(changed.map(\.id))
        var mothers: Set<BranchID> = []
        for branch in changed {
            guard let id = branch.parent, !ids.contains(id) else { continue }
            let mother = organism.branch(id: id)!
            if forms[id]!.stoutChildren.contains(branch.id)
                || branch.standingRadius(at: 0) > mother.standingRadius(at: branch.attachS)
                || EndRoom.depends(on: branch, front: organism.witheringFront(on: mother)) { mothers.insert(id) }
        }
        return changed + mothers.sorted().map { organism.branch(id: $0)! }
    }

    /// The mother first.
    private func ancestors(of form: LimbForm) -> [LimbForm] {
        var ancestors: [LimbForm] = []
        ancestors.reserveCapacity(Self.ancestry)
        while ancestors.count < Self.ancestry, let mother = (ancestors.last ?? form).mother.flatMap({ forms[$0] }) { ancestors.append(mother) }
        return ancestors
    }

    /// Adds the limbs whose rooting may be different since `form` has changed: the limb itself, and
    /// those of its near descendants that have a changed stretch in their region.
    private func addTouched(by form: LimbForm, to unrooted: inout [LimbForm]) {
        func add(_ limb: LimbForm) {
            limb.touchedIn = round
            unrooted.append(limb)
        }
        if form.touchedIn != round { add(form) }
        let leaves = form.changedLeaves.map { form.bounds[0, $0] }
        func visit(_ limb: LimbForm, depth: Int) {
            for child in limb.children {
                if child.touchedIn != round {
                    let base = SIMD3<Float>(child.positions[1] - origin.place), region = Float(child.rooting.region)
                    if leaves.contains(where: {
                        simd_distance($0.center, base) < region + $0.reach + $0.girth * LimbForm.excess + 0.01
                    }) { add(child) }
                }
                if depth < Self.ancestry { visit(child, depth: depth + 1) }
            }
        }
        visit(form, depth: 1)
    }
    private var origin = SceneOrigin()
    /// Counts the updates, so that a limb is added once in each.
    private var round = 0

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
