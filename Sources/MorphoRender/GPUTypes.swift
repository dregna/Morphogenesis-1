import MorphoCore
import simd

// The types that Swift and the shaders share. Each has one definition here and one in
// `Shaders/Common.metal`; `GPUTypesTests` compares sizes, names and offsets of the two.
// Positions along a limb are given as `u`, in units of its node spacing.
// Times are ticks, see `SceneClock`.

/// Times as the GPU has them: the lower 32 bits of the count of ticks. Seconds in a float would be
/// off by whole ticks after ten days. A difference of two such counts is exact however old the
/// organism is, as long as it is less than 2³¹ ticks, which is 6.8 years at ten ticks per second.
///
/// No age gets that far: what was born more than `oldest` ticks ago is sent as if it had been then,
/// and `SceneBuilder` sends everything anew every `renewal` ticks. So ages are exact up to `oldest`
/// (3.4 years), and beyond that they stay above it for ever.
enum SceneClock {
    static let oldest = 1 << 30
    static let renewal = 1 << 29

    static func tick(_ count: Int) -> Int32 { Int32(truncatingIfNeeded: count) }

    /// The tick nearest to a birth, as it is sent at the tick `now`.
    static func tick(ofBirth time: Double, timeStep: Double, now: Int) -> Int32 {
        tick(max(Int((time / timeStep).rounded()), now - oldest))
    }
}

/// A node of a centreline. It never changes once its limb has grown past it.
struct NodeShape: Equatable {
    /// Relative to the origin of the node's page, see `NodeStore`.
    var x: Float, y: Float, z: Float
    /// Octahedral, two signed 16-bit fractions.
    var normal: UInt32
    /// When the tip passed, to the nearest tick.
    var birthTick: Int32
}

/// The radius at a node. The limb's `girthTick` and `girthTicks` say when the one gives way to the other.
struct NodeGirth: Equatable {
    var before: Float
    var now: Float
}

/// Where a limb rises from its host, see `Rooting`. No collar where `width` is 0.
struct LimbRoot: Equatable {
    /// Where its axis leaves the host, and where its collar ends and plain tube begins, along the limb.
    var exit: Float = 0
    var end: Float = 0
    /// The place of the host next to `exit`, along the host.
    var seat: Float = 0
    /// How far down the host's skin the collar flares out beyond the limb's own girth. In units of the world.
    var width: Float = 0
}

/// How a limb lives. The organism works this out in steps, some seconds apart.
struct LimbLife: Equatable {
    var glow: Float = 0
    var vigor: Float = 0
    var damage: Float = 0
    var porosity: Float = 0
    var decay: Float = 0
    /// 1 while its tip grows, or else 0.
    var growing: Float = 0
    /// How far its end has gone over into the fan around it, see `LimbRecord.endLength`.
    var ending: Float = 0
    /// Where the front of withering stands, as an arc length: from there on less and less of the tissue is withered, and at `Branch.witheringReach` none.
    var front = -Float(Branch.witheringReach)
    /// Up to here, as an arc length, it is broken off in any case, see `EndRoom.foot`.
    var foot: Float = 0
    /// Its wall goes no further than here, see `EndRoom.fork`.
    var fork = Self.noFork
    static let noFork: Float = 1e6
    /// How far the whole limb is on its way to being forgotten, see `Branch.dusk`. Nothing is seen of it but at the very last, see `darkAt`.
    var dusk: Float = 0
    /// So far ahead of the front its end may be broken off, in eight directions about it, see `EndRoom`.
    var roomA = SIMD4<Float>.zero, roomB = SIMD4<Float>.zero

    /// The most room there is in any direction.
    var mostRoom: Float { max(roomA.max(), roomB.max()) }

