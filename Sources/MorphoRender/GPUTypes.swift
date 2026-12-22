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

    func mixed(with other: LimbLife, _ share: Float) -> LimbLife {
        // Without key paths, which take long: this is done for every limb in every frame.
        func mix(_ from: Float, _ to: Float) -> Float { from + (to - from) * share }
        return LimbLife(glow: mix(glow, other.glow), vigor: mix(vigor, other.vigor), damage: mix(damage, other.damage),
                        porosity: mix(porosity, other.porosity), decay: mix(decay, other.decay), growing: mix(growing, other.growing))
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

    /// The radius is multiplied by `endScale` at the tip, and by a factor rising to 1 over the last
    /// `endLength`. For limbs that run out into sheets; no effect at length 0.
    var endScale: Float = 1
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
    /// Cosine and sine of the angle about the limb, arc length along it, and its radius there.
    var bearingX: Float, bearingY: Float
    var along: Float, radius: Float
    /// How far above the limb's own tube it is, in radii of that; 0 where the tube comes through.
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
