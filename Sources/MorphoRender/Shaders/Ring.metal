// Corners of the rings that make up the skin of a limb.

struct SurfacePoint {
    float3 place;
    float3 normal;
    /// Along the limb, toward its tip.
    float3 forth;
    /// Less than 1 where a limb is finer than it is drawn.
    float coverage;
    SkinPlace skin;
    /// Of the tissue, in seconds.
    float age;
    /// On a collar: where the host's skin would be, and how far this one gives way to it.
    SkinPlace hostSkin;
    float hostAge, hostShare;
};

struct RingCorner {
    Station here;
    /// Out from the centreline.
    float3 out;
    float radius, coverage, angle;
    /// How far the tissue there is withered, and by how much of its radius the skin rises there with the angle.
    float withered, tilt;
    /// Where on the limb it lies, and how far within the hollow of an end that is broken off: 0 at the rim.
    float along, sunk;
};

/// What is left of the girth of a withered end at an angle about the limb, `gap` ahead of the front: bundles of fibres stand on for a while when what
/// lay between them is gone. So it is for as far as `reach`.
float frayAt(float angle, float along, float gap, float reach, uint seed) {
    float turn = angle / (2 * M_PI_F);
    float broad = valueNoise(float2(turn * 5, along * 0.05f), 5, seed), fine = valueNoise(float2(turn * 14, along * 0.12f), 14, seed + 1);
    float back = reach * (0.55f * smoothstep(0.3f, 0.75f, broad) + 0.15f * fine);
    float stands = smoothstep(back - 0.06f * reach, back + 0.3f * reach, gap), ridges = 1 - smoothstep(0.0f, reach, gap);
    return mix(0.55f, 1.0f, stands) * (1 - 0.22f * ridges * smoothstep(0.3f, 0.7f, valueNoise(float2(turn * 31, along * 0.2f), 31, seed + 2)));
}

/// So far ahead of the front a withered end is broken off, as a share of the most: a rim of splinters. It changes slowly as the front goes on.
float brokenAt(float angle, float front, uint seed) {
    float turn = angle / (2 * M_PI_F);
    float broad = valueNoise(float2(turn * 4, front * 0.07f), 4, seed + 3), fine = valueNoise(float2(turn * 17, front * 0.1f), 17, seed + 4);
    return 0.45f + 0.3f * broad + 0.25f * fine * fine;
}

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

    float wanted = clamp(log2(M_PI_F * sqrt(0.5f * corner.radius * size / toleranceAt(dot(corner.here.place, limbs.frame.forward.xyz), limbs.frame))), 2.0f, float(level));
    uint own = uint(ceil(wanted));
    float index = float(column >> (level - own));
    // As the ring grows, its new corners part gradually from the old ones.
    if (own > 2 && (column >> (level - own)) % 2 == 1) index -= float(own) - wanted;
    float angle = 2 * M_PI_F * index / float(1u << own);
    corner.angle = angle;
    corner.along = max(u, 0.0f) * limb.record.spacing;
    float passed = progress(limbs.frame, limb.record.lifeTick, limb.record.lifeTicks), front = mix(limb.record.lifeBefore.front, limb.record.life.front, passed);
    corner.withered = witheredAt(front, corner.along);
    corner.tilt = 0;
    corner.sunk = 0;
    if (corner.withered > 0) {
        // Before it would run out to a point it is broken off, and one sees into the hollow. What stands on it stands further ahead than that.
        float spacing = limb.record.spacing, last = float(limb.record.nodeCount - 1), gap = corner.along - front;
        float room = max(mix(limb.record.lifeBefore.room, limb.record.life.room, passed), 1e-3f);
        float most = min(min(0.7f * witheringReach, room), 5 * station(limbs, limb, clamp((front + min(room, 0.75f * witheringReach)) / spacing, 0.0f, last)).radius);
        float broken = most * brokenAt(angle, front, limb.record.seed);
        if (gap < broken && broken > 0) {
            float out = saturate(gap / broken);
            corner.sunk = 1 - out;
            corner.along = front + broken + 0.6f * most * (1 - out * out);
            u = clamp(corner.along / spacing, 0.0f, last);
            corner.here = station(limbs, limb, u);
            size = limbs.frame.focalPixels / max(length(corner.here.place), 1e-9f);
            // The wall within is as far out as the rim is.
            corner.radius = station(limbs, limb, clamp((front + broken) / spacing, 0.0f, last)).radius * sqrt(out);
            gap = broken;
        }
        float at = front + gap;
        float before = frayAt(angle - 0.08f, at, gap, room, limb.record.seed), after = frayAt(angle + 0.08f, at, gap, room, limb.record.seed);
        float left = frayAt(angle, at, gap, room, limb.record.seed);
        corner.tilt = clamp((after - before) / (0.16f * left), -2.5f, 2.5f);
        corner.radius = max(corner.radius * left, limbs.frame.minimumRadius / size);
    }

    float3 tangent = normalize(corner.here.first);
    float3 normal = bearing(limbs, limb, u, tangent);
    corner.out = cos(angle) * normal + sin(angle) * cross(tangent, normal);
    return corner;
}