    func mixed(with other: LimbLife, _ share: Float) -> LimbLife {
        // Without key paths, which take long: this is done for every limb in every frame.
        func mix(_ from: Float, _ to: Float) -> Float { from + (to - from) * share }
        return LimbLife(glow: mix(glow, other.glow), vigor: mix(vigor, other.vigor), damage: mix(damage, other.damage),
                        porosity: mix(porosity, other.porosity), decay: mix(decay, other.decay), growing: mix(growing, other.growing),
                        ending: mix(ending, other.ending), front: mix(front, other.front), foot: mix(foot, other.foot), fork: mix(fork, other.fork), dusk: mix(dusk, other.dusk), roomA: roomA + (other.roomA - roomA) * share, roomB: roomB + (other.roomB - roomB) * share)
    }
}

/// Everything about one limb.
struct LimbRecord: Equatable {
    /// Slot of the node before the first one. The limb's nodes follow it, then the node ahead of
    /// the tip, then one more.
    var firstNode: UInt32 = 0
    var nodeCount: UInt32 = 0
    /// Index of the limb on whose skin its collar rests, or `noLimb`.
    var host: UInt32 = LimbRecord.noLimb
    var spacing: Float = 0

    /// Length at the previous and at the latest update, and the ticks in between.
    var lengthBefore: Float = 0
    var length: Float = 0
    var lengthTick: Int32 = 0
    var lengthTicks: Float = 0

    /// When `NodeGirth.before` gives way to `now`, and `rootBefore` to `root`, and how many ticks that takes.
    var girthTick: Int32 = 0
    var girthTicks: Float = 0
    var rootTick: Int32 = 0
    var rootTicks: Float = 0

    var rootBefore = LimbRoot()
    var root = LimbRoot()

    /// Over this length before its tip a limb runs out into a fan, as far as `LimbLife.ending` says. No effect at 0.
    var endLength: Float = 0

    // Not used by the geometry.
    var bornTick: Int32 = 0
    var pathDistance: Float = 0

    var scale: Float = 0
    var state: UInt32 = 0
    var generation: UInt32 = 0
    /// When `lifeBefore` begins to give way to `life`, and how many ticks that takes.
    var lifeTick: Int32 = 0
    var lifeTicks: Float = 0

    var lifeBefore = LimbLife()
    var life = LimbLife()

    /// Of the chance in its skin. Follows from its ID.
    var seed: UInt32 = 0

    static let noLimb = UInt32.max
}

/// The condition of a sheet, as `Membrane` and `Fan` have it.
struct SheetState: Equatable {
    var tension: Float = 0, perforation: Float = 0, ruffle: Float = 0, vitality: Float = 0
    var tear: Float = 0, thickness: Float = 0, size: Float = 0
    /// How much of its growth it has before it, 1 at first and 0 when it is as long as it can be.
    var growing: Float = 0

    func mixed(with other: SheetState, _ t: Float) -> SheetState {
        func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * t }
        return SheetState(tension: mix(tension, other.tension), perforation: mix(perforation, other.perforation), ruffle: mix(ruffle, other.ruffle),
                          vitality: mix(vitality, other.vitality), tear: mix(tear, other.tear), thickness: mix(thickness, other.thickness),
                          size: mix(size, other.size), growing: mix(growing, other.growing))
    }
}

/// Something for each rib of a fan. An array in the shaders.
struct PerRib<Value: Equatable>: Equatable {
    var v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12: Value

    init(_ value: (Int) -> Value) {
        (v0, v1, v2, v3, v4, v5, v6) = (value(0), value(1), value(2), value(3), value(4), value(5), value(6))
        (v7, v8, v9, v10, v11, v12) = (value(7), value(8), value(9), value(10), value(11), value(12))
    }

    subscript(index: Int) -> Value { withUnsafeBytes(of: self) { $0.bindMemory(to: Value.self)[index] } }
}

