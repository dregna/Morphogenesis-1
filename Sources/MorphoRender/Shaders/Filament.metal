// Strands: the ribs, rims and arcs that carry sheets, the threads that hang from their points, and the
// fine hairs at growing tips. Each is a line of places that a kernel works out for every frame, and a
// tube around it. Every one of them begins on a limb or a sheet, and its length and light follow theirs.

constant uint strandRib = 0, strandFork = 1, strandRim = 2, strandThread = 3, strandArc = 4, strandWebRim = 5, strandWebThread = 6, strandHair = 7;
constant int mostPoints = 48;

struct StrandItem {
    uint owner, kind, index;
    float share;
};

struct StrandGrid {
    uint points, sides;
};

struct StrandPoint {
    packed_float3 place;
    float radius;
    packed_float3 forth;
    float along;
    packed_float3 side;
    float heat;
    float share, tone, cool, light;
};

/// A place on a strand: where, how stout, and how brightly it glows inside.
struct StrandSpot {
    float3 place;
    float radius, heat, share;
    /// 1 where it is still a strand of the limb, and 0 out in the sheet.
    float root = 0;
};

/// Where a rib lies in its sheet at a distance from the limb. It comes out of the limb slantwise, sways a
/// little on its way, and ends where the margin has its post.
float ribAcross(Sheet sheet, float post, float d, float end, float4 h) {
    float gauge = sheet.record.gauge, far = max(d, 0.0f) / gauge, sweep = sheet.record.kind == sheetEnd ? 0.0f : 1.5f + 0.8f * h.z;
    float sway = 0.38f * (sin(0.55f * far + 6.28f * h.w) - 0.35f * sin(1.3f * far + 6.28f * h.x)) * smoothstep(0.0f, 2.0f, far);
    float free = smoothstep(0.0f, 2.2f, (end - d) / gauge);
    return saturate(post + (sway - sweep * exp(-0.55f * far)) * free * sin(M_PI_F * clamp(post, 0.06f, 0.94f)) / (ribCount - 1));
}

/// A rib of a fan at the part `t` of its way. It comes out of the strands of the limb, runs along with them for a while,
/// and lifts off into the sheet. `k` is its number; a fork leaves the rib on one side for the middle between two.
StrandSpot ribSpot(Limbs limbs, Sheet sheet, uint k, bool isFork, float t, const device LimbFlow *flows, constant LookUniforms &look) {
    const device SheetRecord &r = sheet.record;
    Limb limb = limbAt(limbs, r.limbA);
    float size = sheet.state.size, girth = look.ribGirth * size, last = ribCount - 1;
    float4 h = chanceOf(sheet, int(k), isFork ? 11 : 12);
    StrandSpot spot;
    spot.share = 1;
    if (isFork) {
        float2 fork = forkOf(sheet, int(k));
        bool fromRight = h.x > 0.5f;
        float from = (float(k) + (fromRight ? 1 : 0)) / last, to = (float(k) + 0.5f) / last;
        float end = edgeAt(limbs, sheet, to, look), d = mix(min(fork.x, end), end, t), y = saturate((d - fork.x) / (2.4f * r.gauge));
        float4 left = chanceOf(sheet, int(k) + (fromRight ? 1 : 0), 12);
        float across = mix(ribAcross(sheet, from, d, end, left), to, y * y * (3 - 2 * y));
        SheetPoint point = sheetPoint(limbs, sheet, across, d, end);
        spot.place = point.place;
        float v = saturate(d / max(fanLine(sheet, to).reach, 1e-6f));
        spot.radius = girth * 0.62f * mix(0.9f, 0.4f, v) * fork.y;
        spot.heat = rimHeat(sheet, look) * pow(v, 6.0f) * 0.35f + 0.6f * sheetHeat(limbs, sheet, point.rest, d, flows, look);
        return spot;
    }
    float u = float(k) / last, end = fanLine(sheet, u).reach;
    float4 course = r.courses[k];
    float start = ribAcross(sheet, u, 0, end, h);
    FanBase base = fanBase(limbs, limb, r.azimuth, fanArc(sheet, start));
    bool isEnd = r.kind == sheetEnd;
    float leave = base.whole / max(sin(course.x) * cos(course.y), 0.35f), run = isEnd ? base.arc - r.startA + leave : 1.8f * base.whole + 0.3f * size;
    float d = mix(-run, end, t);
    // On the skin, a little to one side of the sheet or to the other.
    float arc = max(base.arc + leave * max(cos(course.x), 0.0f) - 0.92f * (leave - d), 0.0f), aside = (k % 2 == 0 ? 1 : -1) * (0.15f + 0.5f * h.x);
    if (isEnd) aside = 2.39996f * float(k);
    FanBase there = fanBase(limbs, limb, r.azimuth, min(arc, limb.tip * limb.record.spacing));
    float hold = isEnd ? 0.76f * there.whole : there.radius;
    float3 onSkin = there.place + hold * (cos(aside) * there.outside + sin(aside) * there.across);
    SheetPoint point = sheetPoint(limbs, sheet, ribAcross(sheet, u, d, end, h), max(d, 0.0f), end);
    float w = smoothstep(0.35f * leave, 1.9f * leave, d), v = saturate(d / max(end, 1e-6f));
    spot.place = mix(onSkin, point.place, w);
    float rise = smoothstep(0.0f, isEnd ? 0.3f : 0.9f, (d + run) / run), stout = girth * (0.8f + 0.4f * h.y) * mix(1.0f, 0.42f, pow(v, 0.7f));
    if (isEnd) stout = max(stout, 0.25f * there.whole * (1 - w));
    // A short one is not stout.
    spot.radius = min(stout, 0.3f * end) * rise;
    if (!isEnd) spot.place -= (1 - w) * (1 - rise) * 1.2f * girth * (cos(aside) * there.outside + sin(aside) * there.across);
    spot.root = 1 - smoothstep(0.0f, 2.5f, d / leave);
    spot.heat = rimHeat(sheet, look) * pow(v, 6.0f) * 0.5f + sheetHeat(limbs, sheet, point.rest, max(d, 0.0f), flows, look);
    return spot;
}

