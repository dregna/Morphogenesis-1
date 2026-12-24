// The woven skin of a limb: strands of uneven girth that run along it, gather into bundles, cross at
// shallow angles, and part around pores.
//
// The pattern lies in two coordinates of the tissue itself: the angle about the limb, and the arc
// length along it, which never changes for a place once it has grown. Around the limb everything is
// counted in whole numbers, so there is no seam. How many strands there are follows from the girth
// at the place alone. From one level to the next each strand splits into two, which part little by
// little as the limb thickens. Lengths along the limb belong to a level and not to the girth, so
// nothing ever slides along it.

/// A place on the skin of a limb.
struct SkinPlace {
    /// Cosine and sine of the angle about the limb.
    float2 bearing;
    /// Arc length along the limb, and the radius there.
    float along, radius;
};

/// How far one pixel reaches on the skin: about the limb in radians, and along it.
struct SkinReach {
    float around, along;
};

SkinReach skinReach(SkinPlace place) {
    // Not the change of the angle itself, which jumps where it begins anew.
    float2 dx = dfdx(place.bearing), dy = dfdy(place.bearing);
    float size = max(length_squared(place.bearing), 1e-6f);
    float2 turn = float2(place.bearing.x * dx.y - place.bearing.y * dx.x, place.bearing.x * dy.y - place.bearing.y * dy.x) / size;
    return { length(turn), length(float2(dfdx(place.along), dfdy(place.along))) };
}

/// What is seen of the skin at one place. Lengths are in units of a strand's width.
struct Weave {
    /// Of the uppermost tissue: up to about 0.6 on a strand of the outer layer, less than 0 in the gaps.
    float height;
    /// By how much it rises around the limb.
    float slope;
    /// How much of the light from around is left at the edges of a strand, where the next one is near.
    float round;
    /// How much of the inside is seen between the strands, and how deep within a pore the place is.
    float inside, deep;
    /// The height of what is seen between the strands.
    float floor;
    /// A strand's own shade, from -1 to 1.
    float tone;
    /// Nearness of a pore with an ember in it.
    float ember;
    /// How much of the relief can be made out at this distance.
    float relief;
};

/// The numbers that a limb's girth stands for.
struct WeaveLevel {
    /// Strands around at this level, half of those at the next.
    float strands;
    /// How far each strand has split into the two of the next level.
    float split;
    /// The width of a strand that lengths along the limb go by, at this level and the next.
    float2 width;
};

WeaveLevel weaveLevel(float radius, constant LookUniforms &look) {
    float level = clamp(log2(max(radius, 1e-6f) / look.strandRadius) * look.strandGrowth, -1.0f, 3.0f);
    float whole = min(floor(level), 2.0f);
    WeaveLevel result;
    result.strands = rint(look.strandCount) * exp2(whole);
    result.split = smoothstep(0.15f, 0.85f, level - whole);
    float width = 2 * M_PI_F * look.strandRadius * exp2(whole / look.strandGrowth) / result.strands;
    result.width = float2(width, 0.5f * width * exp2(1 / look.strandGrowth));
    return result;
}

/// How far the strands of a layer are from running straight, in turns about the limb, and how
/// closely they are gathered. All of a layer sway together, so that two layers cross.
struct Sway {
    float turn, gathered;
};

Sway layerSway(float angle, float along, float width, float strands, uint layer, uint seed, constant LookUniforms &look) {
    float4 a = fractions(seed) * 2 * M_PI_F, b = fractions(scatter(seed, 77)) - 0.5f;
    float v = 2 * M_PI_F * along / (width * look.swayLength);
    // All around the limb together, first one way and then the other, and the layers against each other.
    float3 waves = sin(float3(v, 1.73f * v, 2.9f * v) + a.xyz);
    float swing = dot(waves, layer == 0 ? float3(1.0f, 0.55f, 0.2f) : float3(-0.9f, -0.6f, 0.25f)) * min(look.swayStrands / strands, 0.12f);
    // A little differently on each side. Not much, or strands would be drawn out into ribbons.
    swing += 0.012f * dot(sin(float2(angle, -angle) + v * (float2(0.8f, 1.3f) + 0.2f * b.xy) + a.yw), float2(1, 0.8f));

    const float3 lobes = float3(5, -8, 13);
    float3 phase = lobes * angle + v * (float3(1.3f, 0.9f, 1.9f) + 0.3f * b.xyz) + (layer == 0 ? 7 : 9) * a.yzw;
    float3 share = float3(0.42f, 0.36f, 0.22f) * look.gather;
    return { swing + dot(sin(phase) / lobes, share) / (2 * M_PI_F), dot(cos(phase), share) };
}

