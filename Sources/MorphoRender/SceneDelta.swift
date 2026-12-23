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
