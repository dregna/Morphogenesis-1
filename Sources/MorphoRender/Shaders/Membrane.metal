// Sheets of thin living tissue: webs between two limbs, and fans that flare from one.
//
// Where the tissue of a sheet lies follows from the limbs that bear it and from courses that never change,
// so it is worked out here for every frame, and only the reach of its ribs and its condition are sent.
// A place in a sheet is `across` it, from 0 to 1, and `out` from where it is rooted, in units of the world.
// Neither ever changes for tissue once laid, and nor does its place in the world: the lace is cut by the latter.

constant uint sheetWeb = 0, sheetFrill = 1, sheetSide = 2, sheetEnd = 3;
constant int ribCount = 13;
constant float spiralB = 0.306348962530033f;

struct SheetState {
    float tension, perforation, ruffle, vitality, tear, thickness, size, growing;
};

struct SheetRecord {
    float4 anchor;
    float4 courses[13];
    float2 reaches[13];
    uint kind, limbA, limbB, seed;
    float startA, startB, lengthBefore, length;
    float azimuth, gauge, scale;
    int bornTick, growthTick;
    float growthTicks;
    int stateTick;
    float stateTicks;
    SheetState before, now;
};

struct SheetVertex {
    packed_float3 place, normal, rest;
    float across, out, edge, spread, skin, heat, along, hue;
};

/// What all lines of a sheet have to know of its neighbours: how far apart the ends of its ribs are, or
/// for a web first how wide it is at its end.
struct SheetPosts {
    alignas(16) float widths[12];
    /// How far a crest of energy in the limb fills the folds at the moment.
    float fill;
};

/// What all places in a column of the grid of a fan have in common, and the edge of any sheet.
struct SheetColumn {
    packed_float3 place, along, outside, nextPlace, nextAlong, nextOutside;
    float4 course, nextCourse;
    float radius, whole, arc, edge;
};

/// A sheet at the moment of the frame.
struct Sheet {
    const device SheetRecord &record;
    /// Only for work before drawing.
    const device SheetPosts *posts;
    SheetState state;
    float grown, length;
    /// How much of it is to be seen: nothing at vitality 0.
    float shown;
    bool isFan;
};

Sheet sheetAt(const device SheetRecord &record, constant FrameUniforms &frame, const device SheetPosts *posts = nullptr) {
    SheetState a = record.before, b = record.now, s;
    float t = progress(frame, record.stateTick, record.stateTicks);
    s.tension = mix(a.tension, b.tension, t);
    s.perforation = mix(a.perforation, b.perforation, t);
    s.ruffle = mix(a.ruffle, b.ruffle, t);
    s.vitality = mix(a.vitality, b.vitality, t);
    s.tear = mix(a.tear, b.tear, t);
    s.thickness = mix(a.thickness, b.thickness, t);
    s.size = mix(a.size, b.size, t);
    // Most webs have come to rest after a minute, and most fans after one and a half.
    float age = max(ticksSince(frame, record.bornTick), 0.0f) * frame.timeStep / (record.kind >= sheetSide ? 95.0f : 65.0f);
    s.growing = mix(a.growing, b.growing, t) / (1 + age * age);
    float grown = progress(frame, record.growthTick, record.growthTicks);
    return { record, posts, s, grown, mix(record.lengthBefore, record.length, grown), smoothstep(0.0f, 0.5f, s.vitality), record.kind >= sheetSide };
}

/// Monotone cubic interpolation, as `Fan.blend`: between two ribs never beyond the values of both.
float4 harmonic(float4 a, float4 b) {
    return select(float4(0), 2 * a * b / (a + b), a * b > 0);
}

float4 monotone(float4 before, float4 from, float4 to, float4 after, float x, bool isFirst, bool isLast) {
    float4 step = to - from;
    float4 a = isFirst ? step : harmonic(from - before, step), b = isLast ? step : harmonic(step, after - to);
    float rest = 1 - x;
    return from * (1 + 2 * x) * rest * rest + a * x * rest * rest + to * x * x * (3 - 2 * x) - b * x * x * rest;
}

/// The way a line of a fan takes, and how far it reaches.
struct FanLine {
    float4 course;
    float reach;
};

FanLine fanLine(Sheet sheet, float u) {
    const device SheetRecord &r = sheet.record;
    float place = saturate(u) * (ribCount - 1);
    int k = min(int(place), ribCount - 2), first = max(k - 1, 0), last = min(k + 2, ribCount - 1);
    float x = place - k;
    FanLine line;
    line.course = monotone(r.courses[first], r.courses[k], r.courses[k + 1], r.courses[last], x, k == 0, k == ribCount - 2);
    float4 reaches = mix(float4(r.reaches[first].x, r.reaches[k].x, r.reaches[k + 1].x, r.reaches[last].x),
                         float4(r.reaches[first].y, r.reaches[k].y, r.reaches[k + 1].y, r.reaches[last].y), sheet.grown);
    line.reach = monotone(reaches.xxxx, reaches.yyyy, reaches.zzzz, reaches.wwww, x, k == 0, k == ribCount - 2).x;
    return line;
}

/// A place on the limb of a fan, and the directions there.
struct FanBase {
    float3 place, along, outside, across;
    /// As it is drawn, and as it would be without the sheet that it runs out into.
    float radius, whole, arc;
};

FanBase fanBase(Limbs limbs, Limb limb, float azimuth, float arc) {
    Station here = station(limbs, limb, arc / limb.record.spacing);
    FanBase base;
    base.place = here.place;
    base.along = normalize(here.first);
    float3 normal = bearing(limbs, limb, arc / limb.record.spacing, base.along);
    base.outside = cos(azimuth) * normal + sin(azimuth) * cross(base.along, normal);
    base.across = cross(base.along, base.outside);
    base.radius = here.radius;
    base.whole = here.whole;
    base.arc = arc;
    return base;
}

float fanArc(Sheet sheet, float u) {
    float length = sheet.record.length;
    if (sheet.record.kind == sheetSide) return sheet.record.startA + u * length;
    float back = 2 * u - 1;
    return sheet.record.startA + length * (1 - back * back);
}

/// As `Fan.Base.point(on:distance:)`: a golden spiral that opens outward.
float3 fanWay(FanBase base, float4 course, float distance) {
    float2 lean = float2(cos(course.x), sin(course.x)), lift = float2(cos(course.y), sin(course.y));
    float3 forth = lean.x * base.along + lean.y * base.outside, ahead = lift.x * forth + lift.y * base.across;
    float tightness = length(course.zw), q = tightness * distance;
    if (q < 1e-3f) return base.place + distance * ahead;
    float3 back = lean.x * base.outside - lean.y * base.along, up = lift.x * base.across - lift.y * forth;
    float3 side = (course.z * back + course.w * up) / tightness;
    float turned = log(1 + q) / spiralB, x = (1 + q) * cos(turned) - 1, y = (1 + q) * sin(turned);
    float unit = tightness * (1 + 1 / (spiralB * spiralB));
    return base.place + (x + y / spiralB) / unit * ahead + (y - x / spiralB) / unit * side;
}