/// How stout the margin is. It swells where ribs end.
float rimGirth(Sheet sheet, float toPost, float chance, constant LookUniforms &look) {
    return look.rimGirth * sheet.state.size * (0.75f + 0.75f * exp(-14 * toPost) + 0.25f * chance);
}

StrandSpot rimSpot(Limbs limbs, Sheet sheet, uint piece, float t, constant LookUniforms &look) {
    float across, toPost;
    if (sheet.isFan) {
        across = (float(piece) + t) / (ribCount - 1);
        toPost = min(min(t, 1 - t), mix(1.0f, abs(t - 0.5f), forkOf(sheet, int(piece)).y));
    } else {
        across = 0.5f - 0.5f * cos(M_PI_F * (float(piece) + t) / webScallops);
        toPost = min(t, 1 - t);
    }
    float edge = edgeAt(limbs, sheet, across, look);
    SheetPoint point = sheetPoint(limbs, sheet, across, edge, edge);
    StrandSpot spot;
    spot.place = point.place;
    spot.radius = min(rimGirth(sheet, toPost, 0.5f + 0.5f * sin(17 * across + float(sheet.record.seed & 255)), look), 0.3f * max(edge, 0.0f));
    spot.heat = rimHeat(sheet, look) * (0.65f + 0.5f * exp(-10 * toPost));
    spot.share = 1;
    return spot;
}

/// Distance between the arcs that cross a web from limb to limb. Each was once its margin.
float arcStep(Sheet sheet) { return 1.6f * sheet.record.gauge; }