/// Collects what lies above one place. The higher tissue hides the lower, softly over a pixel.
struct Heap {
    float sharpness;
    float total, height, slope, round, tone, inside;

    void add(float level, float rise, float edge, float shade, float within) {
        float weight = exp2(sharpness * level);
        total += weight;
        height += weight * level;
        slope += weight * rise;
        round += weight * edge;
        tone += weight * shade;
        inside += weight * within;
    }
};

/// The strands of one layer near `x`, which counts strands of the finer level.
void addStrands(thread Heap &heap, float x, float along, WeaveLevel level, float sunk, float stout, uint seed) {
    float cell = floor(x), t = level.split;
    int count = int(2 * level.strands);
    // Widths of the finer level per width as they are at this split.
    float unit = mix(0.5f, 1.0f, t);
    float2 v = 2 * M_PI_F * along / level.width;
    for (int k = -1; k <= 1; k++) {
        float j = cell + float(k);
        uint own = wrapped(int(j), count), pair = own / 2;
        // Of one that has not begun to split, or has done so, only half matters.
        float4 parent = t < 1 ? fractions(scatter(seed + uint(level.strands), pair)) : float4(0);
        float4 child = t > 0 ? fractions(scatter(seed + uint(count), own)) : float4(0);
        // Each has its own way of winding, of diving under its neighbours, and its own girth.
        float2 wind = sin(v / (19 + 17 * float2(parent.x, child.x)) + 40 * float2(parent.y, child.y));
        float2 dive = sin(v / (10 + 9 * float2(parent.z, child.z)) + 40 * float2(parent.w, child.w));
        float2 girth = float2(parent.w, child.w);
        girth = stout * (0.55f + 0.6f * girth * girth);
        float middle = mix(j - float(own & 1) + 1 + 0.9f * wind.x, j + 0.5f + 0.45f * wind.y, t);
        float wide = mix(girth.x, 0.5f * girth.y, t);
        float d = (x - middle) / wide, bulge = max(1 - d * d, 0.0f), beyond = max(abs(d) - 1, 0.0f);
        float height = 0.95f * wide * unit * bulge + 0.2f * mix(dive.x, dive.y, t) - sunk - 2 * beyond;
        heap.add(height, beyond > 0 ? 0 : -1.7f * d, bulge, 2 * mix(parent.z, child.z, t) - 1, 0);
    }
}

/// What the pores of one level do to a place: they push the strands aside, and are open in between.
struct Pores {
    /// Across the pores, in units of their spacing.
    float shift;
    /// 1 where there is no strand of the outer layer because a pore is open, or else 0.
    float hollow;
    /// How far down it goes there: 1 in the middle of a wide pore, less toward its rim and in a narrow one.
    float deep;
    float ember;
    /// How much closer the strands lie here than elsewhere.
    float press;
};

