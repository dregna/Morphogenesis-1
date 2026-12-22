// Corners of the rings that make up the skin of a limb.

struct SurfacePoint {
    float3 place;
    float3 normal;
    /// Less than 1 where a limb is finer than it is drawn.
    float coverage;
};

struct RingCorner {
    Station here;
    /// Out from the centreline.
    float3 out;
    float radius, coverage;
};

/// The corner of the ring at `u` for column `column` of a grid of 2^level columns.
///
/// A ring is the same whichever piece it belongs to: its number of corners follows from its own
/// size on screen alone, and spare vertices fall onto their neighbours. Neighbouring pieces
/// therefore share their rings and there are no cracks.
RingCorner ringCorner(Limbs limbs, Limb limb, float u, uint column, uint level) {
    RingCorner corner;
    corner.here = station(limbs, limb, u);
    float size = limbs.frame.focalPixels / max(length(corner.here.place), 1e-9f);
    float pixels = corner.here.radius * size;
    corner.coverage = min(pixels / limbs.frame.minimumRadius, 1.0f);
    corner.radius = max(pixels, limbs.frame.minimumRadius) / size;

    float wanted = clamp(log2(M_PI_F * sqrt(0.5f * corner.radius * size / limbs.frame.tolerance)), 2.0f, float(level));
    uint own = uint(ceil(wanted));
    float index = float(column >> (level - own));
    // As the ring grows, its new corners part gradually from the old ones.
    if (own > 2 && (column >> (level - own)) % 2 == 1) index -= float(own) - wanted;
    float angle = 2 * M_PI_F * index / float(1u << own);

    float3 tangent = normalize(corner.here.first);
    float3 normal = bearing(limbs, limb, u, tangent);
    corner.out = cos(angle) * normal + sin(angle) * cross(tangent, normal);
    return corner;
}
