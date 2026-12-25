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
    /// How many pixels wide it is out of focus. What is lost in that is not worked out.
    float blur;
};

SkinReach skinReach(SkinPlace place, float blur) {
    // Not the change of the angle itself, which jumps where it begins anew.
    float2 dx = dfdx(place.bearing), dy = dfdy(place.bearing);
    float size = max(length_squared(place.bearing), 1e-6f);
    float2 turn = float2(place.bearing.x * dx.y - place.bearing.y * dx.x, place.bearing.x * dy.y - place.bearing.y * dy.x) / size;
    return { length(turn), length(float2(dfdx(place.along), dfdy(place.along))), abs(blur) };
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
    /// By how much the uppermost tissue rises along the limb.
    float climb;
    /// How much higher than `height` it is by what is finer than strands.
    float lift;
    /// How far one looks into an opening between fibres, where there is light behind them, 0 to 1.
    float glint;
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

// MARK: Finer than strands
//
// A strand is a bundle of fibres, each of these a bundle of finer ones, and so on: one law at every size, with the golden ratio to the
// third power from one to the next. Between strands one looks down on a net, through its openings on a finer one that lies deeper, and
// so on. Each is there only as far as a pixel can show it, so from afar none of this is worked out, and from near there is always more.

/// How much finer each level is than the last.
constant float fineStep = 4.236068f;
/// As many as single numbers can tell places apart for.
constant int fineLevels = 4;

/// How much of something can be made out if a pixel is `print` of its widths wide.
float seenAtPrint(float print) { return 1 - smoothstep(0.04f, 0.26f, print); }

/// Like a sine, and as smooth to the eye, for a fraction of its price. `turns` counts whole waves.
float4 waves(float4 turns) {
    float4 part = fract(turns) - 0.5f;
    return -8 * part * (1 - 2 * abs(part));
}

/// What is seen at a place of a bundle.
struct Fibre {
    /// Above the gaps between fibres, in their widths, and how that rises across the bundle.
    float height, slope;
    /// 1 on the back of a fibre, down to 0 at its edges and between them.
    float bulge;
    /// 1 where fibres have parted.
    float gap;
    /// The own shade of the uppermost, from -1 to 1; where on it the place is, from -1 to 1 and beyond at its sides; and its name.
    float tone, across;
    uint name;
};

/// `d` is the place across the bundle, from -1 to 1, and `l` that along it, in widths of the bundle. Fibres wind about it, each a little in its own
/// way, dive under each other, and part here and there.
Fibre fibreAt(float d, float l, float print, uint bundle) {
    float4 h = fractions(scatter(bundle, 3));
    // Six on the side that is seen. They wind one way or the other.
    float wound = 6 * asin(clamp(d, -1.0f, 1.0f)) / M_PI_F;
    float x = wound + (h.x < 0.5f ? -1 : 1) * (0.30f + 0.55f * h.y) * l + dot(waves(float4(0.065f, 0.175f, 0, 0) * l + h.zwxx).xy, float2(0.8f, 0.35f));
    float cell = floor(x), sharpness = clamp(0.9f / max(print, 0.05f), 3.0f, 18.0f), total = 0, highest = -1e6f;
    Fibre result = {};
    for (int k = -1; k <= 1; k++) {
        uint own = scatter(bundle, as_type<uint>(int(cell) + k));
        float4 g = fractions(own);
        float3 bent = waves(l * (float4(0.175f, 0.111f, 0.143f, 0) + 0.095f * g.yzwx) + g).xyz;
        float wide = 0.5f * (0.94f + 0.34f * g.z) * (1 - 0.30f * smoothstep(0.6f, 1.0f, bent.z));
        float e = (x - cell - float(k) - 0.5f - 0.22f * bent.x) / wide, bulge = max(1 - e * e, 0.0f), beyond = max(abs(e) - 1, 0.0f);
        float height = 0.9f * wide * bulge + 0.24f * bent.y - 1.6f * wide * beyond, weight = exp2(sharpness * height);
        total += weight;
        result.height += weight * height;
        result.slope += weight * (beyond > 0 ? 0 : -1.5f * e);
        result.bulge += weight * bulge;
        result.tone += weight * (2 * g.y - 1);
        if (height > highest) (highest = height, result.across = e, result.name = own);
    }
    result.height /= total;
    result.slope /= total;
    result.bulge /= total;
    result.tone /= total;
    result.gap = smoothstep(0.92f, 1.10f, abs(result.across));
    return result;
}

/// All levels of fibres together: what they add to a strand.
struct Fibres {
    float slope, climb, shade, tone, gap;
};

/// `print` is how many widths of the strand a pixel is wide.
Fibres fibresOf(float d, float l, float print, uint strand) {
    Fibres sum = { 0, 0, 1, 0, 0 };
    float whole = 1;
    for (int k = 0; k < 3; k++) {
        print *= fineStep;
        // Toward its sides a bundle turns away, and its fibres crowd.
        float shown = seenAtPrint(print / sqrt(max(1 - d * d, 0.01f))) * whole;
        if (shown <= 0) break;
        Fibre fibre = fibreAt(d, l, print, strand);
        sum.slope += shown * fibre.slope;
        sum.climb += shown * 0.35f * fibre.slope * ((strand & 1) == 0 ? 1 : -1);
        // On average 1, so that nothing turns darker or paler as one comes nearer.
        sum.shade *= mix(1.0f, 0.42f + 0.88f * fibre.bulge, shown * (k == 0 ? 1.0f : 0.65f));
        sum.tone += shown * (k == 0 ? 0.7f : 0.4f) * fibre.tone;
        sum.gap = max(sum.gap, shown * fibre.gap);
        // Where fibres have parted one looks on one that lies deeper.
        d = fibre.across - 2 * rint(0.5f * fibre.across);
        l *= fineStep;
        strand = fibre.name + uint(abs(fibre.across) > 1);
    }
    return sum;
}

/// Where a place lies in a net of cells of uneven form and size.
struct Mesh {
    /// Distance from the nearest thread of the net, in widths of a cell, and how far along the thread it is, from its middle.
    float off, run;
    /// The way in which the distance grows.
    float2 rise;
    /// Of the cell, and of the cord there, which is the same on both of its sides.
    float chance, cord;
    /// Which of its two sides this is, -1 or 1.
    float side;
    /// 1 in the middle of the cell, and less toward its edges.
    float middle;
};

/// `p` counts cells; there are `period` of them around the limb.
Mesh meshAt(float2 p, int period, uint seed) {
    float2 cell = floor(p), t = p - cell;
    float2 first = 0, second = 0;
    float nearest = 1e6f, next = 1e6f;
    Mesh mesh = { 0, 0, 0, 0, 0, 0, 0 };
    float other = 0;
    // From the middle outward. Of a cell that lies farther off than two points that are known already nothing is asked.
    for (int j = 0; j < 3; j++) {
        int y = j < 2 ? j : -1;
        float down = max(max(float(y) + 0.12f - t.y, t.y - float(y) - 0.88f), 0.0f);
        if (down * down >= next) continue;
        uint row = scatter(seed, as_type<uint>(int(cell.y) + y));
        for (int i = 0; i < 3; i++) {
            int x = i < 2 ? i : -1;
            float aside = max(max(float(x) + 0.12f - t.x, t.x - float(x) - 0.88f), 0.0f);
            if (aside * aside + down * down >= next) continue;
            float4 h = fractions(scatter(row, wrapped(int(cell.x) + x, period)));
            float2 away = t - float2(x, y) - 0.12f - 0.76f * h.xy;
            float size = length_squared(away);
            if (size < nearest) {
                (next = nearest, second = first, other = mesh.chance, nearest = size, first = away, mesh.chance = h.z);
            } else if (size < next) {
                (next = size, second = away, other = h.z);
            }
        }
    }
    // Half way between the two points nearest to it runs the thread.
    float2 between = first - second;
    float apart = max(length(between), 1e-4f);
    mesh.off = 0.5f * (next - nearest) / apart;
    mesh.rise = between / apart;
    mesh.middle = max(1 - 1.6f * nearest, 0.0f);
    mesh.side = mesh.chance < other ? -1 : 1;
    mesh.cord = fract(7.31f * (mesh.chance + other));
    // Going by the two points and not by the count of cells, which begins anew where the net closes around the limb.
    mesh.run = 0.5f * mesh.side * dot(first + second, float2(-mesh.rise.y, mesh.rise.x));
    return mesh;
}

/// What is seen between strands: nets behind nets.
struct Depths {
    /// How much of the place is a thread of some net, how far down that is, from 0 to 1, and how far it leans, around and along.
    float firm, down;
    float2 rise;
    /// How far one looks between all of them, to where there is light; and how much darker than elsewhere it is beside threads.
    float open, shade;
};

/// `x` counts the strands around the limb, of which there are `strands`, and `l` the length along it, both in widths of a strand. `lean` is as for `weave`.
Depths depthsAt(float x, float l, float2 lean, float strands, float print, uint seed) {
    Depths sum = { 0, 0, 0, 0, 0 };
    float left = 1, found = 0, wide = 1;
    float3 spot = 0;
    // The first is of threads that span from strand to strand, far apart; the others are ever closer.
    for (int k = 0; k <= fineLevels; k++) {
        float finer = k == 0 ? 0.55f : 1.3f * pow(3.4f, float(k - 1)), lanes = max(rint(strands * finer), 3.0f), deep = k == 0 ? 0.25f : 0.8f + 0.45f * float(k);
        finer = lanes / strands;
        float seen = seenAtPrint(0.8f * print * finer);
        if (seen <= 0 || left < 0.1f) break;
        // Cells are longer than wide.
        float2 p = float2((x - lean.x * deep) * finer, 0.72f * (l - lean.y * deep) * finer);
        // Bent a little, by waves of which there is a whole number around the limb, so that the net closes there.
        float wave = 2 * M_PI_F * max(rint(1.7f * lanes / (2 * M_PI_F)), 1.0f) / lanes;
        p.y += 0.22f * sin(wave * p.x + 2 * k);
        p.x += 0.22f * sin(1.7f * p.y + k);
        Mesh mesh = meshAt(p, int(lanes), scatter(seed, uint(40 + k)));
        float thick = k == 0 ? 0.028f + 0.016f * mesh.cord : 0.040f + 0.060f * mesh.cord, soft = max(0.6f * print * finer, 0.010f);
        float firm = seen * (1 - smoothstep(thick - soft, thick + soft, mesh.off)), r = saturate(mesh.off / thick);
        // Not all of the first are there.
        if (k == 0) firm *= step(0.4f, mesh.cord);
        sum.firm += left * firm;
        sum.down += left * firm * float(k) / float(fineLevels);
        sum.rise += left * firm * 1.2f * r * mesh.rise;
        if (left * firm > found) {
            // Where on the cord the place is, across it and along.
            (found = left * firm, wide = 2 * thick / finer);
            spot = float3(mesh.side * r, mesh.run / (2 * thick), mesh.cord);
        }
        left *= 1 - firm;
        // Before light from deeper down they stand dark.
        sum.open *= 1 - 0.7f * firm;
        if (k == 0) continue;
        // Some cells are open down to where the light is, and it is brightest in their middle; there the finer net is faint. In the others it is all there is.
        float open = seen * smoothstep(0.62f, 0.70f, mesh.chance);
        sum.open += left * open * mesh.middle * mesh.middle;
        sum.shade += left * seen * (0.75f * exp(-9 * mesh.off) + 1.1f * open);
        left *= 1 - 0.5f * open;
    }
    // Cords, too, are bundles of fibres.
    if (found > 0.02f && seenAtPrint(fineStep * print / wide) > 0) {
        Fibres own = fibresOf(spot.x, spot.y, print / wide, uint(65536 * spot.z));
        sum.rise.x += 0.6f * found * own.slope;
        sum.shade += found * 0.9f * (1 - own.shade);
    }
    return sum;
}

/// Collects what lies above one place. The higher tissue hides the lower, softly over a pixel.
struct Heap {
    float sharpness;
    /// How steeply a strand ends at its edges.
    float fall;
    float total, height, slope, round, tone, inside;
    /// The highest strand: how high, where on it the place is, across from -1 to 1 and along in its widths; and its name, which is that of the one
    /// it was split from and of the one it becomes.
    float top, across;
    float2 along;
    uint2 name;
    /// Whether the slope beside a strand that ends lies above the one that this is, so that `slope` and `round` know nothing of it.
    bool isBeside;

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
        uint2 name = { t < 1 ? scatter(seed + uint(level.strands), pair) : 0, t > 0 ? scatter(seed + uint(count), own) : 0 };
        float4 parent = t < 1 ? fractions(name.x) : float4(0), child = t > 0 ? fractions(name.y) : float4(0);
        // Each has its own way of winding, of diving under its neighbours, and its own girth.
        float2 wind = sin(v / (19 + 17 * float2(parent.x, child.x)) + 40 * float2(parent.y, child.y));
        float2 dive = sin(v / (10 + 9 * float2(parent.z, child.z)) + 40 * float2(parent.w, child.w));
        float2 girth = float2(parent.w, child.w);
        girth = stout * (0.55f + 0.6f * girth * girth);
        float middle = mix(j - float(own & 1) + 1 + 0.9f * wind.x, j + 0.5f + 0.45f * wind.y, t);
        float wide = mix(girth.x, 0.5f * girth.y, t);
        float d = (x - middle) / wide, bulge = max(1 - d * d, 0.0f), beyond = max(abs(d) - 1, 0.0f);
        float height = 0.95f * wide * unit * bulge + 0.2f * mix(dive.x, dive.y, t) - sunk - heap.fall * beyond;
        heap.add(height, beyond > 0 ? 0 : -1.7f * d, bulge, 2 * mix(parent.z, child.z, t) - 1, 0);
        // Of two the one that is a strand there, and not only the slope beside it.
        bool isOn = beyond <= 0, wasOn = abs(heap.across) <= 1;
        if (isOn == wasOn ? height > heap.top : isOn) {
            heap.isBeside = isOn && !wasOn && heap.top > height;
            (heap.top = height, heap.across = d, heap.along = along / level.width, heap.name = name);
        } else if (wasOn && !isOn && height > heap.top) {
            heap.isBeside = true;
        }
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

/// How much of the nets is there: they begin to be seen a little earlier than fibres.
float netSeen(float netPrint) { return 1 - smoothstep(0.05f, 0.11f, netPrint); }

/// What strands consist of, and what lies between them. A pixel is `print` widths of a strand wide, and `netPrint` of those the way it is longest.
/// `ground` is the height of what lies below them.
void addFineTissue(thread Weave &weave, thread const Heap &heap, float ground, float turn, float along, float2 lean, WeaveLevel level, float print, float netPrint, uint seed) {
    // The edge is as sharp as a pixel can show it.
    float t = level.split, soft = clamp(6 * print, 0.008f, 0.06f), on = 1 - smoothstep(0.99f - soft, 0.99f + soft, abs(heap.across)), nets = netSeen(netPrint);
    // Beside a strand, where it is gone and has not yet fallen to what lies below, there is nothing to be seen of either. There one looks down on
    // the nets already, in the shade of the strand, or a blank strip would lie there that is the wider the nearer one is.
    if (heap.isBeside && nets > 0) {
        weave.slope = mix(weave.slope, -1.7f * heap.across, nets);
        weave.round = mix(weave.round, 1 - heap.across * heap.across, nets);
    }
    float bare = (1 - on) * (1 - weave.inside) * nets;
    weave.lift -= bare * (weave.height - ground);
    weave.floor = mix(weave.floor, ground, bare);
    weave.inside += bare * (1 - weave.inside);
    weave.round = mix(weave.round, 0.5f, bare);
    weave.slope *= 1 - bare;
    float inside = weave.inside;
    if (inside < 0.98f && on > 0) {
        // While a strand splits, the fibres of what it was go over into those of what it becomes.
        float share = smoothstep(0.42f, 0.58f, t);
        Fibres own = { 0, 0, 0, 0, 0 };
        for (int i = 0; i < 2; i++) {
            float part = i == 0 ? 1 - share : share;
            if (part <= 0) continue;
            Fibres found = fibresOf(heap.across, heap.along[i], print, heap.name[i]);
            own.slope += part * found.slope;
            own.climb += part * found.climb;
            own.shade += part * found.shade;
            own.tone += part * found.tone;
            own.gap += part * found.gap;
        }
        float firm = (1 - inside) * on;
        weave.slope += firm * own.slope;
        weave.climb += firm * own.climb;
        weave.round *= mix(1.0f, own.shade, firm);
        weave.tone += firm * own.tone;
        weave.lift -= firm * 0.30f * own.gap;
        weave.floor = mix(weave.floor, -1.0f, firm * own.gap);
        weave.inside += 0.40f * firm * own.gap;
        weave.glint += 0.8f * firm * own.gap * own.shade;
    }
    if (inside > 0.02f && nets > 0) {
        for (int i = 0; i < 2; i++) {
            float over = smoothstep(0.42f, 0.58f, t), part = i == 0 ? 1 - over : over, strands = i == 0 ? level.strands : 2 * level.strands;
            if (part <= 0) continue;
            Depths found = depthsAt(turn * strands, along / level.width[i], lean, strands, netPrint, seed + uint(strands));
            float share = part * inside * nets;
            weave.slope += share * found.rise.x;
            weave.climb += share * found.rise.y;
            weave.floor += share * (found.firm * (0.45f - 0.8f * found.down) - 0.7f * found.shade);
            weave.lift += share * 0.55f * found.firm * (1 - found.down);
            weave.round *= 1 + share * (0.6f * found.firm - 0.75f * clamp(found.shade, -0.4f, 1.0f));
            weave.inside -= share * 0.85f * found.firm * (1 - 0.6f * found.down);
            weave.glint += share * found.open;
        }
    }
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
    result.deep = result.ember = result.climb = result.lift = result.glint = 0;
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
        // From near its edge is as clear as a pixel can show it.
        Heap heap = { clamp(0.8f / max(footprint, 0.02f), 2.5f, 40.0f), 2 + 4 * (1 - smoothstep(0.02f, 0.10f, footprint)), 0, 0, 0, 0, 0, 0, -1e6f, 2, 0, 0, false };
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
        float fine = footprint * max(1.0f, 0.7f * reach.blur);
        // Strands run along the limb and do not mind if one looks along it, but nets do.
        float net = max(fine, 0.45f * reach.along / mix(level.width.x, level.width.y, level.split) * max(1.0f, 0.7f * reach.blur));
        if (seenAtPrint(fineStep * fine) > 0 || netSeen(net) > 0) addFineTissue(result, heap, mix(-0.7f, -2.6f, result.deep), turn, place.along, lean, level, fine, net, seed);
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