StrandSpot arcSpot(Limbs limbs, Sheet sheet, uint index, float t, const device LimbFlow *flows, constant LookUniforms &look) {
    float4 h = chanceOf(sheet, int(index), 13);
    float s = (float(index) + 0.7f + 0.55f * h.x) * arcStep(sheet);
    RestPoint middle = restAt(limbs, sheet, 0.5f, min(s, sheet.length));
    // Beyond the two ends of its bend it runs on along the limbs, and into their strands.
    float x = mix(-1.0f, 1.0f, t), turned = clamp(1.35f * x, -1.0f, 1.0f), past = max(abs(1.35f * x) - 1, 0.0f) / 0.35f;
    float across = 0.5f + 0.5f * sin(0.5f * M_PI_F * turned), hang = min(0.5f * length(middle.across), 0.6f * s) * (0.75f + 0.3f * h.y);
    float lean = 0.35f * (h.z - 0.5f) * (across - 0.5f);
    float d = max(s - hang * (cos(0.5f * M_PI_F * turned) + lean) + 1.2f * sheet.state.size * past, 0.02f * s);
    SheetPoint point = sheetPoint(limbs, sheet, across, d, max(edgeAt(limbs, sheet, across, look), d));
    StrandSpot spot;
    spot.place = point.place;
    float there = smoothstep(0.1f, 1.3f, (sheet.length - s) / arcStep(sheet));
    spot.radius = look.ribGirth * sheet.state.size * (0.55f + 0.35f * h.w) * mix(0.55f, 1.0f, x * x) * there * (1 - 0.9f * past);
    // It sinks into the skin.
    if (past > 0) {
        Limb limb = limbAt(limbs, point.rest.isB ? sheet.record.limbB : sheet.record.limbA);
        Station here = station(limbs, limb, point.rest.arc / limb.record.spacing);
        float3 out = unit(spot.place - here.place, point.rest.normal);
        spot.place = here.place + out * (here.radius + spot.radius * (0.3f - past));
    }
    spot.heat = sheetHeat(limbs, sheet, point.rest, d, flows, look);
    spot.share = 1;
    return spot;
}

/// Where a thread leaves the margin.
struct ThreadRoot {
    float3 place, forth, aside;
    float across;
};

ThreadRoot threadRoot(Limbs limbs, Sheet sheet, uint index, constant LookUniforms &look) {
    ThreadRoot root;
    // The posts of a fan are its ribs and forks in turn; of a web, those between its scallops.
    root.across = sheet.isFan ? float(index) / (2 * (ribCount - 1)) : 0.5f - 0.5f * cos(M_PI_F * float(index + 1) / webScallops);
    float edge = edgeAt(limbs, sheet, root.across, look), step = 0.15f * sheet.record.gauge;
    SheetPoint end = sheetPoint(limbs, sheet, root.across, edge, edge), before = sheetPoint(limbs, sheet, root.across, max(edge - step, 0.0f), edge);
    root.place = end.place;
    root.forth = unit(end.place - before.place, end.rest.outward);
    root.aside = end.rest.normal;
    return root;
}

float3 turnedBy(float3 v, float3 axis, float angle) {
    return v * cos(angle) + cross(axis, v) * sin(angle) + axis * dot(axis, v) * (1 - cos(angle));
}

