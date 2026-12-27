import Metal
import MorphoCore
import simd

/// Everything about webs and fans that is on the GPU: one record each. It shares the staging area of the
/// limbs, so what holds for their updates holds for these.
final class MembraneStore {
    struct Sheet {
        let key: SheetKey
        /// Its index in the buffer of records.
        let index: Int
        /// The first of those that bear it.
        let limb: BranchID
        var record: SheetRecord
        var bounds: SheetBounds
    }

    /// In ascending order, so that the order of drawing does not depend on the past.
    private(set) var sheets: [Sheet] = []
    private var vacantIndices: [Int] = []
    private(set) var usedIndices = 0
    let records: GPUBuffer<SheetRecord>
    private let staging: StagingArea

    init(device: MTLDevice, staging: StagingArea) throws {
        self.staging = staging
        records = try GPUBuffer(device: device, capacity: 1 << 8, label: "sheets")
    }

    /// `limbs` must have taken over the same delta before.
    func apply(_ delta: SceneDelta, limbs: NodeStore) throws {
        if delta.base == nil { (sheets, vacantIndices, usedIndices) = ([], [], 0) }
        if !delta.removedSheets.isEmpty {
            let removed = Set(delta.removedSheets)
            for sheet in sheets where removed.contains(sheet.key) { vacantIndices.append(sheet.index) }
            sheets.removeAll { removed.contains($0.key) }
        }
        for update in delta.sheets {
            guard let a = limbs.limb(update.limbs.0), let b = limbs.limb(update.limbs.1) else { throw RenderError.failed("a sheet came without the limbs that bear it") }
            var record = update.record
            (record.limbA, record.limbB) = (UInt32(a.index), UInt32(b.index))
            let place = sheets.partitioningIndex { $0.key >= update.key }
            if place < sheets.count, sheets[place].key == update.key {
                (sheets[place].record, sheets[place].bounds) = (record, update.bounds)
            } else {
                let index = vacantIndices.popLast() ?? usedIndices
                usedIndices = max(usedIndices, index + 1)
                sheets.insert(Sheet(key: update.key, index: index, limb: update.limbs.0, record: record, bounds: update.bounds), at: place)
            }
            try records.reserve(usedIndices, staging: staging)
            try records.write([record], at: sheets[place].index, staging: staging)
        }
    }
}
