import MorphoCore
import simd

/// Lets go of what has given way where nobody sees it.
///
/// No computer can hold all that ever grew. But nothing that is in the picture may fade or vanish: what has given way stands there in full form and full
/// light, however long, and is left out only once it, and all that stands on it, is out of the picture. From then on it stays away, and its shadow, which may
/// reach into the picture, goes slowly. The organism knows nothing of this, and keeps such limbs for long enough, see `Succession.dusk`.
struct Departed {
    /// Those of the present limbs that are left out, and since when.
    private(set) var limbs: [BranchID: Double] = [:]
    /// Where on the way from the seed the body begins, as `LimbRecord.pathDistance` has it: before that it is night. Far behind while the seed is there.
    /// For the shadows this moves on slowly.
    private(set) var start = -Self.never, shadowStart = -Self.never
    static let never: Float = 1e9
    /// Limbs that have given way and are still shown, for whoever wants to know how long that takes.
    private(set) var waiting = 0

    /// By the indices of limbs: how much of its shadow each still casts, and 2 if it is shown. By those of sheets whether they are left out.
    private var shades: [Float] = [], hiddenSheets: [Bool] = []
    /// The limb from which all that is shown hangs, and since when.
    private var head: (id: BranchID, since: Double, isSudden: Bool)?

    /// A limb is out of the picture if it is by this share of its distance beyond the margin, or smaller as a whole than so many pixels.
    private static let margin: Float = 0.06, least: Float = 1
    /// Seconds of the life in which the shadow of a limb goes that is left out, and in which it gets dark where the body begins, should that be seen.
    private static let shadowFade = 90.0, nightfall = 600.0

    func hides(limb index: Int) -> Bool { index < shades.count && shades[index] <= 1 }
    func hides(sheet index: Int) -> Bool { index < hiddenSheets.count && hiddenSheets[index] }
    /// The share of its shadow that a limb casts.
    func shade(limb index: Int) -> Float { index < shades.count ? min(shades[index], 1) : 1 }