/// Everything about one web or fan. Where its tissue lies follows from the limbs that bear it.
struct SheetRecord: Equatable {
    /// A point of the grid of `NodeStore.originGrid` near its root. The lace is cut relative to this.
    var anchor = SIMD4<Float>.zero
    /// Of the ribs of a fan: `lean`, `lift` and `bend`, see `Fan.Course`.
    var courses = PerRib { _ in SIMD4<Float>.zero }
    /// How far they reach: before the latest growth, and after.
    var reaches = PerRib { _ in SIMD2<Float>.zero }
    /// See below, and the indices of the limbs. A fan has but the first.
    var kind: UInt32 = 0
    var limbA: UInt32 = 0, limbB: UInt32 = 0
    var seed: UInt32 = 0
    /// Where it begins on each of them, as arc lengths.
    var startA: Float = 0, startB: Float = 0
    /// How far a web has grown; the length of the root of a fan, which never changes.
    var lengthBefore: Float = 0, length: Float = 0
    var azimuth: Float = 0
    /// `Fan.gauge`, or the size with which a web began.
    var gauge: Float = 0
    var scale: Float = 0
    var bornTick: Int32 = 0
    /// When it began to go over to its present reach, and to its present condition, and how long that takes.
    var growthTick: Int32 = 0
    var growthTicks: Float = 0
    var stateTick: Int32 = 0
    var stateTicks: Float = 0
    var before = SheetState(), now = SheetState()

    static let web: UInt32 = 0, frill: UInt32 = 1, side: UInt32 = 2, end: UInt32 = 3
}

/// A corner of a sheet as the GPU works it out for every frame, see `Membrane.metal`.
struct SheetVertex {
    var place: PackedVector, normal: PackedVector, rest: PackedVector
    var across: Float, out: Float, edge: Float, spread: Float, skin: Float, heat: Float, along: Float, hue: Float
}

/// See `Membrane.metal`, where alone these are used.
struct SheetPosts {
    var widths: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var fill: Float
}

struct SheetColumn {
    var place: PackedVector, along: PackedVector, outside: PackedVector
    var nextPlace: PackedVector, nextAlong: PackedVector, nextOutside: PackedVector
    /// To begin at a multiple of 16 bytes.
    var room: SIMD2<Float>
    var course: SIMD4<Float>, nextCourse: SIMD4<Float>
    var radius: Float, whole: Float, arc: Float, edge: Float
}

/// A sheet to draw, and one with how fine a grid.
struct SheetItem: Equatable {
    var sheet: UInt32
}

struct SheetGrid: Hashable {
    var columns: UInt32
    var rows: UInt32
}

/// A rib, rim, thread or hair to draw. `owner` is a sheet, or a limb for those at tips.
struct StrandItem: Equatable {
    var owner: UInt32
    var kind: UInt32
    var index: UInt32
    var share: Float

    static let rib: UInt32 = 0, fork: UInt32 = 1, rim: UInt32 = 2, thread: UInt32 = 3
    static let arc: UInt32 = 4, webRim: UInt32 = 5, webThread: UInt32 = 6, hair: UInt32 = 7, bud: UInt32 = 8, root: UInt32 = 9, curl: UInt32 = 10
}

/// Intervals along a strand, and corners around it.
struct StrandGrid: Hashable {
    var points: UInt32
    var sides: UInt32
    /// At how many places the way of one on a sheet is worked out. Between these it runs in an even curve.
    var knots: UInt32
}

/// A place on the axis of a strand, as the GPU works it out for every frame.
struct StrandPoint {
    var place: PackedVector
    var radius: Float
    var forth: PackedVector
    var along: Float
    var side: PackedVector
    var heat: Float
    var share: Float, tone: Float, cool: Float, light: Float, hue: Float
}

/// One line of a collar, from its upper ring down to the host's skin, as the GPU works it out for
/// every frame: a cubic Bézier curve. All relative to the eye.
struct CollarColumn {
    var top: PackedVector, topHandle: PackedVector
    var rimHandle: PackedVector, rim: PackedVector
    /// Along the surface and across the curve, at its two ends.
    var topAcross: PackedVector, rimAcross: PackedVector
    /// As in `LimbRoot`, at the moment.
    var width: Float
    /// The place of the rim along the host.
    var rimPlace: Float
}