/// `strands` is how many there are from one pore to the next.
Pores poresAt(float turn, float along, float length, float count, float strands, float aperture, uint seed, constant LookUniforms &look) {
    Pores result = { 0, 0, 0, 0, 1 };
    float q = along / length, base = floor(q - 0.5f), p = turn * count;
    // The rows overlap, each offset by half a pore from the last. Even ones come first.
    bool isEven = (int(base) & 1) == 0;
    for (int i = 0; i < 2; i++) {
        float row = base + ((i == 0) == isEven ? 0 : 1);
        float place = p + result.shift + 0.5f * float(int(row) & 1), column = floor(place);
        uint name = scatter(scatter(seed, uint(int(row))), wrapped(int(column), int(count)));
        float4 h = fractions(name);
        bool isEmber = fractions(scatter(name, 5)).x < look.emberShare;
        float aside = 0.16f * (h.x - 0.5f), x = (q - row - 0.5f + 0.2f * (h.y - 0.5f)) / (0.46f + 0.42f * h.z);
        if (abs(x) >= 1) continue;
        // Few are wide, more are narrow slits, and they come in groups with whole tissue between them.
        float2 there = 2 * M_PI_F * float2(column / count, row * 0.13f) + 6.28f * fractions(scatter(seed, 9)).xy;
        float group = smoothstep(-0.75f, 0.2f, 0.6f * sin(there.x + 1.3f * sin(there.y)) + 0.6f * sin(1.618f * there.y + 2 * there.x));
        group = mix(1.0f, group, look.poreGroups);
        float wide = aperture * (isEmber ? 0.39f : (0.08f + 0.32f * h.w) * group);
        // Strands do not part for a gap of less than their own width.
        wide *= smoothstep(0.6f, 1.8f, 2 * wide * strands);
        if (wide <= 0) continue;
        // It has to begin and end without an angle, or each strand that passes would have a kink there.
        float lens = 1 - x * x;
        wide *= lens * lens * mix(1.0f, 3 - 2 * lens, saturate(1.4f * aperture - 0.3f));
        float y = place - column - 0.5f - aside, side = y < 0 ? -1 : 1, d = abs(y);
        float edge = 0.5f - side * aside;
        if (isEmber) {
            float2 away = 1 - float2(x * x, d * d / (edge * edge));
            result.ember = max(result.ember, away.x * away.x * away.y * away.y);
        }
        // A narrow one is shallow too.
        float open = d < wide ? 1 - d / wide : (wide - d) / edge, broad = 2 * wide * strands;
        // How far it is open at all. One that is hardly wider than a strand is not: a strand that crosses it
        // would be cut off, and go on beside itself. And it pushes strands aside only as far as it hides them.
        float parted = smoothstep(0.5f, 3.0f, broad);
        result.hollow = max(result.hollow, parted * smoothstep(-0.03f, 0.12f, open));
        result.deep = max(result.deep, smoothstep(0.6f, 3.0f, broad) * smoothstep(0.0f, 0.5f, open));
        if (d < wide) {
            result.shift -= parted * y;
        } else {
            result.press *= mix(1.0f, edge / (edge - wide), parted);
            result.shift += parted * side * ((d - wide) * edge / (edge - wide) - d);
        }
    }
    return result;
}