    /// `lamp` is where things are whose shadows are finely drawn, and `thread` how far threads hang from a sheet, in units of its gauge.
    mutating func update(_ store: NodeStore, sheets: [MembraneStore.Sheet], heirs: Set<BranchID>, frustum: Frustum, lamp: Frustum?, frame: FrameUniforms, time: Double, thread: Float) {
        limbs = limbs.filter { store.limb($0.key).map { $0.record.life.dusk > 0 } ?? false }
        let isAtBeginning = head == nil
        if head.map({ store.limb($0.id) == nil }) ?? true {
            // Of a life that is shown for the first time the oldest limb is its beginning. If the head was forgotten in full view, night falls gradually.
            head = store.limbs.first { limbs[$0.id] == nil }.map { ($0.id, time, isAtBeginning) }
        }

        /// When a life is first shown nobody has seen any of it, so what is half forgotten by then need not come back.
        func isUnseen(_ limb: NodeStore.Limb) -> Bool { isAtBeginning && limb.record.life.dusk > 0.5 }
        func isInside(_ center: SIMD3<Float>, _ radius: Float) -> Bool {
            frustum.shows(center, radius + Self.margin * max(simd_distance(center, frustum.eye) - radius, 0))
        }
        func sees(_ limb: NodeStore.Limb, upTo end: Float = .infinity) -> Bool {
            let whole = limb.bounds.whole, radius = whole.reach + 1.2 * whole.girth, distance = max(simd_distance(whole.center, frustum.eye) - radius, Frustum.near)
            guard 2 * radius * frame.focalPixels > Self.least * distance, isInside(whole.center, radius) else { return false }
            let count = min(limb.bounds.count(at: 0), end == .infinity ? .max : Int(end / (limb.record.spacing * Float(LimbBounds.leafCells))) + 1)
            return (0..<count).contains { isInside(limb.bounds[0, $0].center, limb.bounds[0, $0].reach + 1.2 * limb.bounds[0, $0].girth) }
        }
        /// Its shadow could not go slowly, so that must be out of the picture as well.
        func sees(_ sheet: MembraneStore.Sheet) -> Bool {
            isInside(sheet.bounds.center, sheet.bounds.reach + thread * sheet.record.gauge) || lamp?.shows(sheet.bounds.center, sheet.bounds.reach) ?? false
        }

        if store.limbs.contains(where: { $0.record.life.dusk > 0 && limbs[$0.id] == nil }) {
            var isHeld = [Bool](repeating: false, count: store.indexCount)
            // What a sheet hangs on goes with it, or not at all.
            for sheet in sheets where !isAtBeginning && !hides(sheet: sheet.index) && sees(sheet) {
                isHeld[Int(sheet.record.limbA)] = true
                isHeld[Int(sheet.record.limbB)] = true
            }
            // What stands on a limb comes after it.
            for limb in store.limbs.reversed() where limbs[limb.id] == nil {
                if limb.record.life.dusk > 0, !isHeld[limb.index], limb.id != head?.id, !heirs.contains(limb.id), isUnseen(limb) || !sees(limb) {
                    limbs[limb.id] = time
                } else if !heirs.contains(limb.id), limb.record.host != LimbRecord.noLimb {
                    isHeld[Int(limb.record.host)] = true
                }
            }
            // The one from which all others hang goes when the beginning of its heir is out of the picture as well, which is dark from then on.
            if let id = head?.id, let old = store.limb(id), old.record.life.dusk > 0, !isHeld[old.index], isUnseen(old) || !sees(old),
               let heir = store.limbs.first(where: { $0.id > id && heirs.contains($0.id) && limbs[$0.id] == nil }) {
                let night = heir.record.pathDistance + Float(Branch.duskReach)
                let isSeen = !isUnseen(old) && (store.limbs.contains { $0.id != id && limbs[$0.id] == nil && $0.record.pathDistance < night && sees($0, upTo: night - $0.record.pathDistance) }
                    || sheets.contains { beginsInTheDark($0, store, start: heir.record.pathDistance) && !hides(sheet: $0.index) && sees($0) })
                if !isSeen {
                    limbs[id] = time
                    head = (heir.id, time, true)
                }
            }
        }

        shades = [Float](repeating: 2, count: store.indexCount)
        waiting = 0
        for limb in store.limbs {
            if let since = limbs[limb.id] { shades[limb.index] = time < since ? 0 : Float(max(1 - (time - since) / Self.shadowFade, 0)) } else if limb.record.life.dusk > 0 { waiting += 1 }
        }
        (start, shadowStart) = (-Self.never, -Self.never)
        if let head, let first = store.limb(head.id)?.record, first.generation > 0 {
            /// Before the night has fallen it ends so far before the limb.
            func nightEnds(after seconds: Double) -> Float { first.pathDistance - Float(Branch.duskReach * max(1 - max(time - head.since, 0) / seconds, 0)) }
            start = head.isSudden ? first.pathDistance : nightEnds(after: Self.nightfall)
            shadowStart = nightEnds(after: head.isSudden ? Self.shadowFade : Self.nightfall)
        }
        hiddenSheets = [Bool](repeating: false, count: (sheets.map(\.index).max() ?? -1) + 1)
        for sheet in sheets {
            hiddenSheets[sheet.index] = hides(limb: Int(sheet.record.limbA)) || hides(limb: Int(sheet.record.limbB)) || beginsInTheDark(sheet, store, start: start)
        }
    }

    private func beginsInTheDark(_ sheet: MembraneStore.Sheet, _ store: NodeStore, start: Float) -> Bool {
        guard start > -Self.never, let limb = store.limb(sheet.limb) else { return false }
        return limb.record.pathDistance + sheet.record.startA < start + 0.5 * Float(Branch.duskReach)
    }
}