/// A vertex of a collar, and where on the skin of its limb and of the host it would be.
struct CollarPlace {
    var place: PackedVector
    /// Cosine and sine of the angle about the limb, arc length along it, and the radius that its pattern goes by: all as they are at rest.
    var bearingX: Float, bearingY: Float
    var along: Float, radius: Float
    /// How far above the limb's own tube it is, in radii of that; 0 where the tube comes through. At rest as well.
    var lift: Float
    /// Cosine and sine of the angle about the host, arc length along it, its radius there, and the
    /// age of the tissue in seconds.
    var hostBearingX: Float, hostBearingY: Float
    var hostPlace: Float, hostRadius: Float, hostAge: Float
}

struct PackedVector {
    var x: Float, y: Float, z: Float
}

/// One piece of surface to draw.
struct SurfacePiece: Equatable {
    var limb: UInt32
    var kind: UInt32
    var from: Float
    var to: Float

    /// The tube between `from` and `to`.
    static let tube: UInt32 = 0
    /// The rounded end at `from`, which looks back along the limb if `to` is less.
    static let cap: UInt32 = 1
    /// The collar that ends at `to`.
    static let collar: UInt32 = 2
}

/// The grid that a draw call bends into its pieces.
struct PieceGrid {
    /// Around the limb: 2 to this power.
    var level: UInt32
    /// Intervals along the limb.
    var rows: UInt32
}

/// What is the same for a whole view. All distances in the shaders are relative to the eye.
struct FrameUniforms {
    var clipFromEye = matrix_identity_float4x4
    /// The point of the grid of `NodeStore.originGrid` next to the eye, and the eye relative to it.
    var eyeCell = SIMD4<Float>.zero
    var eyeOffset = SIMD4<Float>.zero
    /// Directions toward the key light and toward where the rims are lit from.
    var light = SIMD4<Float>.zero
    var rim = SIMD4<Float>.zero
    var right = SIMD4<Float>.zero
    var up = SIMD4<Float>.zero
    var forward = SIMD4<Float>.zero
    /// Pixels per unit at distance 1.
    var focalPixels: Float = 0
    /// Largest distance in pixels between a limb's outline and its polygon.
    var tolerance: Float = 0
    /// In pixels. Finer limbs are drawn this stout and fade instead.
    var minimumRadius: Float = 0
    var focusDistance: Float = 1
    /// Simulation time: a tick, and the fraction of the step that follows.
    var tick: Int32 = 0
    var tickFraction: Float = 0
    /// Seconds in a tick.
    var timeStep: Float = 0
    /// Radius in pixels of the disk that a point infinitely far away becomes.
    var blur: Float = 0
    /// The upper left pixel of the tile that is drawn, in the whole picture.
    var corner = SIMD2<Float>.zero
    /// How many crests of energy have set out from the root since the beginning, and the part of the
    /// way to the next. The count wraps around.
    var beat: Int32 = 0
    var beatPart: Float = 0
    /// Before this, as `LimbRecord.pathDistance` has it, it is night, see `Departed.start`.
    var start = -Departed.never
}

/// The two maps of what the key light sees: a fine one of what is in focus, and a wide one.
struct ShadowUniforms {
    var clipFromEye = (matrix_identity_float4x4, matrix_identity_float4x4)
    /// Size of a texel in the world, and of a unit of the world on the map, at the place in focus.
    var texel = SIMD2<Float>.zero
    var uvPerUnit = SIMD2<Float>.zero
    /// Texels.
    var size = SIMD2<Float>.zero
    /// The distance from what casts them at which shadows stop widening, and how wide they become per distance.
    var search = SIMD2<Float>.zero
    var lamp: Float = 0
}

struct OcclusionUniforms {
    var middle = SIMD2<Float>.zero
    var perPixel: Float = 0
    var reach: Float = 0
    var contactReach: Float = 0
    var strength: Float = 0
    var taps: Int32 = 0
}

struct LensUniforms {
    var widest: Float = 0
    var taps: Int32 = 0
}
