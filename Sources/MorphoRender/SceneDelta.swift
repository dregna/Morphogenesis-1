import Foundation
import MorphoCore
import simd

/// What has to change for the drawn organism to be as the living one was at `revision`. Shares
/// nothing with the organism, so it may be applied on any thread and at any time, but in order.
///
/// Sheets (`Membrane`, `Fan`) have their own list beside `limbs`.
public struct SceneDelta: @unchecked Sendable {
    /// The revision that this builds on; nil if it replaces everything.
    public let base: Int?
    public let revision: Int
    public let tick: Int
    public let timeStep: Double
    /// All places in it are as seen from here. The same as in the delta before it, unless it replaces everything.
    let origin: SceneOrigin
    /// Whether what has grown stays in full form, see `Succession.dusk`, until `Departed` lets go of it. Then no front of withering is ever seen, but what it does to limbs is to be reckoned with all the same.
    let hasDusk: Bool
    /// The limbs that have taken over the lead from another, see `Branch.isHeirOfItsMother`, also where that is gone by now.
    let heirs: Set<BranchID>
    /// Which life it is: IDs of limbs come again in others.
    let life: UUID
    /// In ascending order of ID.
    let limbs: [LimbUpdate]
    let removed: [BranchID]
    /// In ascending order of their keys. Only of limbs that are there.
    let sheets: [SheetUpdate]
    let removedSheets: [SheetKey]

    /// Number of limbs with changes.
    public var changedLimbs: Int { limbs.count }
    /// Number of webs and fans with changes.
    public var changedSheets: Int { sheets.count }
    /// Number of nodes that come with a new radius, and with a place.
    public var changedRadii: Int { limbs.reduce(0) { $0 + $1.girths.count } }
    public var changedNodes: Int { limbs.reduce(0) { $0 + $1.shapes.count } }
}

/// From where the places of a scene are seen, and the ways through the body measured. The GPU knows only single precision, so this goes along with a body that
/// moves on and on. For one near the origin of the world it is that, and the founder's base.
struct SceneOrigin: Equatable {
    var place = SIMD3<Double>.zero
    /// A multiple of `turn`.
    var path = 0.0

    /// After this the unevenness in the course of crests is as before, see `crestPhase` in `Material.metal`: it holds 57 and 131 of its two waves.
    static let turn = 2000 * Double.pi
    /// Further than this from the origin nodes would no longer be placed exactly, see `NodeStore.originGrid`. A body is smaller than half of it.
    private static let farthest = 4096.0

    init() {}

    init(for organism: Organism) {
        place = organism.neighbourhood
        path = (organism.branches[0].pathDistanceAtBase / Self.turn).rounded(.down) * Self.turn
    }

    /// Whether the body is still near enough.
    func suits(_ organism: Organism) -> Bool {
        let oldest = organism.branches[0], ahead = oldest.pathDistanceAtBase - path
        return simd_reduce_max(simd_abs(oldest.sample(at: 0).position - place)) <= Self.farthest && ahead >= 0 && ahead < 2 * Self.turn
    }
}

struct LimbUpdate {
    let id: BranchID
    /// The limb it rises from.
    let host: BranchID?
    /// Without what depends on where things lie on the GPU: slots, and the index of the host.
    var record: LimbRecord
    /// The nodes from `firstShape` on, up to the last.
    var firstShape: Int
    var shapes: [NodeShape]
    /// Origins of the pages from the one that contains `firstShape` on.
    var origins: [SIMD4<Float>]
    /// Of all nodes, or none if they are as before.
    var girths: [NodeGirth]
    /// For culling. Nil if they are as before.
    var bounds: LimbBounds?
    var collar: Collar
}

/// A sphere around a limb's collar.
struct Collar: Equatable {
    var center = SIMD3<Float>.zero
    var reach: Float = 0
    /// The radius of its rim, at most.
    var girth: Float = 0
}