kernel void strandPoints(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                         const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                         const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                         const device StrandItem *items [[buffer(5)]], constant StrandGrid &grid [[buffer(6)]],
                         const device SheetRecord *sheets [[buffer(7)]], device StrandPoint *result [[buffer(9)]],
                         constant LookUniforms &look [[buffer(10)]], const device LimbFlow *flows [[buffer(11)]], const device SheetPosts *posts [[buffer(12)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    StrandItem item = items[id];
    int count = min(int(grid.points), mostPoints);
    float3 places[mostPoints + 1];
    float radii[mostPoints + 1], heats[mostPoints + 1], cools[mostPoints + 1];
    float share = item.share, light = 1, tone = 0;

    if (item.kind == strandHair) {
        // Hairs come in groups that part twice on the way out, like the arms of a plume.
        Limb limb = limbAt(limbs, item.owner);
        const device LimbRecord &record = limb.record;
        LimbLife life = lifeOf(record, frame);
        float scale = record.scale, awake = life.growing * smoothstep(0.1f, 0.7f, life.glow);
        uint hair = item.index * 37 % 96, arm = hair / 24, bough = hair / 8, twig = hair / 2;
        float4 a = fractions(scatter(scatter(record.seed, arm), 21)), m = fractions(scatter(scatter(record.seed, bough), 24)), b = fractions(scatter(scatter(record.seed, twig), 22)), c = fractions(scatter(scatter(record.seed, hair), 23));
        float back = scale * (0.04f + 0.06f * float(arm)), u = max(limb.tip - back / record.spacing, 0.0f);
        Station here = station(limbs, limb, u);
        float3 along = normalize(here.first), normal = bearing(limbs, limb, u, along), other = cross(along, normal);
        float around = 2.39996f * float(arm) + a.x;
        float3 out = cos(around) * normal + sin(around) * other, way = normalize(along * (1.0f - 0.10f * float(arm)) + out * (0.45f + 0.3f * a.y));
        float3 axis = normalize(cross(way, along) + 0.5f * (a.xyz - 0.5f));
        float whole = look.sprayLength * scale * (0.55f + 0.45f * c.y) * awake * (1 - 0.07f * float(arm)), step = whole / count;
        float3 place = here.place + out * here.radius * 0.7f;
        for (int i = 0; i <= count; i++) {
            float t = float(i) / count;
            places[i] = place;
            cools[i] = 1;
            radii[i] = look.sprayGirth * scale * mix(1.0f, 0.3f, sqrt(t)) * awake;
            heats[i] = 1.6f * look.glow * exp(-7 * t) * awake;
            // All of an arm bend together, then all of a twig, then each by itself.
            float3 pull = 1.2f * (a.yzw - 0.5f);
            if (t > 0.1f) pull += 4.2f * (m.xyz - 0.5f);
            if (t > 0.3f) pull += 4.0f * (b.xyz - 0.5f);
            if (t > 0.55f) pull += 4.5f * (c.xyz - 0.5f);
            way = normalize(turnedBy(way, axis, -0.9f / count) + pull / count);
            place += way * step;
        }
        light = awake;
    } else {
        Sheet sheet = sheetAt(sheets[item.owner], frame, posts + item.owner);
        tone = chanceOf(sheet, int(item.index), item.kind).x - 0.5f;
        float grown = smoothstep(0.0f, 0.5f, sheet.shown);
        light = sheet.shown;
        if (item.kind == strandThread || item.kind == strandWebThread) {
            ThreadRoot root = threadRoot(limbs, sheet, item.index, look);
            float4 h = chanceOf(sheet, int(item.index), 14);
            float reach = sheet.isFan ? fanLine(sheet, root.across).reach : sheet.length;
            float whole = look.threadLength * sheet.record.gauge * (0.3f + 1.3f * h.x * h.x) * step(0.35f, h.w) * smoothstep(1.0f, 3.0f, reach / sheet.record.gauge) * grown;
            if (sheet.isFan && item.index % 2 == 1) whole *= 0.6f * smoothstep(0.7f, 1.0f, forkOf(sheet, int(item.index / 2)).y);
            float3 way = root.forth, axis = normalize(root.aside + 0.6f * (h.yzw - 0.5f)), place = root.place;
            float sign = h.y > 0.5f ? 1 : -1;
            for (int i = 0; i <= count; i++) {
                float t = float(i) / count;
                places[i] = place;
                cools[i] = 0;
                radii[i] = min(0.026f * sheet.state.size * mix(1.0f, 0.22f, pow(t, 0.5f)), 0.05f * whole) * grown;
                heats[i] = 0.5f * rimHeat(sheet, look) * exp(-6 * t);
                // First one way, then the other, and at the end round and round.
                float bend = sign * (2.2f * sin(2.6f * t + h.z) - 0.7f + 26 * pow(t, 6.0f) * (0.4f + h.w));
                way = turnedBy(way, axis, bend / count);
                axis = normalize(axis + 0.8f / count * (h.zwx - 0.5f));
                place += way * whole / count;
            }
        } else {
            for (int i = 0; i <= count; i++) {
                float t = float(i) / count;
                StrandSpot spot;
                if (item.kind == strandRib || item.kind == strandFork) spot = ribSpot(limbs, sheet, item.index, item.kind == strandFork, t, flows, look);
                else if (item.kind == strandArc) spot = arcSpot(limbs, sheet, item.index, t, flows, look);
                else spot = rimSpot(limbs, sheet, item.index, t, look);
                places[i] = spot.place;
                radii[i] = spot.radius * grown;
                heats[i] = spot.heat;
                cools[i] = -spot.root;
            }
        }
    }

    // Frames that turn as little as they can.
    float3 forth = unit(places[1] - places[0], frame.forward.xyz), side = unit(cross(forth, abs(forth.y) < 0.9f ? float3(0, 1, 0) : float3(1, 0, 0)), frame.right.xyz);
    float along = 0;
    for (int i = 0; i <= count; i++) {
        float3 next = unit(places[min(i + 1, count)] - places[max(i - 1, 0)], forth);
        side = unit(side - dot(side, next) * next, cross(next, frame.forward.xyz));
        forth = next;
        if (i > 0) along += distance(places[i], places[i - 1]);
        device StrandPoint &p = result[id * (grid.points + 1) + i];
        p.place = places[i];
        p.radius = radii[i];
        p.forth = forth;
        p.along = along;
        p.side = side;
        p.heat = heats[i];
        p.share = share;
        p.tone = tone;
        p.cool = cools[i];
        p.light = light;
    }
}

struct StrandVertex {
    float4 position [[position, invariant]];
    float3 place, normal, forth;
    float2 around;
    float along, radius, heat, coverage, part;
    float cool;
    float tone [[flat]], light [[flat]];
    uint owner [[flat]];
};

vertex StrandVertex strandVertex(uint index [[vertex_id]], uint instance [[instance_id]], constant FrameUniforms &frame [[buffer(0)]],
                                 const device StrandItem *items [[buffer(5)]], constant StrandGrid &grid [[buffer(6)]],
                                 const device StrandPoint *points [[buffer(9)]], constant float4 &shift [[buffer(12)]]) {
    uint row = index / grid.sides;
    const device StrandPoint &p = points[instance * (grid.points + 1) + row];
    float angle = 2 * M_PI_F * float(index % grid.sides) / grid.sides;
    float3 forth = p.forth, side = p.side, out = cos(angle) * side + sin(angle) * cross(forth, side), place = p.place + shift.xyz;
    float size = frame.focalPixels / max(length(place), 1e-6f), pixels = p.radius * size, least = 0.55f;
    StrandVertex v;
    v.coverage = min(pixels / least, 1.0f) * p.share;
    v.radius = max(pixels, least) / size;
    // One that is not there at all takes no room.
    if (p.radius <= 0 || p.share <= 0) v.radius = v.coverage = 0;
    v.place = place + v.radius * out;
    v.position = frame.clipFromEye * float4(v.place, 1);
    v.normal = out;
    v.forth = forth;
    v.around = float2(cos(angle), sin(angle));
    v.along = p.along;
    v.heat = p.heat;
    v.part = float(row) / grid.points;
    v.tone = p.tone;
    v.cool = p.cool;
    v.light = p.light;
    v.owner = items[instance].owner;
    return v;
}

fragment FineMask strandDepthFragment(StrandVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]]) {
    return { samplesOf(in.coverage, in.position.xy + frame.corner) };
}