/// The skin at a place. `aperture` says how wide its pores stand open, from 0 to 1. `lean` is the
/// direction to the eye, around the limb and along it, over what of it points outward.
Weave weave(SkinPlace place, SkinReach reach, float2 lean, float aperture, uint seed, constant LookUniforms &look) {
    float angle = atan2(place.bearing.y, place.bearing.x), turn = angle / (2 * M_PI_F);
    WeaveLevel level = weaveLevel(place.radius, look);
    float strands = 2 * level.strands, shown = mix(level.strands, strands, level.split);
    float2 poreLengths = look.poreLength * level.width * float2(level.strands, strands) / look.poreCount;
    // A pixel is this many strands wide, or that part of a pore.
    float footprint = max(reach.around * shown / (2 * M_PI_F), 0.25f * reach.along / mix(level.width.x, level.width.y, level.split));
    float porePrint = max(reach.around * look.poreCount / (2 * M_PI_F), reach.along / poreLengths.x);
    Weave result;
    float poreRelief = 1 - smoothstep(0.2f, 0.6f, porePrint);

    float shift = 0, press = 1, hollow = 0;
    result.deep = result.ember = 0;
    if (aperture > 0.02f && poreRelief > 0) {
        for (int i = 0; i < 2; i++) {
            float share = i == 0 ? 1 - level.split : level.split;
            if (share <= 0) continue;
            Pores pores = poresAt(turn + shift / look.poreCount, place.along, poreLengths[i], look.poreCount, shown / look.poreCount, aperture * share,
                                  seed ^ uint(i == 0 ? level.strands : strands), look);
            shift += pores.shift;
            press *= pores.press;
            hollow = max(hollow, pores.hollow);
            result.deep = max(result.deep, pores.deep);
            result.ember = max(result.ember, share * pores.ember);
        }
    }
    hollow *= poreRelief;
    result.deep *= poreRelief;
    result.ember *= poreRelief;

    footprint *= press;
    result.relief = 1 - smoothstep(0.25f, 0.7f, footprint);
    float width = 2 * M_PI_F * place.radius / shown;
    if (result.relief > 0) {
        Heap heap = { clamp(0.8f / max(footprint, 0.05f), 2.5f, 20.0f), 0, 0, 0, 0, 0, 0 };
        for (uint layer = 0; layer < 2; layer++) {
            uint own = scatter(seed, layer + 1);
            float depth = float(layer) * 0.5f + (layer == 0 ? 1.3f * hollow + 2.7f * result.deep : 0.3f * hollow + 0.8f * result.deep);
            // Deeper tissue is seen past the upper one: by how deep the layer lies, not by how far it dips
            // into a pore, or at the rim its strands would leap aside when seen from the side.
            float past = 0.5f * float(layer), along = place.along - lean.y * past * width;
            Sway sway = { 0, 0 };
            for (int i = 0; i < 2; i++) {
                float share = i == 0 ? 1 - level.split : level.split;
                if (share <= 0) continue;
                float around = i == 0 ? level.strands : strands;
                Sway part = layerSway(angle, along, level.width[i], around, layer, scatter(seed, uint(around)), look);
                sway.turn += share * part.turn;
                sway.gathered += share * part.gathered;
            }
            // The inner layer passes behind the pores, and gives way by the same small part everywhere:
            // if that changed at the rim of a pore, its strands would have a kink there.
            float pushed = shift / look.poreCount * (layer == 0 ? 1.0f : 0.2f);
            float x = (turn + pushed + sway.turn) * strands - lean.x * past * strands / shown;
            // Where strands gather they press each other up.
            addStrands(heap, x, along, level, depth - 0.5f * sway.gathered, layer == 0 ? 0.62f : 0.54f, own);
        }
        heap.add(mix(-0.7f, -2.6f, result.deep), 0, 0.5f, 0, 1);
        result.height = heap.height / heap.total;
        result.slope = heap.slope / heap.total;
        result.round = heap.round / heap.total;
        result.tone = heap.tone / heap.total;
        result.inside = heap.inside / heap.total;
        result.floor = result.height;
    } else {
        result.floor = result.height = result.slope = result.round = result.tone = result.inside = 0;
    }

    // Too far off for single strands: what these are on average, and bundles of them as streaks that
    // are always a few pixels wide.
    if (result.relief < 1) {
        float far = 1 - result.relief, streaks = 1 - smoothstep(1.5f, 3.0f, footprint), streak = 0;
        Sway sway = { 0, 0 };
        // On a limb of a few pixels not even these are seen.
        if (streaks > 0) {
            float octave = log2(max(footprint * look.streakPixels, 1.0f)), lower = floor(octave), t = octave - lower;
            sway = layerSway(angle, place.along, level.width.y, strands, 0, scatter(seed, 1), look);
            for (int i = 0; i < 2; i++) {
                float size = exp2(lower + float(i));
                uint lanes = uint(max(rint(strands / size), 4.0f));
                float v = place.along / (level.width.y * size * 8);
                streak += (i == 0 ? 1 - t : t) * (2 * valueNoise(float2((turn + sway.turn) * float(lanes), v), lanes, seed + uint(lower) + uint(i)) - 1);
            }
            streak *= streaks;
            sway.gathered *= streaks;
        }
        result.height = mix(mix(0.02f + 0.2f * streak + 0.2f * sway.gathered, -0.5f, hollow), result.height, result.relief);
        result.inside = mix(mix(0.23f - 0.1f * streak, 0.5f, hollow), result.inside, result.relief);
        result.floor = mix(mix(-0.7f, -1.4f, hollow), result.floor, result.relief);
        result.round = mix(0.55f, result.round, result.relief);
        result.tone += far * streak;
    }
    return result;
}
