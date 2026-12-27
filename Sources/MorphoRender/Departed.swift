import MorphoCore
import simd

/// Lets go of what has given way where nobody sees it.
///
/// No computer can hold all that ever grew. But nothing that is in the picture may fade or vanish: what has given way stands there in full form and full
/// light, however long, and is left out only once it, and all that stands on it, is out of the picture. From then on it stays away.
/// The organism knows nothing of this, and keeps such limbs for long enough, see `Succession.dusk`.
struct Departed {
    /// Those of the present limbs that are left out.
    private(set) var limbs: Set<BranchID> = []
    /// By the indices of limbs, and of sheets.
    private(set) var hidesLimb: [Bool] = [], hidesSheet: [Bool] = []
    /// Where on the way from the seed the body begins, as `LimbRecord.pathDistance` has it: before that it is night. Far behind while the seed is there.
    private(set) var start = -Self.never
    static let never: Float = 1e9
    /// The limb from which all that is shown hangs.
    private var head: BranchID?
    /// Limbs that have given way and are still shown, for whoever wants to know how long that takes.
    private(set) var waiting = 0

    /// A limb is out of the picture if it is by this share of its distance beyond the margin, or smaller than so many pixels.
    private static let margin: Float = 0.06, least: Float = 1

    mutating func update(_ store: NodeStore, sheets: [MembraneStore.Sheet], heirs: Set<BranchID>, frustum: Frustum, frame: FrameUniforms) {
        let all = store.limbs
        var goes: [Int] = [], places: [BranchID: Int] = [:]
        for (place, limb) in all.enumerated() {
            places[limb.id] = place
            if limb.record.life.dusk > 0 { goes.append(place) }
        }
        limbs = limbs.filter { id in places[id].map { all[$0].record.life.dusk > 0 } ?? false }
        if head == nil || places[head!] == nil {
            // Of a life that is shown for the first time the oldest limb is its beginning, and so it is should the head have been let go in full view.
            head = all.first { !limbs.contains($0.id) }?.id
        }

        func sees(_ limb: NodeStore.Limb, upTo end: Float = .infinity) -> Bool {
            func sees(_ center: SIMD3<Float>, _ radius: Float) -> Bool {
                let distance = max(simd_distance(center, frustum.eye) - radius, Frustum.near)
                return 2 * radius * frame.focalPixels > Self.least * distance && frustum.shows(center, radius + Self.margin * distance)
            }
            let whole = limb.bounds.whole
            guard sees(whole.center, whole.reach + 1.2 * whole.girth) else { return false }
            let count = min(limb.bounds.count(at: 0), end == .infinity ? .max : Int(end / (limb.record.spacing * Float(LimbBounds.leafCells))) + 1)
            return (0..<count).contains { sees(limb.bounds[0, $0].center, limb.bounds[0, $0].reach + 1.2 * limb.bounds[0, $0].girth) }
        }
        var isHeld = [Bool](repeating: false, count: store.indexCount), byIndex = [Int](repeating: -1, count: store.indexCount)
        for (place, limb) in all.enumerated() { byIndex[limb.index] = place }
        if !goes.isEmpty {
            // What a sheet hangs on goes with it, or not at all.
            for sheet in sheets where frustum.shows(sheet.bounds.center, sheet.bounds.reach) {
                for index in [sheet.record.limbA, sheet.record.limbB] where Int(index) < isHeld.count {
                    if !hides(Int(index)) { isHeld[Int(index)] = true }
                }
            }
            // What stands on a limb comes after it.
            for limb in all.reversed() where !limbs.contains(limb.id) {
                let isPassedOver = limb.record.life.dusk > 0 && !isHeld[limb.index] && limb.id != head && !heirs.contains(limb.id)
                if isPassedOver, !sees(limb) {
                    limbs.insert(limb.id)
                } else if !heirs.contains(limb.id), limb.record.host != LimbRecord.noLimb {
                    isHeld[Int(limb.record.host)] = true
                }
            }
            // The one from which all others hang goes when the beginning of its heir is out of the picture as well, which is dark from then on.
            if let id = head, let place = places[id], all[place].record.life.dusk > 0, !isHeld[all[place].index], !sees(all[place]),
               let heir = all.first(where: { $0.id > id && heirs.contains($0.id) && !limbs.contains($0.id) }) {
                let night = heir.record.pathDistance + Float(Branch.duskReach)
                if !all.contains(where: { $0.id != id && !limbs.contains($0.id) && $0.record.pathDistance < night && sees($0, upTo: night - $0.record.pathDistance) }) {
                    limbs.insert(id)
                    head = heir.id
                }
            }
        }

        hidesLimb = [Bool](repeating: false, count: store.indexCount)
        for id in limbs { hidesLimb[all[places[id]!].index] = true }
        waiting = goes.count - limbs.count
        let first = head.flatMap { places[$0] }.map { all[$0].record }
        start = first.map { $0.generation == 0 ? -Self.never : $0.pathDistance } ?? -Self.never
        hidesSheet = [Bool](repeating: false, count: (sheets.map(\.index).max() ?? -1) + 1)
        for sheet in sheets {
            let record = sheet.record, a = Int(record.limbA), b = Int(record.limbB)
            hidesSheet[sheet.index] = hides(a) || hides(b) || start > -Self.never && all[byIndex[a]].record.pathDistance + record.startA < start + 0.5 * Float(Branch.duskReach)
        }
    }

    func hides(_ index: Int) -> Bool { index < hidesLimb.count && hidesLimb[index] }
}