/// The tissue of a sheet at rest, without its folds, and how it lies.
struct RestPoint {
    float3 place, normal;
    /// How it goes on across the sheet, for all of its width, and outward for a unit of the world.
    float3 across, outward;
    /// Distance from the nearest skin of a limb, in radii of that; less than 0 inside.
    float skin;
    /// The arc length on the limb that it belongs to, and which of the two that is.
    float arc;
    bool isB;
};

constant float columnStep = 1.0f / 128;

RestPoint fanRest(FanBase here, FanBase there, FanLine line, FanLine next, Sheet sheet, float u, float d) {
    float other = u < 0.5f ? u + columnStep : u - columnStep;
    float ahead = 0.01f * sheet.record.gauge;
    RestPoint p;
    p.place = fanWay(here, line.course, d);
    p.across = (fanWay(there, next.course, max(d, ahead)) - (d > ahead ? p.place : fanWay(here, line.course, ahead))) / (other - u);
    p.outward = (fanWay(here, line.course, d + ahead) - p.place) / ahead;
    p.normal = unit(cross(p.across, p.outward), here.across);
    float3 off = p.place - here.place;
    p.skin = length(off - dot(off, here.along) * here.along) / max(here.whole, 1e-6f) - 1;
    p.arc = here.arc;
    p.isB = false;
    return p;
}

RestPoint fanRest(Limbs limbs, Limb limb, Sheet sheet, float u, float d) {
    float other = u < 0.5f ? u + columnStep : u - columnStep;
    return fanRest(fanBase(limbs, limb, sheet.record.azimuth, fanArc(sheet, u)), fanBase(limbs, limb, sheet.record.azimuth, fanArc(sheet, other)),
                   fanLine(sheet, u), fanLine(sheet, other), sheet, u, d);
}

RestPoint webRest(Limbs limbs, Limb a, Limb b, Sheet sheet, float across, float s) {
    Station from = station(limbs, a, (sheet.record.startA + s) / a.record.spacing), to = station(limbs, b, (sheet.record.startB + s) / b.record.spacing);
    float3 chord = to.place - from.place;
    float width = max(length(chord), 1e-6f), low = 0.8f * from.radius / width, high = 1 - 0.8f * to.radius / width;
    if (low > high) low = high = low / (low + 1 - high);
    float w = mix(low, high, across);
    RestPoint p;
    p.place = from.place + w * chord;
    p.across = chord * max(high - low, 1e-3f);
    p.outward = normalize(mix(from.first / a.record.spacing, to.first / b.record.spacing, w));
    p.normal = unit(cross(p.across, p.outward), limbs.frame.up.xyz);
    float fromA = w * width / max(from.radius, 1e-6f) - 1, fromB = (1 - w) * width / max(to.radius, 1e-6f) - 1;
    p.skin = min(fromA, fromB);
    p.isB = fromB < fromA;
    p.arc = (p.isB ? sheet.record.startB : sheet.record.startA) + s;
    return p;
}

RestPoint restAt(Limbs limbs, Sheet sheet, float across, float out) {
    Limb a = limbAt(limbs, sheet.record.limbA);
    if (sheet.isFan) return fanRest(limbs, a, sheet, across, out);
    return webRest(limbs, a, limbAt(limbs, sheet.record.limbB), sheet, across, out);
}

/// How many scallops the margin of a web has, by its width.
constant float webScallops = 5;

/// A share of its own for each rib or scallop, always the same.
float4 chanceOf(Sheet sheet, int index, uint use) { return fractions(scatter(scatter(sheet.record.seed, uint(index)), use)); }

/// How far out the rib between two others branches off from one of them, and how far it has grown since: 0 to 1.
float2 forkOf(Sheet sheet, int k) {
    float start = sheet.record.gauge * (0.9f + 1.5f * chanceOf(sheet, k, 3).x);
    float reach = fanLine(sheet, (float(k) + 0.5f) / (ribCount - 1)).reach;
    return float2(start, smoothstep(0.0f, 1.0f, (reach - start) / (1.6f * sheet.record.gauge)));
}

/// Whether a rib of a fan holds the margin out. The others end where it hangs, so scallops are of uneven length.
bool isPost(Sheet sheet, int k) {
    int place = k + int(sheet.record.seed % 3);
    return k <= 0 || k >= ribCount - 1 || place % 3 == int(2 * chanceOf(sheet, place / 3, 5).x);
}

/// Whether the margin runs out into a point there, with a thread. At most posts it is round, and so it is all along a young sheet.
float pointAt(Sheet sheet, int k) {
    if (chanceOf(sheet, k, 6).x >= 0.3f) return 0;
    float reach = sheet.isFan ? fanLine(sheet, float(k) / (ribCount - 1)).reach : sheet.length;
    return smoothstep(1.5f, 3.5f, reach / sheet.record.gauge);
}

/// How the margin hangs back between two posts, 1 in the middle: like a cord from a point, and from a round one evenly.
float sagAt(float x, float from, float to) {
    float even = sin(M_PI_F * x);
    return mix(even * even, 4 * x * (1 - x), mix(from, to, smoothstep(0.0f, 1.0f, x)));
}

/// The long soft wave that a margin has besides, at a place counted in ribs: it swells and sinks in its own time, here more and there
/// hardly at all, and keeps no step with the ribs. As a share of the distance between two ribs, 0 to 1.
float waveAt(Sheet sheet, float place) {
    float4 h = 2 * M_PI_F * fractions(scatter(sheet.record.seed, 15));
    float wave = 0.5f + 0.5f * sin(2 * M_PI_F * place / 1.618f + h.x + 0.9f * sin(0.7f * place + h.y));
    return wave * (0.6f + 0.4f * sin(0.9f * place + h.z));
}

/// The posts on either side of a place, in ribs.
int2 postsAround(Sheet sheet, float place) {
    int low = min(int(place), ribCount - 2), high = low + 1;
    while (!isPost(sheet, low)) low--;
    while (!isPost(sheet, high)) high++;
    return int2(low, high);
}