fragment float4 strandFragment(StrandVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                               constant ShadowUniforms &shadows [[buffer(3)]], const device SheetRecord *sheets [[buffer(7)]],
                               depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]], texture2d<float> occlusion [[texture(2)]]) {
    float3 view = -normalize(in.place), smooth = unit(in.normal, view), forth = unit(in.forth, view), across = cross(forth, smooth);
    float2 pixel = in.position.xy + frame.corner;
    Tissue tissue;
    float3 normal = smooth;
    if (in.cool > 0.5f) {
        // Hairs are clear as glass, warm where they begin and cool at their ends.
        tissue = { mix(look.pearl.rgb, look.bead.rgb, 0.25f + 0.4f * in.part), emberColor(in.heat, look) + look.bead.rgb * look.beadLight * 0.05f * in.light * in.part, 1, 1.3f, 0.1f, 1 };
    } else {
        Sheet sheet = sheetAt(sheets[in.owner], frame);
        tissue = sheetTissue(sheet, frame, look);
        // Twisted of finer ones, as limbs are.
        float angle = atan2(in.around.y, in.around.x), turn = in.along / max(in.radius, 1e-6f);
        float a = 5 * angle + 0.55f * turn + 1.3f * sin(0.21f * turn), b = 4 * angle - 0.38f * turn + sin(0.17f * turn + 2);
        float print = 6 * fwidth(in.along) / max(in.radius, 1e-6f) + 0.0f, seen = 1 - smoothstep(0.8f, 2.5f, print * 0.6f);
        float first = 0.5f + 0.5f * cos(a), second = 0.5f + 0.5f * cos(b) - 0.25f, high = max(first, second);
        float rise = first > second ? -0.5f * 5 * sin(a) : -0.5f * 4 * sin(b);
        normal = normalize(smooth - look.relief * 0.35f * seen * rise * 0.35f * across);
        // Where it still lies among those of the limb it is as they are.
        float root = saturate(-in.cool);
        tissue.albedo = mix(tissue.albedo, look.champagne.rgb * 0.8f, 0.5f * root);
        tissue.albedo = mix(tissue.albedo, look.gold.rgb, (0.45f + 0.4f * root) * seen * (1 - smoothstep(0.1f, 0.55f + 0.2f * root, high))) * (1 + 0.25f * in.tone);
        tissue.openness = mix(1.0f, 0.55f + 0.45f * high, seen);
        tissue.albedo = mix(tissue.albedo, look.gold.rgb, 0.75f * saturate(0.5f * in.heat));
        tissue.emission = emberColor(in.heat, look) * mix(0.55f, 1.0f, 1 - high * seen) * 0.8f;
    }
    return litTissue(tissue, in.place, normal, smooth, pixel, frame, look, shadows, fineShadow, wideShadow, occlusion);
}

