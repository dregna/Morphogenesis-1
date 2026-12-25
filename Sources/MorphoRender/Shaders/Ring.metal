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
    /// The greater of `RingCorner.sunk` and `gone`.
    float sunk;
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
    /// How far it has shrunk away where an axis ends in its heir.
    float gone;
};

/// What is left of the girth of a withered end at an angle about the limb, `gap` ahead of the front: bundles of fibres stand on for a while when what
/// lay between them is gone. So it is for as far as `reach`.
float frayAt(float angle, float along, float gap, float reach, uint seed) {
    float turn = angle / (2 * M_PI_F);
    float broad = valueNoise(float2(turn * 5, along * 0.05f), 5, seed), fine = valueNoise(float2(turn * 14, along * 0.12f), 14, seed + 1);
    float back = reach * (0.6f + 0.4f * smoothstep(0.3f, 0.75f, broad) + 0.15f * fine);
    float stands = smoothstep(back - 0.15f * reach, back + 0.2f * reach, gap), ridges = 1 - smoothstep(0.5f * reach, 1.5f * reach, gap);
    return mix(0.8f, 1.0f, stands) * (1 - 0.2f * ridges * smoothstep(0.3f, 0.7f, valueNoise(float2(turn * 31, along * 0.2f), 31, seed + 2)));
}

constant float leastBroken = 0.45f;
/// Rows are drawn to the rim from so far ahead of it, as a share of the most room.
constant float rimSnap = 0.035f;

/// So far ahead of the front a withered end is broken off, as a share of the room there: a rim of splinters. It changes slowly as the front goes on.
float brokenAt(float angle, float front, uint seed) {
    float turn = angle / (2 * M_PI_F);
    float broad = valueNoise(float2(turn * 4, front * 0.07f), 4, seed + 3), fine = valueNoise(float2(turn * 17, front * 0.1f), 17, seed + 4);
    return leastBroken + 0.35f * smoothstep(0.1f, 0.9f, broad) + 0.2f * fine;
}

/// `LimbLife.roomA` and `roomB` between their directions.
float roomAt(float angle, LimbLife life) {
    float x = angle * (8 / (2 * M_PI_F));
    x -= 8 * floor(x / 8);
    uint here = min(uint(x), 7u), next = (here + 1) & 7;
    float t = x - float(here);
    return mix(here < 4 ? life.roomA[here] : life.roomB[here - 4], next < 4 ? life.roomA[next] : life.roomB[next - 4], t * t * (3 - 2 * t));
}

/// The most that there is of `roomAt`.
float mostRoom(LimbLife life) {
    float4 most = max(life.roomA, life.roomB);
    return max(max(most.x, most.y), max(most.z, most.w));
}

/// How far a limb that stands on an end has become one with it, so that it is broken off with it and has no joint of its own any more. Only an heir can.
float mergedAt(LimbLife life) {
    float most = mostRoom(life);
    return life.front <= -witheringReach || life.front >= 0 || most <= 0 ? 0 : 1 - smoothstep(0.45f * most, 0.95f * most, -life.front);
}

/// How far its base has sunk in, once nothing is left around it: altogether when the first of its own wall is broken off.
float fallenAt(LimbLife life) {
    float most = mostRoom(life);
    return life.front <= -witheringReach || most <= 0 ? 0 : 1 - smoothstep(leastBroken * most, 0.75f * most, -life.front);
}

/// How far ahead of the front a withered end is broken off at an angle about the limb.
float breakAt(float angle, LimbLife life, uint seed) {
    float room = roomAt(angle, life), share = brokenAt(angle, life.front, seed);
    // An heir waits until all of the wall behind it has gone, and then goes unevenly itself.
    if (life.front < 0) share = mix(leastBroken, share, smoothstep(-leastBroken * room, -0.1f * room, life.front));
    float broken = max(room * share, max(life.foot - life.front, 1e-3f));
    // At the very beginning of a limb a break is so deep at once that rows of its skin lie within it.
    return life.front < 0 && broken < 0.008f * mostRoom(life) - life.front ? min(broken, -life.front) : broken;
}

/// How deep within the hollow of a broken end a place of the skin lies: 0 at the rim and outside, 1 where nothing is seen any more. It goes by the
/// place on the limb alone, and so does not depend on how finely, or by which piece, the skin is drawn there.
float withinAt(LimbLife life, SkinPlace skin, uint seed) {
    if (life.front <= -witheringReach) return 0;
    float broken = breakAt(atan2(skin.bearing.y, skin.bearing.x), life, seed);
    // The same share of the way in from the rim as in `ringCorner`. While it is short, at the base of an heir, the wall closes the end as its cap has before.
    float way = broken - max(-life.front, 0.0f), turned = 0;
    float in = broken - (skin.along - life.front);
    if (way > 0 && in > 0) turned = max(smoothstep(0.0f, mix(0.2f, 0.5f, saturate(way / 6)), in / way), life.front < 0 ? 1 - smoothstep(0.5f, 3.0f, way) : 0);
    // The round base of an heir, as it sinks in.
    float base = life.front < 0 ? fallenAt(life) * max(smoothstep(0.0f, mix(3.0f, 0.5f, fallenAt(life)), -skin.along), 1 - smoothstep(0.0f, 0.008f * mostRoom(life), abs(skin.along))) : 0;
    return max(turned, base);
}