/// How far out the sheet ends. Ribs hold the margin, and between them it hangs back.
float edgeAt(Limbs limbs, Sheet sheet, float across, constant LookUniforms &look) {
    if (sheet.isFan) {
        FanLine line = fanLine(sheet, across);
        float place = saturate(across) * (ribCount - 1);
        int2 posts = postsAround(sheet, place);
        float x = (place - posts.x) / float(posts.y - posts.x), width = 0;
        for (int k = posts.x; k < posts.y; k++) width += sheet.posts->widths[k];
        // Not the same on both sides.
        float4 h = chanceOf(sheet, posts.x, 4);
        x = pow(x, exp2(0.7f * (h.y - 0.5f)));
        float back = sagAt(x, pointAt(sheet, posts.x), pointAt(sheet, posts.y)) * (0.6f + 1.0f * h.x * h.x);
        // From the middle of a gap to that of the next its width goes over into the other's, or the margin would have a step at the rib.
        float middle = clamp(place - 0.5f, 0.0f, float(ribCount - 2));
        int gap = min(int(middle), ribCount - 3);
        float own = mix(sheet.posts->widths[gap], sheet.posts->widths[gap + 1], smoothstep(0.0f, 1.0f, middle - gap));
        // The points lie on one long line, from which no rib stands out by itself. Where some have been held up
        // the line turns inward, as softly.
        float near = 0.22f * line.reach, side = 1.7f / (ribCount - 1), most = 1.12f * line.reach;
        near += 0.21f * (fanLine(sheet, across - side).reach + fanLine(sheet, across + side).reach);
        near += 0.18f * (fanLine(sheet, across - 2 * side).reach + fanLine(sheet, across + 2 * side).reach);
        float soft = 0.4f * near + 1e-6f, both = max(soft - abs(most - near), 0.0f) / soft;
        float reach = max(min(most, near) - 0.25f * both * both * soft, 0.0f);
        // At both ends of the sheet it turns back toward the limb in a wide bow, and leaves the outermost ribs short.
        float inner = 1 - saturate(min(across, 1 - across) / 0.2f);
        reach *= 0.55f + 0.45f * sqrt(1 - inner * inner);
        return reach - min(look.scallop * width * back + look.wave * own * waveAt(sheet, place), 0.45f * reach);
    }
    float gap = sheet.posts->widths[0], x = 2 * across - 1, turn = acos(clamp(-x, -1.0f, 1.0f)) / M_PI_F * webScallops;
    float arch = sheet.record.kind == sheetFrill ? 0.2f : 0.5f;
    int k = min(int(turn), int(webScallops) - 1);
    float sag = sagAt(turn - k, pointAt(sheet, k), pointAt(sheet, k + 1)) * (0.4f + 1.2f * chanceOf(sheet, k, 4).x);
    float back = min(arch * gap, 0.6f * sheet.length) * sqrt(max(1 - x * x, 0.0f));
    return max(sheet.length - back - min(look.scallop * 0.5f * gap / webScallops, 0.15f * sheet.length) * sag, 0.05f * sheet.length);
}

/// Where a rib lies in its sheet at a distance from the limb. It comes out of the limb slantwise, sways on its
/// way, and ends at its place on the margin. Neighbours sway alike, so they never cross.
float ribAcross(Sheet sheet, float post, float d, float end) {
    float gauge = sheet.record.gauge, far = max(d, 0.0f) / gauge, sweep = sheet.record.kind == sheetEnd ? 0.0f : 1.9f;
    float4 h = 2 * M_PI_F * fractions(scatter(sheet.record.seed, 12));
    float sway = 0.9f * (sin(0.62f * far + h.x + 3.0f * post) - 0.2f * sin(1.4f * far + h.y + 5 * post)) * smoothstep(0.0f, 2.5f, far);
    // It comes to its place on the margin gradually.
    float free = smoothstep(0.0f, min(5.5f * gauge, 0.8f * end), end - d);
    return saturate(post + (sway - sweep * exp(-0.5f * far)) * free * min(sin(M_PI_F * saturate(post)) * 1.5f, 1.0f) / (ribCount - 1));
}

/// How far the tissue stands off from its place at rest. The margin has more of it than room, and folds.
float foldAt(Sheet sheet, float across, float out, float edge, float spread) {
    float v = saturate(out / max(edge, 1e-6f)), posts = sheet.isFan ? float(ribCount - 1) : 3, x = across * posts, width = spread / posts;
    int k = int(floor(x));
    float f = x - k, a = chanceOf(sheet, k, 7).x - 0.5f;
    float belly = 0.35f * width * a * sin(M_PI_F * f) * v * (1 - 0.35f * sheet.state.tension);
    float4 h = fractions(sheet.record.seed) * 2 * M_PI_F;
    float phase = x + 0.35f * sin(1.1f * x + h.x), surplus = sqrt(0.618f * saturate(sheet.state.ruffle) + 0.12f);
    // Long waves, here higher and there lower, and on their backs some that are shorter.
    float swell = 0.75f + 0.45f * sin(0.9f * x + h.z);
    float ruffle = 1.25f * swell * v * v * v * sin(M_PI_F * 0.78f * phase + h.y) + 0.20f * pow(v, 6.0f) * sin(M_PI_F * 2.1f * phase + h.z);
    float bow = sheet.isFan ? 0 : 0.10f * spread * sin(M_PI_F * across) * (h.w > M_PI_F ? 1 : -1) * smoothstep(0.0f, 1.0f, v) * (1 - 0.4f * sheet.state.tension);
    return clamp(belly + min(width, 2 * sheet.state.size) * surplus * ruffle + bow, -1.5f * sheet.state.size, 1.5f * sheet.state.size);
}

/// Tissue as it hangs, folds and all.
struct SheetPoint {
    float3 place;
    RestPoint rest;
    float fold, spread;
};

SheetPoint hung(RestPoint rest, Sheet sheet, float across, float out, float edge) {
    SheetPoint p;
    p.rest = rest;
    p.spread = length(p.rest.across);
    p.fold = foldAt(sheet, across, out, edge, p.spread);
    // As a crest of energy passes in the limb the folds fill a little, and ease back. What holds the sheet does not move.
    float v = saturate(out / max(edge, 1e-6f));
    p.fold += sheet.posts->fill * (0.14f * p.fold + 0.05f * sheet.state.size * sin(M_PI_F * across) * v * (2 - v));
    p.fold *= smoothstep(0.0f, 2.5f, p.rest.skin);
    p.place = p.rest.place + p.fold * p.rest.normal;
    return p;
}

SheetPoint sheetPoint(Limbs limbs, Sheet sheet, float across, float out, float edge) { return hung(restAt(limbs, sheet, across, out), sheet, across, out, edge); }

/// The light in the sheet: it comes out of the limb, and gathers where tissue is made.
float sheetHeat(Limbs limbs, Sheet sheet, RestPoint rest, float out, const device LimbFlow *flows, constant LookUniforms &look) {
    uint index = rest.isB ? sheet.record.limbB : sheet.record.limbA;
    const device LimbRecord &limb = limbs.records[index];
    Flow flow = flowAt(flows[index], rest.arc);
    constant FrameUniforms &frame = limbs.frame;
    float reach = 2.5f * sheet.record.gauge;
    float crest = onBothWays(crestAt, flows[index], rest.arc, max(out, 0.0f)) * flow.power * exp(-out / (3 * reach));
    LimbLife life = lifeOf(limb, limbs.frame);
    return look.glow * look.pulseGlow * crest * (0.4f + 0.6f * life.vigor);
}

/// Where the light in a web stands between the colours of living light: it goes over from that of the one limb to that of the other.
float webHue(Sheet sheet, float across, float out, const device LimbFlow *flows, constant LookUniforms &look) {
    LimbFlow a = flows[sheet.record.limbA], b = flows[sheet.record.limbB];
    float onA = sheet.record.startA + out, onB = sheet.record.startB + out;
    return mix(hueAt(a, onA, flowAt(a, onA).path, look), hueAt(b, onB, flowAt(b, onB).path, look), smoothstep(0.0f, 1.0f, across));
}

/// The same for any sheet. In a fan it goes on outward from the limb.
float sheetHue(Sheet sheet, RestPoint rest, float across, float out, const device LimbFlow *flows, constant LookUniforms &look) {
    if (!sheet.isFan) return webHue(sheet, across, out, flows, look);
    LimbFlow limb = flows[sheet.record.limbA];
    return hueAt(limb, rest.arc, flowAt(limb, rest.arc).path + 3 * max(out, 0.0f), look);
}