// MARK: Beads and buds

struct BeadVertex {
    float4 position [[position, invariant]];
    float3 place;
    float2 spot;
    float radius, coverage, heat [[flat]];
    float cool [[flat]], light [[flat]];
    uint limb [[flat]];
};

BeadVertex beadCorner(uint index, float3 center, float radius, float share, constant FrameUniforms &frame) {
    float size = frame.focalPixels / max(length(center), 1e-6f), pixels = radius * size, least = 0.8f;
    BeadVertex v;
    v.coverage = radius > 0 ? min(pixels / least, 1.0f) * share : 0;
    v.radius = radius > 0 ? max(pixels, least) / size : 0;
    v.spot = float2(index & 1 ? 1 : -1, index & 2 ? 1 : -1);
    float3 toward = -normalize(center), right = normalize(cross(frame.up.xyz, toward)), up = cross(toward, right);
    v.place = center + v.radius * (1.1f * v.spot.x * right + 1.1f * v.spot.y * up + 0.7f * toward);
    v.spot *= 1.1f;
    v.position = frame.clipFromEye * float4(v.place, 1);
    return v;
}

/// At the end of a hair a point of light, and of some threads a drop.
vertex BeadVertex beadVertex(uint index [[vertex_id]], uint instance [[instance_id]], constant FrameUniforms &frame [[buffer(0)]],
                             const device StrandItem *items [[buffer(5)]], constant StrandGrid &grid [[buffer(6)]],
                             const device StrandPoint *points [[buffer(9)]], constant LookUniforms &look [[buffer(10)]]) {
    const device StrandPoint &p = points[instance * (grid.points + 1) + grid.points];
    float chance = fractions(scatter(scatter(items[instance].owner, items[instance].index), 41)).x;
    uint kind = items[instance].kind;
    bool isThread = kind == strandThread || kind == strandWebThread;
    float radius = p.cool > 0.5f ? look.beadSize * p.radius * (2.4f + 2.4f * chance) : isThread && chance > 0.6f ? 3.2f * p.radius : 0;
    BeadVertex v = beadCorner(index, p.place, radius, p.share, frame);
    v.heat = 0;
    v.cool = p.cool;
    v.light = p.light * (0.4f + 0.6f * chance);
    v.limb = noLimb;
    return v;
}