/// How much of its girth is left to an axis that is broken off close before its heir. Beyond the fork it is the heir that breaks: the last of the axis draws in
/// as it becomes short, and when the heir's base falls in, all of it has gone.
float overAt(LimbLife life, float broken) {
    float ahead = life.fork - life.front, most = mostRoom(life);
    return smoothstep(0.0f, 4.0f, ahead - broken) * smoothstep(0.5f * most, 0.75f * most, ahead);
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
    LimbLife life = lifeOf(limb.record, limbs.frame);
    float front = life.front;
    corner.withered = witheredAt(front, corner.along);
    corner.tilt = 0;
    corner.sunk = 0;
    if (life.fork < 1e5f && front > -witheringReach && corner.along > life.fork) {
        // What an axis has beyond its heir draws back into the fork, from its tip on, and is gone when the heir's base begins to fall in, or one would see it in
        // there. Its girth runs out toward its end, or that would go from ring to ring in leaps.
        float most = mostRoom(life), left = saturate((life.fork - front - 0.8f * most) / max(20 - 0.8f * most, 1.0f));
        if (left < 1) {
            float reach = max(limb.tip * limb.record.spacing - life.fork, 0.0f) * left;
            corner.radius *= smoothstep(0.0f, max(0.4f * reach, 1e-3f), life.fork + reach - corner.along);
            u = min(u, (life.fork + reach) / limb.record.spacing);
            corner.here = station(limbs, limb, u);
        }
        // Here for what lies further ahead than anything withers, and below for the rest.
        if (corner.withered <= 0) corner.radius *= overAt(life, breakAt(angle, life, limb.record.seed));
    }
    corner.gone = 0;
    if (corner.withered > 0) {
        // Before it would run out to a point it is broken off, and one sees into the hollow.
        float spacing = limb.record.spacing, last = float(limb.record.nodeCount - 1), gap = corner.along - front;
        float room = roomAt(angle, life), broken = breakAt(angle, life, limb.record.seed);
        // Some row always lies on the rim itself, whatever its angle: those just ahead of it are drawn there. Or else a strip of the skin outside would lean in
        // from the next one, now broad and now narrow as the rim passes from row to row. `edgePieces` in Culling sets them closer than this.
        float way = broken - max(-front, 0.0f), snap = min(rimSnap * mostRoom(life), 2 * way), past = gap - broken;
        if (snap > 0 && past >= 0 && past < 3 * snap && corner.along <= life.fork) {
            gap = broken + max(1.5f * (past - snap), 0.0f);
            corner.along = front + gap;
            corner.withered = witheredAt(front, corner.along);
            u = min(corner.along / spacing, limb.tip);
            corner.here = station(limbs, limb, u);
            size = limbs.frame.focalPixels / max(length(corner.here.place), 1e-9f);
            corner.coverage = min(corner.here.radius * size / limbs.frame.minimumRadius, 1.0f);
            corner.radius = max(corner.here.radius, limbs.frame.minimumRadius / size);
        }
        bool hasFork = life.fork < 1e5f;
        float over = 1;
        if (hasFork) {
            last = min(last, life.fork / spacing);
            over = overAt(life, broken);
        }
        if (gap < broken) {
            // And another where the wall within begins, or its light would go by how near the next row is.
            float in = broken - gap, close = min(rimSnap * mostRoom(life), way / 3);
            if (in < 3 * close) in = max(1.5f * (in - close), 0.0f);
            corner.along = front + broken - in;
            float out = 1 - saturate(in / max(way, 1e-6f));
            corner.sunk = max(1 - out, 1e-4f);
            // As in `withinAt`, for the sides of a break that has just begun, where the pixels between are ahead of none.
            if (front < 0) corner.gone = (1 - smoothstep(0.5f, 3.0f, way)) * smoothstep(0.0f, 0.2f, 1 - out);
            // Its wall is the skin that was there, turned in.
            u = clamp((front + broken + 0.6f * min(room, broken) * (1 - out * out)) / spacing, 0.0f, last);
            corner.here = station(limbs, limb, u);
            size = limbs.frame.focalPixels / max(length(corner.here.place), 1e-9f);
            // The wall within is as far out as the rim is.
            float rim = station(limbs, limb, clamp((front + broken) / spacing, 0.0f, last)).radius * sqrt(out);
            corner.coverage = min(rim * size / limbs.frame.minimumRadius, 1.0f);
            corner.radius = rim;
            gap = broken;
        }
        // Where the base of an heir is not yet broken it is as dark as beside that, where it is: the skin between leads down into the hollow.
        if (front < 0 && corner.along <= 0) corner.gone = fallenAt(life);
        if (hasFork) {
            corner.radius *= over;
            if (corner.along < life.fork + 1) corner.gone = max(corner.gone, 1 - over);
            if (over <= 0 || (over < 1 && corner.radius * size < 1)) {
                // All in one point, or slivers would be left along the bent axis.
                corner.radius = 0;
                u = last;
                corner.here = station(limbs, limb, u);
            }
        }
        float at = front + gap;
        if (room > 0) {
            float before = frayAt(angle - 0.08f, at, gap, room, limb.record.seed), after = frayAt(angle + 0.08f, at, gap, room, limb.record.seed);
            float left = frayAt(angle, at, gap, room, limb.record.seed);
            corner.tilt = clamp((after - before) / (0.16f * left), -2.5f, 2.5f);
            corner.radius *= left;
        }
        // What has shrunk away altogether has no width at all: only coarse pieces go by the coverage.
        corner.radius = max(corner.radius, min(limbs.frame.minimumRadius / size, 4 * corner.radius));
    }

    float3 tangent = normalize(corner.here.first);
    float3 normal = bearing(limbs, limb, u, tangent);
    corner.out = cos(angle) * normal + sin(angle) * cross(tangent, normal);
    return corner;
}