// MARK: Work before drawing

struct SheetGrid {
    /// Intervals across and outward.
    uint columns, rows;
};

struct SheetItem {
    uint sheet;
};

/// First the distances between posts, for every sheet.
kernel void sheetPosts(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                       const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                       const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                       const device SheetItem *items [[buffer(5)]], const device SheetRecord *sheets [[buffer(7)]],
                       constant LookUniforms &look [[buffer(10)]], const device LimbFlow *flows [[buffer(11)]], device SheetPosts *posts [[buffer(12)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    uint index = items[id].sheet;
    Sheet sheet = sheetAt(sheets[index], frame);
    Limb limb = limbAt(limbs, sheet.record.limbA);
    float middle = sheet.record.startA + 0.5f * sheet.record.length;
    // Folds breathe with the limb.
    posts[index].fill = look.breath * saturate(onBothWays(breathAt, flows[sheet.record.limbA], middle, 0) * flowAt(flows[sheet.record.limbA], middle).power);
    if (!sheet.isFan) {
        posts[index].widths[0] = length(webRest(limbs, limb, limbAt(limbs, sheet.record.limbB), sheet, 0.5f, sheet.length).across);
        return;
    }
    float3 last = 0;
    for (int k = 0; k < ribCount; k++) {
        float u = float(k) / (ribCount - 1);
        FanLine line = fanLine(sheet, u);
        float3 end = fanWay(fanBase(limbs, limb, sheet.record.azimuth, fanArc(sheet, u)), line.course, line.reach);
        if (k > 0) posts[index].widths[k - 1] = distance(end, last);
        last = end;
    }
}

/// Then the margin, and what a column has in common.
kernel void sheetEdges(uint2 id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                       const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                       const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                       const device SheetItem *items [[buffer(5)]], constant SheetGrid &grid [[buffer(6)]],
                       const device SheetRecord *sheets [[buffer(7)]], device SheetColumn *columns [[buffer(8)]],
                       constant LookUniforms &look [[buffer(10)]], const device SheetPosts *posts [[buffer(12)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    uint index = items[id.y].sheet;
    Sheet sheet = sheetAt(sheets[index], frame, posts + index);
    float t = float(id.x) / grid.columns;
    // Those of a web lie closer toward the limbs, where its margin turns into their direction.
    device SheetColumn &column = columns[id.y * (grid.columns + 1) + id.x];
    column.edge = edgeAt(limbs, sheet, sheet.isFan ? t : 0.5f - 0.5f * cos(M_PI_F * t), look);
    if (!sheet.isFan) return;
    float other = t < 0.5f ? t + columnStep : t - columnStep;
    Limb limb = limbAt(limbs, sheet.record.limbA);
    FanBase here = fanBase(limbs, limb, sheet.record.azimuth, fanArc(sheet, t)), there = fanBase(limbs, limb, sheet.record.azimuth, fanArc(sheet, other));
    (column.place = here.place, column.along = here.along, column.outside = here.outside);
    (column.nextPlace = there.place, column.nextAlong = there.along, column.nextOutside = there.outside);
    (column.course = fanLine(sheet, t).course, column.nextCourse = fanLine(sheet, other).course);
    (column.radius = here.radius, column.whole = here.whole, column.arc = here.arc);
}

kernel void sheetPlaces(uint3 id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]],
                        const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                        const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                        const device SheetItem *items [[buffer(5)]], constant SheetGrid &grid [[buffer(6)]],
                        const device SheetRecord *sheets [[buffer(7)]], const device SheetColumn *columns [[buffer(8)]],
                        device SheetVertex *vertices [[buffer(9)]], constant LookUniforms &look [[buffer(10)]],
                        const device LimbFlow *flows [[buffer(11)]], const device SheetPosts *posts [[buffer(12)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    Sheet sheet = sheetAt(sheets[items[id.z].sheet], frame, posts + items[id.z].sheet);
    float t = float(id.x) / grid.columns, across = sheet.isFan ? t : 0.5f - 0.5f * cos(M_PI_F * t);
    const device SheetColumn &column = columns[id.z * (grid.columns + 1) + id.x];
    float edge = column.edge, out = edge * float(id.y) / grid.rows;
    RestPoint rest;
    if (sheet.isFan) {
        float3 along = column.along, outside = column.outside, nextAlong = column.nextAlong, nextOutside = column.nextOutside;
        FanBase here = { column.place, along, outside, cross(along, outside), column.radius, column.whole, column.arc };
        FanBase there = { column.nextPlace, nextAlong, nextOutside, cross(nextAlong, nextOutside), column.radius, column.whole, column.arc };
        rest = fanRest(here, there, { column.course, 0 }, { column.nextCourse, 0 }, sheet, across, out);
    } else {
        rest = restAt(limbs, sheet, across, out);
    }
    SheetPoint point = hung(rest, sheet, across, out, edge);
    device SheetVertex &v = vertices[(id.z * (grid.rows + 1) + id.y) * (grid.columns + 1) + id.x];
    v.place = point.place;
    v.normal = point.rest.normal;
    v.rest = point.rest.place + (frame.eyeCell.xyz - sheet.record.anchor.xyz) + frame.eyeOffset.xyz;
    v.across = across;
    v.out = out;
    v.edge = edge;
    v.spread = point.spread;
    v.skin = point.rest.skin;
    v.heat = sheetHeat(limbs, sheet, point.rest, out, flows, look);
    v.along = point.rest.arc;
    v.hue = sheetHue(sheet, point.rest, across, out, flows, look);
}

/// Then normals, from where the neighbours have come to lie.
kernel void sheetNormals(uint3 id [[thread_position_in_grid]], constant SheetGrid &grid [[buffer(6)]], device SheetVertex *vertices [[buffer(9)]]) {
    device SheetVertex *mine = vertices + id.z * (grid.rows + 1) * (grid.columns + 1);
    uint wide = grid.columns + 1, left = id.x > 0 ? id.x - 1 : 0, right = min(id.x + 1, grid.columns), low = id.y > 0 ? id.y - 1 : 0, high = min(id.y + 1, grid.rows);
    uint here = id.y * wide + id.x;
    // On the first row of a fan's end all lies on one line; there the next one tells.
    uint row = max(id.y, 1u);
    float3 across = float3(mine[row * wide + right].place) - float3(mine[row * wide + left].place);
    float3 outward = float3(mine[high * wide + id.x].place) - float3(mine[low * wide + id.x].place);
    float3 rest = float3(mine[here].normal);
    mine[here].normal = unit(cross(across, outward), rest);
}

// MARK: The sheet itself

struct SheetFragment {
    float4 position [[position, invariant]];
    float3 place, normal, rest;
    float across, out, edge, spread, skin, heat, hue;
    uint sheet [[flat]];
};

vertex SheetFragment sheetVertex(uint index [[vertex_id]], uint instance [[instance_id]], constant FrameUniforms &frame [[buffer(0)]],
                                 const device SheetItem *items [[buffer(5)]], constant SheetGrid &grid [[buffer(6)]],
                                 const device SheetVertex *vertices [[buffer(9)]], constant float4 &shift [[buffer(12)]]) {
    const device SheetVertex &v = vertices[instance * (grid.rows + 1) * (grid.columns + 1) + index];
    SheetFragment out;
    // The places are relative to the eye of the picture. A lamp has another.
    out.place = v.place + shift.xyz;
    out.position = frame.clipFromEye * float4(out.place, 1);
    out.normal = v.normal;
    out.rest = v.rest;
    out.across = v.across;
    out.out = v.out;
    out.edge = v.edge;
    out.spread = v.spread;
    out.skin = v.skin;
    out.heat = v.heat;
    out.hue = v.hue;
    out.sheet = items[instance].sheet;
    return out;
}

/// How brightly the margin glows: most while it grows, and less as long as it lives.
float rimHeat(Sheet sheet, constant LookUniforms &look) {
    float sound = saturate(1.2f * sheet.state.vitality) * (1 - 0.7f * sheet.state.tear);
    return look.glow * look.rimGlow * sound * mix(0.4f, 1.0f, sheet.state.growing);
}

/// The matter of a sheet: like that of its limbs, but thinner.
Tissue sheetTissue(Sheet sheet, constant FrameUniforms &frame, constant LookUniforms &look) {
    float age = max(ticksSince(frame, sheet.record.bornTick), 0.0f) * frame.timeStep;
    float mature = 1 - exp(-age / look.matureAge), old = look.aging * (1 - exp(-age / look.oldAge)), fading = 1 - smoothstep(0.0f, 0.5f, sheet.state.vitality);
    Tissue tissue;
    tissue.albedo = mix(mix(look.pearl.rgb, look.ivory.rgb, mature), look.champagne.rgb, old);
    tissue.albedo = mix(tissue.albedo, look.champagne.rgb * 0.45f, 0.6f * fading);
    tissue.emission = 0;
    // Thin tissue lets through much of the light that falls on it.
    tissue.albedo *= look.thin.rgb;
    tissue.openness = 1;
    tissue.translucency = 1.3f;
    tissue.sheen = look.sheen * mix(2.0f, 1.0f, mature);
    tissue.freshness = 1 - mature - old;
    tissue.moisture = 0.85f * look.wetLayer;
    tissue.stray = 0;
    return tissue;
}

/// Tissue as it looks at a pixel of the whole picture, in the light and through the air. `isThin` for that of sheets.
float4 litTissue(Tissue tissue, float3 place, float3 normal, float3 smooth, float2 pixel, bool isThin, constant FrameUniforms &frame, constant LookUniforms &look,
                 constant ShadowUniforms &shadows, depth2d<float> fineShadow, depth2d<float> wideShadow, texture2d<float> occlusion) {
    float ambient = hasOcclusion ? occlusionAt(pixel, dot(place, frame.forward.xyz), occlusion).x : 1;
    KeyLight key = { 1, 1e6f };
    if (hasShadows) key = keyLight(place, smooth, pixel, frame, shadows, fineShadow, wideShadow, shadowTaps);
    float3 color = lightTissue(tissue, place, normal, smooth, key, ambient, frame, look);
    return float4(sound(throughAir(isThin ? mellowed(color, look) : color, tissue.emission, airTo(place, frame, look))), 1);
}

/// What the tissue of a sheet is like at one place.
struct Film {
    /// How much of the pixel firm tissue covers, and how much is left open altogether.
    float firm, open;
    /// How far firm tissue stands out there, in units of the world.
    float height;
    /// Fibres in the film, and slow clouds in how dense it is.
    float fibres, cloud;
    /// Nearness of a cord, where film thickens.
    float wall;
    /// Near the margin 1, and further in 0.
    float margin;
    /// How fine the lace is for the eye: 1 where its cells are lost in a pixel.
    float lost;
};

constexpr sampler tissueSampler(coord::normalized, filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));

/// Fibres that run outward with the ribs, or across a web from limb to limb. Where the sheet widens they part.
float fibresAt(Sheet sheet, float across, float out, float spread, texture2d<float> tangle) {
    float gauge = sheet.record.gauge;
    float2 offset = fractions(sheet.record.seed).xy;
    if (!sheet.isFan) {
        float2 spot = float2(out, across * spread) / (3.2f * gauge);
        spot.x += 0.35f * (across - 0.5f) * (across - 0.5f) * spread / gauge;
        return 0.7f * tangle.sample(tissueSampler, spot * 0.5f + offset).r + 0.5f * tangle.sample(tissueSampler, spot * 2.3f + offset.yx).r;
    }
    // Twice as many for each doubling of the width, which follows from the place alone.
    float level = log2(max(spread / gauge, 0.25f)), whole = floor(level), t = smoothstep(0.2f, 0.8f, level - whole), sum = 0;
    for (int i = 0; i < 2; i++) {
        float2 spot = float2(across * exp2(whole + i) * 0.45f, 0.30f * out / gauge) + offset;
        float found = 0.7f * tangle.sample(tissueSampler, spot * 0.5f).r + 0.5f * tangle.sample(tissueSampler, float2(1.9f, 2.3f) * spot + 0.37f).r;
        sum += (i == 0 ? 1 - t : t) * found;
    }
    return sum;
}

/// How much finer each level of the lace is than the last: the golden ratio to the third power.
constant float laceStep = 4.236068f;

/// `lace` holds how far a place is from the wall between two cells, and a number for each cell.
Film filmAt(Sheet sheet, SheetFragment in, constant LookUniforms &look, texture3d<float> lace, texture2d<float> tangle) {
    float gauge = sheet.record.gauge, cell = look.laceCell * gauge;
    Film film;
    float back = in.edge - in.out, band = look.laceWidth * min(in.edge, 5 * gauge);
    float inward = back / max(band, 1e-6f);
    film.margin = 1 - smoothstep(0.0f, 1.0f, inward);
    // The texture has eight cells on a side.
    float3 spot = in.rest / (8 * cell);
    spot += 0.035f * sin(spot.yzx * 9 + 2) + fractions(sheet.record.seed).xyz;
    float print = max(length(dfdx(in.rest)), length(dfdy(in.rest))) / cell;
    float2 found = lace.sample(tissueSampler, spot).rg;
    float wall = found.x, chance = found.y;
    film.lost = smoothstep(0.35f, 0.9f, print);

    // Openings: toward the margin, in worn tissue everywhere, and wide where it is torn.
    float worn = sheet.state.perforation * look.laceWear, v = saturate(in.out / max(in.edge, 1e-6f));
    film.cloud = lace.sample(tissueSampler, spot * 0.37f + 0.2f, level(2.5f)).g;
    // How far the tissue has drawn together into cords. This has no steps, so the cords have none.
    // It spreads from the margin inward, in tongues, so that all cords hang together.
    float open = 1 - smoothstep(0.1f, 1.25f, inward - 3.0f * (film.cloud - 0.45f) - 5 * worn * worn * (0.5f + v) - 6 * sheet.state.tear * smoothstep(0.35f, 0.6f, film.cloud));
    open = saturate(open) * smoothstep(0.3f, 1.6f, in.skin);
    // Half the thickness of a wall, as a share of a cell: stout toward the margin, and in some regions fine as a thread.
    float thick = (0.065f + 0.055f * film.margin * film.margin) * mix(0.55f, 1.45f, smoothstep(0.32f, 0.60f, film.cloud)), firm = thick * smoothstep(0.05f, 0.9f, open);
    // Between them each cell opens by itself, from its middle.
    // Many keep a collar of film for good, some a wide one, so that round windows lie beside angular ones.
    float hole = mix(0.7f, 1.3f * thick + 0.30f * smoothstep(0.35f, 1.0f, fract(5.3f * chance)), smoothstep(0.45f, 0.85f, open + 0.6f * (chance - 0.5f)));
    film.wall = open * (1 - smoothstep(0.0f, 2.6f * thick, wall));
    float soft = max(0.7f * print, 0.02f);
    film.open = open > 0.02f ? smoothstep(hole - soft, hole + soft, wall) : 0;
    film.firm = firm > 0 ? 1 - smoothstep(firm - soft, firm + soft, wall) : 0;
    float r = saturate(1 - wall / max(firm, 1e-4f));
    film.height = cell * firm * sqrt(r * (2 - r));

    // The same again, smaller by the third power of the golden ratio, and once more: walls send finer cords
    // into some of the cells, and those into theirs. Each level is there only as far as a pixel can show it.
    float room = film.open, size = cell, share = 0.62f, lines = print, veins = 0.40f * (1 - smoothstep(0.0f, 0.10f, wall)) * (1 - film.lost);
    for (int i = 0; i < 2; i++) {
        spot = spot.yzx * laceStep + float3(0.31f, 0.67f, 0.13f);
        lines *= laceStep;
        size /= laceStep;
        float shown = 1 - smoothstep(0.35f, 0.8f, lines);
        if (shown <= 0) {
            // Too fine to be seen one by one, they still veil the opening.
            film.open -= room * share * 0.22f * smoothstep(0.35f, 1.0f, chance);
            break;
        }
        float2 next = lace.sample(tissueSampler, spot, level(log2(max(lines * 16, 1.0f)))).rg;
        // They grow from the walls into a cell, some farther than others, and leave many cells free.
        float reach = share * 2.4f * smoothstep(0.35f, 1.0f, chance) + 1e-3f, held = 1 - smoothstep(0.5f * reach, reach, wall / 0.42f);
        float girth = 0.075f * held * smoothstep(0.1f, 0.6f, open), blur = max(0.7f * lines, 0.03f);
        float line = girth > 0.004f ? (1 - smoothstep(girth - blur, girth + blur, next.x)) * shown * smoothstep(0.0f, 0.03f, girth) : 0;
        float bend = saturate(1 - next.x / max(girth, 1e-4f));
        film.height = max(film.height, size * girth * sqrt(bend * (2 - bend)) * shown);
        film.firm = max(film.firm, line * room);
        film.open = min(film.open, room * (1 - max(line, (1 - shown) * share * 0.22f * held)));
        veins = max(veins, (0.26f - 0.08f * i) * (1 - smoothstep(0.0f, 0.12f, next.x)) * shown);
        room = film.open;
        wall = next.x;
        chance = next.y;
        share *= 0.62f;
    }
    // In plain film the same net is laid out as faint veins, denser here and there.
    film.wall = max(film.wall, veins * smoothstep(0.30f, 0.62f, film.cloud + 0.25f * film.margin));

    film.fibres = fibresAt(sheet, in.across, in.out, in.spread, tangle);
    return film;
}

/// How film hangs between the ribs that carry it: in long soft pleats, which run outward with these and deepen on the way.
struct Drape {
    /// Nearness of a rib, where film is thick, 0 to 1.
    float held;
    /// How high a pleat stands there, -1 to 1, and how steeply it rises across the sheet.
    float high, slope;
};

Drape drapeAt(Sheet sheet, float across, float out, float edge, float spread) {
    float v = saturate(out / max(edge, 1e-6f)), gauge = sheet.record.gauge;
    float4 h = 2 * M_PI_F * fractions(scatter(sheet.record.seed, 16));
    Drape drape = { 0, 0, 0 };
    float x = across * (ribCount - 1);
    if (sheet.isFan) {
        // How far a rib that ends here sways aside on its way is nearly the same for its neighbours.
        x += (across - ribAcross(sheet, across, out, edge)) * (ribCount - 1);
        float off = abs(x - rint(x)) * spread / ((ribCount - 1) * gauge);
        drape.held = exp(-3.2f * off) * smoothstep(0.0f, 0.12f, v);
    }
    // Two waves out of step, so that no two pleats are alike, and some places are nearly smooth.
    float a = 2 * M_PI_F * 0.809f * x + h.x + 1.1f * sin(1.7f * v + h.y), b = 2 * M_PI_F * 1.309f * x + h.z - 1.4f * v;
    float deep = smoothstep(0.0f, 0.7f, v) * (0.55f + 0.45f * sin(0.8f * x + h.w));
    drape.high = deep * (0.62f * sin(a) + 0.38f * sin(b));
    drape.slope = deep * (0.62f * 0.62f * cos(a) + 0.38f * cos(b));
    return drape;
}

/// The same samples in every pass that asks.
uint samplesOf(float coverage, float2 pixel) { return samplesCovered(coverage, pixel); }

fragment FineMask sheetDepthFragment(SheetFragment in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                                     const device SheetRecord *sheets [[buffer(7)]], texture3d<float> lace [[texture(4)]], texture2d<float> tangle [[texture(5)]]) {
    Sheet sheet = sheetAt(sheets[in.sheet], frame);
    Film film = filmAt(sheet, in, look, lace, tangle);
    return { samplesOf(film.firm * (1 - film.lost) * smoothstep(0.0f, 0.4f, sheet.shown), in.position.xy + frame.corner) };
}

/// What the lamp sees of a sheet: firm tissue, and of the film a part of its texels, which soft shadows blend.
fragment void sheetShadowFragment(SheetFragment in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                                  const device SheetRecord *sheets [[buffer(7)]], texture3d<float> lace [[texture(4)]], texture2d<float> tangle [[texture(5)]]) {
    Sheet sheet = sheetAt(sheets[in.sheet], frame);
    Film film = filmAt(sheet, in, look, lace, tangle);
    uint2 spot = uint2(in.position.xy) & 3;
    float dither = (float(((spot.x ^ spot.y) & 1) * 8 + (spot.y & 1) * 4 + (((spot.x ^ spot.y) >> 1) & 1) * 2 + ((spot.y >> 1) & 1)) + 0.5f) / 16;
    float cover = max(film.firm * 0.9f, (1 - film.open) * look.filmShadow) * sheet.shown;
    if (cover < dither) discard_fragment();
}

/// Bends a normal by how a height above the surface changes from pixel to pixel.
float3 embossed(float3 normal, float3 place, float height) {
    float3 dx = dfdx(place), dy = dfdy(place), a = cross(dy, normal), b = cross(normal, dx);
    float size = dot(dx, a);
    float3 slope = (size < 0 ? -1.0f : 1.0f) * (dfdx(height) * a + dfdy(height) * b);
    return normalize(max(abs(size), 1e-12f) * normal - slope);
}

float3 facing(float3 normal, float3 view) { return dot(normal, view) < 0 ? -normal : normal; }

fragment float4 sheetFirmFragment(SheetFragment in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                                  constant ShadowUniforms &shadows [[buffer(3)]], const device SheetRecord *sheets [[buffer(7)]],
                                  depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]],
                                  texture2d<float> occlusion [[texture(2)]], texture3d<float> lace [[texture(4)]], texture2d<float> tangle [[texture(5)]]) {
    Sheet sheet = sheetAt(sheets[in.sheet], frame);
    Film film = filmAt(sheet, in, look, lace, tangle);
    float3 view = -normalize(in.place), smooth = facing(unit(in.normal, view), view), normal = facing(embossed(smooth, in.place, film.height), view);
    Tissue tissue = sheetTissue(sheet, frame, look);
    tissue.albedo *= 0.86f + 0.28f * saturate(film.fibres);
    float amber = (0.12f + film.margin * film.margin) * rimHeat(sheet, look) * 0.5f + in.heat;
    tissue.emission = emberColor(amber, in.hue, look) * 0.6f;
    // What glows inside looks amber also in the light.
    tissue.albedo = mix(tissue.albedo, look.gold.rgb, 0.75f * saturate(0.8f * amber));
    return litTissue(tissue, in.place, normal, smooth, in.position.xy + frame.corner, true, frame, look, shadows, fineShadow, wideShadow, occlusion);
}

// The film of a sheet is not one skin but several leaves with room between them, each with veins and windows of its own. One looks through all
// of them at once, and as the eye moves aside they pass by each other, the more the farther they lie apart.

/// Light that comes from a leaf, and what share of the light from behind it keeps back, by colour.
struct Veil {
    float3 light, kept;
};

/// `near` seen before `far`.
Veil over(Veil near, Veil far) { return { near.light + (1 - near.kept) * far.light, 1 - (1 - near.kept) * (1 - far.kept) }; }

/// From a place on a sheet to where the same line of sight meets a leaf that lies `height` above it, on the side to which `normal` points.
/// `forward` is that line. Where one looks along the sheet it would be endlessly far, there it stays within three times the height.
float3 toLeaf(float3 forward, float3 normal, float height) {
    float steep = dot(forward, normal);
    return forward * (height / (steep < 0 ? min(steep, -0.33f) : max(steep, 0.33f)));
}

/// Whether a leaf that lies `way` from the sheet is met before it.
bool isBefore(float3 way, float3 forward) { return dot(way, forward) < 0; }

/// What one leaf is like at a place.
struct Leaf {
    /// Of its windows, and how near a vein is, both from 0 to 1.
    float open, vein, cloud;
};

/// `size` is how much larger its cells are than those of the lace.
Leaf leafAt(Sheet sheet, float3 rest, float size, uint use, float worn, constant LookUniforms &look, texture3d<float> lace) {
    float cell = look.laceCell * sheet.record.gauge * size;
    float3 spot = rest / (8 * cell);
    spot += 0.05f * sin(spot.yzx * 7 + 1) + fractions(scatter(sheet.record.seed, use)).xyz;
    float print = max(length(dfdx(rest)), length(dfdy(rest))) / cell, soft = max(0.7f * print, 0.025f), lost = smoothstep(0.35f, 0.9f, print);
    float2 found = lace.sample(tissueSampler, spot).rg;
    float fine = lace.sample(tissueSampler, spot.zxy * laceStep + 0.41f).r, fineLost = smoothstep(0.35f, 0.9f, laceStep * print);
    Leaf leaf;
    leaf.cloud = lace.sample(tissueSampler, spot * 0.37f + 0.6f, level(2.5f)).g;
    // Whole regions have none, and in the others some cells are wide open and some only in their middle.
    float broken = smoothstep(0.38f, 0.54f, leaf.cloud + 0.12f * worn), hole = mix(0.75f, 0.13f + 0.24f * fract(5.3f * found.y), broken);
    leaf.open = mix(smoothstep(hole - soft, hole + soft, found.x), 0.35f * broken, lost);
    float stout = 0.05f + 0.09f * leaf.cloud;
    leaf.vein = max(mix(1 - smoothstep(0.3f * stout, stout + soft, found.x), 0.25f, lost), 0.30f * mix(1 - smoothstep(0.02f, 0.10f + laceStep * soft, fine), 0.25f, fineLost));
    return leaf;
}

struct FilmColor {
    /// Light that comes from the film, and what share of the light from behind it keeps back, by colour.
    float4 light [[color(0), index(0)]];
    float4 kept [[color(0), index(1)]];
};

/// The film itself. It lets through what is behind it, so the farthest sheet is drawn first. Within a sheet that
/// folds over itself the order is that of its grid; as thin as it is, that makes little difference.
fragment FilmColor sheetFilmFragment(SheetFragment in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                                     constant ShadowUniforms &shadows [[buffer(3)]], const device SheetRecord *sheets [[buffer(7)]],
                                     depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]],
                                     depth2d<float> scene [[texture(3)]], texture3d<float> lace [[texture(4)]], texture2d<float> tangle [[texture(5)]]) {
    Sheet sheet = sheetAt(sheets[in.sheet], frame);
    Film film = filmAt(sheet, in, look, lace, tangle);
    float distance = dot(in.place, frame.forward.xyz), blur = abs(blurAt(distance, frame));
    float detail = 1 - smoothstep(1.5f, 5.0f, blur);
    float3 view = -normalize(in.place), normal = facing(unit(in.normal, view), view);
    Drape drape = drapeAt(sheet, in.across, in.out, in.edge, in.spread);
    float3 flat = normal, rising = in.spread * gradientOf(dfdx(in.across), dfdy(in.across), dfdx(in.place), dfdy(in.place), normal, float3(0));
    normal = facing(normalize(normal - look.drape * drape.slope * rising / max(length(rising), 1.0f)), view);
    float slant = max(abs(dot(flat, view)), 0.18f);
    float fibres = mix(0.35f, film.fibres, detail);

    // The thicker and the more aslant, the less gets through.
    float body = look.filmDensity * (0.55f + 0.9f * film.cloud) * (0.6f + 8 * sheet.state.thickness / max(sheet.state.size, 1e-6f));
    // Pleats that turn away are seen through more of it.
    body *= mix(1.0f, 0.8f, min(look.drape, 1.0f)) * exp2(2.8f * look.drape * drape.high);
    // Next to the limb it is as dense as that, and thins out from there.
    float root = 1 - smoothstep(-0.1f, look.rootReach, in.skin);
    body += look.fibreDensity * (1 + 2 * root) * fibres + 0.9f * root * root * root + 0.8f * film.wall + 0.45f * drape.held;
    // It clings to what it meets.
    float2 pixel = in.position.xy;
    float behind = near / max(scene.read(uint2(pixel)), 1e-12f) - distance;
    float touch = behind > 0 ? 1 - smoothstep(0.0f, 0.30f * sheet.record.gauge, behind) : 0;
    body += 0.8f * touch * touch * (0.3f + 0.7f * fibres);
    float cover = 1 - exp(-body / slant);
    // Where walls are too fine to be drawn one by one, they are here.
    cover = mix(cover, 0.85f, film.firm * film.lost);
    cover *= (1 - film.open) * sheet.shown;
    // Where at a single point nothing can be reckoned there is no film. One bad pixel would darken half the picture, as light spreads in the lens.
    if (isUnsound(cover)) cover = 0;
    // At the margin, on the limb, and where one looks along the sheet all leaves are one.
    float apart = look.leafDepth * look.laceCell * sheet.record.gauge * (1 - film.margin) * smoothstep(0.2f, 1.5f, in.skin);
    float leaves = min(look.leafDepth, 1.0f) * (1 - film.margin) * smoothstep(0.2f, 1.5f, in.skin) * smoothstep(0.08f, 0.40f, abs(dot(flat, view))) * sheet.shown;
    if (isUnsound(leaves)) leaves = 0;
    if (cover < 0.002f && leaves < 0.002f) discard_fragment();

    KeyLight key = { 1, 1e6f };
    // Film is smooth and pale, and shows every trace of how a shadow was sampled, slightly out of focus as well.
    if (hasShadows) key = keyLight(in.place, dot(normal, frame.light.xyz) < 0 ? -normal : normal, pixel + frame.corner, frame, shadows, fineShadow, wideShadow, max(shadowTaps, min(2 * shadowTaps, 16)), 5.0f);
    float toward = dot(normal, frame.light.xyz), front = saturate(toward), through = saturate(-toward);
    float3 forward = view * -1;
    float ahead = pow(saturate(dot(forward, frame.light.xyz) * 0.5f + 0.5f), 3.0f);
    Tissue tissue = sheetTissue(sheet, frame, look);
    float3 around = mix(look.ambientLow.rgb, look.ambientHigh.rgb, 0.5f + 0.5f * normal.y) * underRoof(key, look);
    // Fibres are paler than the film that holds them.
    tissue.albedo *= 0.55f + 0.9f * fibres;
    float3 color = tissue.albedo * (look.key.rgb * key.share * (0.62f * front * front + 0.10f) + 1.6f * around);
    // Light from behind makes a lantern of it.
    float3 lantern = tissue.albedo * look.key.rgb * key.share * look.filmGlow * through * (0.45f + ahead);
    // What so thin a tissue scatters is a little cooler than the tissue.
    float3 cast = mix(look.cast.rgb, float3(1), saturate(film.wall + root));
    color *= cast;
    lantern *= cast;
    // Walls that are lost in a pixel are still as bright as firm tissue.
    color *= 1 + 1.6f * film.firm * film.lost;
    lantern *= 1 + 1.6f * film.firm * film.lost;
    // Pearl, as `interference` has it. Young film and thin margins have it, and most where one looks along it.
    float facingEye = abs(dot(normal, view)), edge = 1 - facingEye, grazing = edge * edge * (0.4f + 0.6f * edge);
    // In millionths of a metre, as in the wall of a bubble: this film is thinnest at its margin.
    float layer = mix(0.46f, 0.22f, smoothstep(0.2f, 1.0f, film.margin)) * (0.75f + 0.5f * film.cloud) * (0.92f + 0.16f * fibres);
    float3 pearl = interference(layer, facingEye);
    float young = 0.45f + 0.55f * tissue.freshness;
    color += look.pearl.rgb * mix(float3(dot(pearl, 0.333f)), pearl, look.iridescence) * look.filmPearl * (grazing + 0.10f * young + 0.12f * film.margin)
        * (0.35f * key.share * dot(look.key.rgb, 0.33f) + around.g);
    float3 between = normalize(frame.light.xyz + view);
    color += look.key.rgb * key.share * look.filmPearl * 0.35f * pow(abs(dot(normal, between)), 40.0f);
    // Warm light from the limb and from the margin.
    float warm = in.heat * exp(-max(in.skin, 0.0f) / 3) + rimHeat(sheet, look) * (0.42f * pow(film.margin, 3.0f) + 0.16f * film.margin + 0.02f + 0.05f * drape.held) * (0.3f + 1.4f * film.cloud);
    Air air = airTo(in.place, frame, look);
    float3 seen = sound(throughAir(mellowed(color, look), mellowed(lantern, look) + faintEmber(in.hue, look) * warm, air));
    Veil veil = { seen * cover, cover * mix(look.stain.rgb, float3(1), cover) };
    if (leaves >= 0.002f) {
        // They belong to the sides of the sheet, whichever of these one looks at.
        float3 own = unit(in.normal, view);
        float worn = saturate(sheet.state.perforation + sheet.state.tear);
        // In full light the sheet itself is bright already. The brighter it is, the less light the leaves add.
        float held = 1 / (1 + 5 * max(dot(seen, 0.333f) - 0.45f, 0.0f));
        // Where the lace stands open one is to see through it: only the veins of the others cross there.
        float shut = 1 - 0.85f * film.open;
        float3 glow = sound(throughAir(float3(0), faintEmber(in.hue, look) * (0.22f * rimHeat(sheet, look) + 1.5f * in.heat), air));
        for (int i = 0; i < 2; i++) {
            float height = apart * (i == 0 ? 1.0f : -1.618f);
            float3 way = toLeaf(view * -1, own, height);
            Leaf leaf = leafAt(sheet, in.rest + way, i == 0 ? 1.618f : 2.618f, 21 + uint(i), worn, look, lace);
            bool isNear = isBefore(way, view * -1);
            float dense = (look.filmDensity * (0.02f + 0.30f * leaf.cloud) + 2.2f * leaf.vein * mix(1.0f, leaf.vein, film.open)) * shut, part = leaves * (1 - leaf.open) * (1 - exp(-dense / slant));
            // The far one is hidden by cords, and by what the sheet lies against.
            if (!isNear) part *= (1 - film.firm * (1 - film.lost)) * (behind > 0 ? smoothstep(0.0f, 2 * length(way), behind) : 0);
            // Veins are paler than film. Of what reaches the far one most has passed through the others, and is warmer for it.
            float3 light = seen * (0.62f + 1.0f * leaf.vein) * (isNear ? 1.0f : 0.9f) * held;
            // Something of the light that is in the sheet collects between the leaves, and is seen on the inner side of the far one.
            if (!isNear) light += glow * (0.35f + 1.3f * leaf.vein) * leaf.cloud;
            Veil other = { light * part, part * mix(look.stain.rgb, float3(1), part) };
            veil = isNear ? over(other, veil) : over(veil, other);
        }
        cover = 1 - (1 - cover) * (1 - max(veil.kept.r, max(veil.kept.g, veil.kept.b)));
    }
    float3 kept = veil.kept;
    // Nor are there leaves where they cannot be reckoned.
    if (isUnsound(kept) || isUnsound(veil.light) || max(kept.r, max(kept.g, kept.b)) < 0.002f) discard_fragment();
    FilmColor out;
    out.light = float4(veil.light, 1);
    // It is as sharp as it is itself, whatever is behind.
    out.kept = float4(kept, saturate(2.5f * cover) * detail);
    return out;
}