/// Buds sit close together around the end of a limb that has done with growing.
vertex BeadVertex budVertex(uint index [[vertex_id]], uint instance [[instance_id]], constant FrameUniforms &frame [[buffer(0)]],
                            const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                            const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                            const device StrandItem *items [[buffer(5)]], constant LookUniforms &look [[buffer(10)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    StrandItem item = items[instance];
    Limb limb = limbAt(limbs, item.owner);
    LimbLife life = lifeOf(limb.record, frame);
    float4 h = fractions(scatter(scatter(limb.record.seed, item.index), 51));
    float scale = limb.record.scale, back = scale * 0.13f * float(item.index) * (0.8f + 0.4f * h.x), u = max(limb.tip - back / limb.record.spacing, 0.0f);
    Station here = station(limbs, limb, u);
    float3 along = normalize(here.first), normal = bearing(limbs, limb, u, along);
    float around = 2.39996f * float(item.index);
    float3 out = cos(around) * normal + sin(around) * cross(along, normal);
    float sound = (1 - life.growing) * (1 - smoothstep(0.0f, 0.3f, life.decay)) * (1 - life.ending) * smoothstep(0.0f, 0.02f, life.vigor);
    float radius = look.budSize * scale * (0.6f + 0.6f * h.y) * sound;
    BeadVertex v = beadCorner(index, here.place + out * (here.radius + 0.6f * radius) + along * 0.4f * radius, radius, item.share, frame);
    v.heat = 0.25f * look.glow * smoothstep(0.2f, 0.9f, life.glow) * h.z;
    v.cool = 0;
    v.light = 1;
    v.limb = item.owner;
    return v;
}

fragment FineMask beadDepthFragment(BeadVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]]) {
    float r = length(in.spot), soft = max(fwidth(r), 1e-4f);
    return { samplesOf(in.coverage * saturate((1 - r) / soft + 0.5f), in.position.xy + frame.corner) };
}

fragment float4 beadFragment(BeadVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                             constant ShadowUniforms &shadows [[buffer(3)]], depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]],
                             texture2d<float> occlusion [[texture(2)]]) {
    float3 toward = -normalize(in.place), right = normalize(cross(frame.up.xyz, toward)), up = cross(toward, right);
    float2 spot = in.spot / max(length(in.spot), 1.0f);
    float3 normal = normalize(spot.x * right + spot.y * up + sqrt(max(1 - dot(spot, spot), 0.0f)) * toward);
    Tissue tissue = { look.pearl.rgb, 0, 1, 1.3f, 3 * look.sheen, 0.6f };
    if (in.cool > 0.5f) {
        tissue.albedo = look.bead.rgb;
        tissue.emission = look.bead.rgb * look.beadLight * in.light * (0.35f + 0.65f * (1 - dot(spot, spot)));
    } else if (in.limb != noLimb) {
        // Folded like a bud, and warm at the seams.
        float fold = 0.5f + 0.5f * cos(9 * atan2(spot.y, spot.x) + 5 * length(spot));
        tissue.albedo = mix(look.champagne.rgb, look.pearl.rgb, 0.4f + 0.6f * fold);
        tissue.openness = 0.7f + 0.3f * fold;
        tissue.emission = emberColor(in.heat, look) * (1.2f - fold);
    }
    return litTissue(tissue, in.place, normal, normal, in.position.xy + frame.corner, frame, look, shadows, fineShadow, wideShadow, occlusion);
}

// MARK: Made once

/// Cells for the lace: how far a place is from the wall between the two nearest cells, in cells, and
/// a number for the cell. It repeats after eight cells.
kernel void makeLace(uint3 id [[thread_position_in_grid]], texture3d<float, access::write> lace [[texture(0)]]) {
    const int cells = 8;
    float3 p = (float3(id) + 0.5f) / float(lace.get_width()) * cells, base = floor(p);
    float3 nearest = 0;
    float first = 1e9f, chance = 0;
    for (int pass = 0; pass < 2; pass++) {
        float wall = 1e9f, blend = 0, total = 0;
        for (int i = 0; i < 125; i++) {
            float3 cell = base + float3(i % 5, (i / 5) % 5, i / 25) - 2;
            uint name = scatter(scatter(scatter(17, wrapped(int(cell.x), cells)), wrapped(int(cell.y), cells)), wrapped(int(cell.z), cells));
            float3 away = cell + 0.08f + 0.84f * fractions(name).xyz - p;
            float size = length_squared(away);
            if (pass == 0) {
                if (size < first) {
                    first = size;
                    nearest = away;
                    chance = fractions(scatter(name, 3)).x;
                }
            } else {
                float3 between = away - nearest;
                float gap = length(between);
                if (gap < 1e-4f) continue;
                float off = dot(0.5f * (away + nearest), between / gap);
                wall = min(wall, off);
                // Corners are rounded: walls near each other count together.
                float weight = exp(-14 * off);
                blend += weight;
                total += weight * off;
            }
        }
        if (pass == 1) {
            float round = -log(max(blend, 1e-20f)) / 14 + 0.05f;
            lace.write(float4(clamp(min(round, wall + 0.05f), 0.0f, 1.0f), chance, 0, 0), id);
        }
    }
}
