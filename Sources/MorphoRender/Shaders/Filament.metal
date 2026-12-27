// Strands: the ribs, rims and arcs that carry sheets, the threads that hang from their points, and the
// fine hairs at growing tips. Each is a line of places that a kernel works out for every frame, and a
// tube around it. Every one of them begins on a limb or a sheet, and its length and light follow theirs.

constant uint strandRib = 0, strandFork = 1, strandRim = 2, strandThread = 3, strandArc = 4, strandWebRim = 5, strandWebThread = 6, strandHair = 7, strandRoot = 9, strandCurl = 10;
constant int mostPoints = 64, mostKnots = 24;
/// The part of the curl at a tip that is a bud: the first of it.
constant float budPart = 0.375f;

struct StrandItem {
    uint owner, kind, index;
    float share;
};

struct StrandGrid {
    /// Intervals along a strand and around it, and at how many places the way of one on a sheet is worked out.
    /// Between these it runs in an even curve.
    uint points, sides, knots;
};

struct StrandPoint {
    packed_float3 place;
    float radius;
    packed_float3 forth;
    float along;
    packed_float3 side;
    float heat;
    /// `tone` is that of a rib among the others. For the curl at a tip, which has none, it is how far behind the tip of its limb it begins.
    float share, tone, cool, light, hue;
};

/// A place on a strand: where, how stout, and how brightly it glows inside.
struct StrandSpot {
    float3 place;
    float radius, heat, share;
    /// 1 where it is still a strand of the limb, and 0 out in the sheet.
    float root = 0;
    /// Where it is in a web, across and out. Of no meaning in a fan.
    float2 inWeb = 0;
};

/// A smooth curve through b and c, at `t` between them.
template <typename T> T curved(T a, T b, T c, T d, float t) {
    return b + 0.5f * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
}

/// Half the width of a strand on a limb as stout as this.
float strandGirth(float radius, constant LookUniforms &look) { return 0.6f * weaveLevel(max(radius, 1e-5f), look).width.x; }

/// The way of a rib, by the distance `d` from where it leaves the limb. Before that it runs along with the strands of the limb.
struct RibWay {
    FanBase base;
    float end, leave;
};

RibWay ribWay(Limbs limbs, Limb limb, Sheet sheet, uint k, constant LookUniforms &look) {
    float u = float(k) / (ribCount - 1);
    RibWay way;
    way.end = edgeAt(limbs, sheet, u, look);
    // Where it leaves the limb does not depend on how far it has come, or it would creep while it grows.
    way.base = fanBase(limbs, limb, sheet.record.azimuth, fanArc(sheet, ribAcross(sheet, u, 0, 1e9f)));
    float4 course = sheet.record.courses[k];
    way.leave = way.base.whole / max(sin(course.x) * cos(course.y), 0.35f);
    return way;
}

/// How far along the limb a rib keeps company with its strands.
float ribRun(Sheet sheet, RibWay way) {
    return sheet.record.kind == sheetEnd ? 0.7f * max(way.base.arc - sheet.record.startA, 0.0f) + 3.5f * way.base.whole + 0.8f * sheet.state.size : 2.2f * way.base.whole + 0.3f * sheet.state.size;
}

/// The radius it gives is a share of the full one. `aside` is the angle about the limb at which it comes, relative to the sheet, and `lift` how high above the skin it lies.
StrandSpot ribAt(Limbs limbs, Limb limb, Sheet sheet, RibWay way, uint k, float d, float aside, float lift) {
    float lean = sheet.record.courses[k].x;
    float arc = max(way.base.arc + way.leave * max(cos(lean), 0.0f) - 0.92f * (way.leave - d), 0.0f);
    FanBase there = fanBase(limbs, limb, sheet.record.azimuth, min(arc, limb.tip * limb.record.spacing));
    // It winds toward the sheet as it comes, and has got there before it ends, however short it is.
    float w = smoothstep(min(0.35f * way.leave, 0.1f * way.end), min(2.0f * way.leave, 0.75f * way.end), d), turned = aside * (1 - (sheet.record.kind == sheetEnd ? 0.15f : 0.8f) * smoothstep(-2 * way.leave, way.leave, d));
    float3 onSkin = there.place + (there.radius + lift) * (cos(turned) * there.outside + sin(turned) * there.across);
    SheetPoint point = sheetPoint(limbs, sheet, ribAcross(sheet, float(k) / (ribCount - 1), d, way.end), clamp(d, 0.0f, way.end), way.end);
    StrandSpot spot;
    spot.place = mix(onSkin, point.place, w);
    // From one side of the limb to the other it goes around, not through.
    float3 off = spot.place - there.place;
    off -= dot(off, there.along) * there.along;
    float high = length(off), wanted = there.radius + lift;
    if (high < wanted) spot.place += (wanted - high) * (1 - w * w * w * w) * (high > 1e-3f * wanted ? off / high : there.outside);
    // Where the limb itself comes out of another it is no strand of its skin yet.
    float begins = mix(limb.record.rootBefore.end, limb.record.root.end, progress(limbs.frame, limb.record.rootTick, limb.record.rootTicks)) * limb.record.spacing;
    // It becomes one as that withers away, and is one when the limb stands alone.
    LimbLife life = lifeOf(limb.record, limbs.frame);
    if (life.front > -witheringReach) begins *= smoothstep(0.45f, 0.95f, -life.front / max(mostRoom(life), 1e-3f));
    spot.radius = mix(smoothstep(begins, begins + 1.2f * there.whole, arc), 1.0f, w);
    spot.root = 1 - smoothstep(0.0f, 2.5f, d / way.leave);
    spot.share = 1;
    return spot;
}

/// A rib of a fan at the part `t` of its way, or a fork that leaves it for the middle between two, or one
/// of the strands of the limb that come together in it. `index` is the number of the rib, for these three to each.
/// `way` is that of the rib it belongs to, and `end` where a fork ends; neither changes along a strand.
uint ribOf(Sheet sheet, uint index, uint kind) {
    if (kind == strandFork) return index + (chanceOf(sheet, int(index), 11 + kind).x > 0.5f ? 1 : 0);
    return kind == strandRoot ? index / 3 : index;
}

StrandSpot ribSpot(Limbs limbs, Limb limb, Sheet sheet, RibWay way, float end, uint index, uint kind, float t, const device LimbFlow *flows, constant LookUniforms &look) {
    uint k = ribOf(sheet, index, kind);
    float size = sheet.state.size, girth = look.ribGirth * size, last = ribCount - 1;
    float4 h = chanceOf(sheet, int(index), 11 + kind);
    if (kind == strandFork) {
        float to = (float(index) + 0.5f) / last, begin = max(forkOf(sheet, int(index)).x, 2.1f * way.leave);
        float grown = smoothstep(0.0f, 1.0f, (end - begin) / (1.2f * sheet.record.gauge)), d = mix(min(begin, end), end, t);
        // It parts from the rib as a vein does, at a narrow angle, and takes most of its way to bend into its own.
        float y = smoothstep(0.0f, 1.0f, (d - begin) / max(0.85f * (end - begin), 1e-6f));
        StrandSpot spot = ribAt(limbs, limb, sheet, way, k, min(d, way.end), 0, 0);
        SheetPoint point = sheetPoint(limbs, sheet, ribAcross(sheet, to, d, end), d, end);
        spot.place = mix(spot.place, point.place, y);
        float v = saturate(d / max(end, 1e-6f));
        spot.radius *= girth * mix(0.55f, 0.2f, saturate((d - begin) / max(end - begin, 1e-6f))) * grown;
        spot.heat = rimHeat(sheet, look) * pow(v, 6.0f) * 0.35f + 0.6f * sheetHeat(limbs, sheet, point.rest, d, flows, look);
        return spot;
    }
    bool isRoot = kind == strandRoot;
    uint side = index % 3;
    float run = ribRun(sheet, way) * (isRoot ? 0.6f + 0.9f * h.x : 1), from = -run, to = isRoot ? min((2.0f + 1.5f * h.y) * way.leave, way.end) : way.end;
    float d = mix(from, to, t), v = saturate(d / max(way.end, 1e-6f));
    float strand = strandGirth(way.base.whole, look), rise = smoothstep(0.0f, 0.9f, (d + run) / run), aside;
    if (sheet.record.kind == sheetEnd) aside = isRoot ? 2.1f * (float(side) - 1) + 1.2f * (h.z - 0.5f) + 0.5f * float(k) : 2.39996f * float(k);
    else aside = isRoot ? (float(side) - 1 + 0.6f * (h.z - 0.5f)) * 0.75f : 0.5f * (h.z - 0.5f);
    // On the limb it is one strand among others. It gets its girth as they come together.
    float full = girth * (0.8f + 0.4f * h.y) * mix(1.0f, 0.3f, pow(v, 0.7f));
    float radius = isRoot ? mix(strand, 0.5f * full, smoothstep(0.0f, 1.0f, d / way.leave)) : mix(strand, full, smoothstep(-0.8f * way.leave, 1.5f * way.leave, d));
    radius = min(radius, 0.3f * way.end) * rise;
    StrandSpot spot = ribAt(limbs, limb, sheet, way, k, d, aside, radius * mix(-1.1f, 0.25f, rise));
    spot.radius *= radius;
    spot.heat = rimHeat(sheet, look) * pow(v, 6.0f) * 0.5f + sheetHeat(limbs, sheet, fanRest(limbs, limb, sheet, float(k) / last, max(d, 0.0f)), max(d, 0.0f), flows, look);
    return spot;
}

/// How stout the margin is. It swells where ribs end.
float rimGirth(Sheet sheet, float toPost, float chance, constant LookUniforms &look) {
    return look.rimGirth * sheet.state.size * (0.42f + 0.5f * exp(-5 * toPost) + 0.65f * chance * chance) * mix(0.7f, 1.0f, smoothstep(0.0f, 0.10f, toPost));
}

StrandSpot rimSpot(Limbs limbs, Sheet sheet, uint piece, float t, constant LookUniforms &look) {
    float across, toPost;
    if (sheet.isFan) {
        across = (float(piece) + t) / (ribCount - 1);
        toPost = min(min(t, 1 - t), 1.0f);
        toPost = isPost(sheet, int(piece) + (t > 0.5f ? 1 : 0)) ? toPost : 1;
    } else {
        across = 0.5f - 0.5f * cos(M_PI_F * (float(piece) + t) / webScallops);
        toPost = min(t, 1 - t);
    }
    float edge = edgeAt(limbs, sheet, across, look);
    SheetPoint point = sheetPoint(limbs, sheet, across, edge, edge);
    // Now stout, where walls of the lace have gone into it, now thin.
    float phase = float(sheet.record.seed & 255), chance = 0.5f + 0.27f * sin(29 * across + phase) + 0.23f * sin(71 * across + 2 * phase);
    StrandSpot spot;
    spot.place = point.place;
    spot.radius = min(rimGirth(sheet, toPost, chance, look), 0.3f * max(edge, 0.0f));
    spot.inWeb = float2(across, edge);
    spot.heat = rimHeat(sheet, look) * (0.25f + 0.6f * exp(-7 * toPost) + 0.7f * chance * (0.5f + 0.5f * sin(13 * across + 3 * phase)));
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
    float edge = edgeAt(limbs, sheet, across, look);
    SheetPoint point = sheetPoint(limbs, sheet, across, d, max(edge, d));
    StrandSpot spot;
    spot.place = point.place;
    float there = smoothstep(0.1f, 1.3f, (sheet.length - s) / arcStep(sheet));
    spot.radius = look.ribGirth * sheet.state.size * (0.55f + 0.35f * h.w) * mix(0.55f, 1.0f, x * x) * there * (1 - 0.9f * past);
    // Beyond the margin there is nothing left that it could lie in.
    spot.radius *= smoothstep(-0.05f, 0.25f, (edge - d) / sheet.record.gauge + 1.2f * past * sheet.state.size / sheet.record.gauge);
    // It sinks into the skin.
    if (past > 0) {
        Limb limb = limbAt(limbs, point.rest.isB ? sheet.record.limbB : sheet.record.limbA);
        Station here = station(limbs, limb, point.rest.arc / limb.record.spacing);
        float3 out = unit(spot.place - here.place, point.rest.normal);
        spot.place = here.place + out * (here.radius + spot.radius * (0.3f - past));
    }
    spot.heat = sheetHeat(limbs, sheet, point.rest, d, flows, look);
    spot.inWeb = float2(across, d);
    spot.share = 1;
    return spot;
}

/// Where a thread leaves the margin.
struct ThreadRoot {
    float3 place, forth, aside;
    float across, edge;
};

ThreadRoot threadRoot(Limbs limbs, Sheet sheet, uint index, constant LookUniforms &look) {
    ThreadRoot root;
    // The posts of a web are those between its scallops.
    root.across = sheet.isFan ? float(index) / (ribCount - 1) : 0.5f - 0.5f * cos(M_PI_F * float(index + 1) / webScallops);
    float edge = root.edge = edgeAt(limbs, sheet, root.across, look), step = 0.15f * sheet.record.gauge;
    SheetPoint end = sheetPoint(limbs, sheet, root.across, edge, edge), before = sheetPoint(limbs, sheet, root.across, max(edge - step, 0.0f), edge);
    root.place = end.place;
    root.forth = unit(end.place - before.place, end.rest.outward);
    root.aside = end.rest.normal;
    return root;
}

float3 turnedBy(float3 v, float3 axis, float angle) {
    return v * cos(angle) + cross(axis, v) * sin(angle) + axis * dot(axis, v) * (1 - cos(angle));
}

/// How far a strand that ends in a curl goes in a step at `t`, as a multiple of its even share, and how much of the whole turn of the curl
/// falls on it, if that begins at `from`. Steps grow shorter toward the end and turn alike, so it winds ever closer, as a fern does.
float2 curling(float t, float from) {
    float coil = smoothstep(from, from + 0.3f, t);
    return { mix(1.0f, 0.12f, smoothstep(from, 1.0f, t)) / (1 - 0.44f * (1 - from)), coil / (0.85f - from) };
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
    float radii[mostPoints + 1], heats[mostPoints + 1], cools[mostPoints + 1], hues[mostPoints + 1];
    float share = item.share, light = 1, tone = 0, hue = 0;
    float3 first = 0;
    // Only what crosses a web from limb to limb goes over from hue to hue.
    bool isManyHued = false;

    if (item.kind == strandCurl) {
        // The tip goes on as a bud, in which the strands of the limb gather to a point, and from there as a long thin curl.
        Limb limb = limbAt(limbs, item.owner);
        const device LimbRecord &record = limb.record;
        LimbLife life = lifeOf(record, frame);
        share *= 1 - smoothstep(0.0f, 0.6f, darkAt(record, frame, limb.tip * record.spacing));
        float awake = life.growing * smoothstep(0.1f, 0.7f, life.glow), scale = record.scale;
        Station here = station(limbs, limb, limb.tip);
        float4 h = fractions(scatter(record.seed, 27));
        float girth = here.radius, size = min(girth, 0.2f * scale), thin = 2.2f * look.sprayGirth * scale;
        // It goes on as the last stretch of the limb does, and curls up the way that this has bent. Told from the tip alone, both would leap
        // with every new node.
        float3 last = here.place - station(limbs, limb, max(limb.tip - 0.8f * scale / record.spacing, 0.0f)).place;
        float3 longer = here.place - station(limbs, limb, max(limb.tip - 3 * scale / record.spacing, 0.0f)).place;
        float3 way = unit(last, normalize(here.first)), normal = bearing(limbs, limb, limb.tip, way), bend = way - unit(longer, way);
        float3 axis = unit(cross(way, bend + (0.1f + 0.2f * h.y) * normal), normal);
        float whole = look.curlLength * scale * (0.7f + 0.5f * h.w) * awake, turn = 2 * M_PI_F * (1.1f + 0.7f * h.x);
        // It begins within the limb and goes along its axis, as stout as that but for a little. So it comes out of the skin nearly parallel to it,
        // goes on from the tip the way the limb was going, and swells only then.
        int knot = int(budPart * count);
        float back = min(1.6f * size, 0.2f * scale), ahead = 5.2f * size, widest = 2.2f * size, slant = 0.05f, part = (back + ahead) / knot;
        Station before = station(limbs, limb, max(limb.tip - 0.5f * back / record.spacing, 0.0f));
        float3 straight = unit(here.place - before.place, way), place = here.place;
        // The girth from the tip to the widest place, as a curve that begins with the slope of the limb.
        float begin = girth + 0.5f * slant * back, rise = (clamp((girth - before.radius) / (0.5f * back), -0.5f, 0.2f) + slant) * widest, most = look.knotSize * girth;
        Station low = station(limbs, limb, max(limb.tip - back / record.spacing, 0.0f));
        (first = bearing(limbs, limb, max(limb.tip - back / record.spacing, 0.0f), normalize(low.first)), tone = back);
        for (int i = 0; i <= count; i++) {
            float t = saturate(float(i - knot) / (count - knot)), s = min(float(i) / knot, 1.0f) * (back + ahead) - back, stout;
            if (s <= 0) {
                Station within = station(limbs, limb, max(limb.tip + s / record.spacing, 0.0f));
                stout = within.radius + slant * (s + 0.5f * back);
                places[i] = within.place;
            } else {
                float y = s / widest, z = (s - widest) / (ahead - widest);
                stout = y < 1 ? begin + y * (rise + y * (3 * (most - begin) - 2 * rise + y * (rise - 2 * (most - begin)))) : most * max(1 - z * z, 0.0f);
                if (i <= knot) place += normalize(mix(straight, way, smoothstep(0.0f, ahead, s))) * min(part, s);
                places[i] = place;
            }
            // Of the matter of the limb, and clear as a hair only toward its end.
            cools[i] = 0.55f + 0.45f * t * t;
            float stem = mix(thin, 0.35f * thin, t);
            radii[i] = length(float2(stem * smoothstep(0.0f, ahead, s), stout)) * awake;
            heats[i] = look.glow * awake * exp(-7 * t);
            if (i < knot) continue;
            float2 step = curling(t, 0.2f);
            // A little to the other side first.
            way = turnedBy(way, axis, (1.9f * (t - 0.22f) * exp(-3 * t) * 3 + turn * step.y) / (count - knot));
            axis = normalize(axis + 0.5f / count * (h.yzw - 0.5f));
            place += way * whole * step.x / (count - knot);
        }
        light = awake;
        hue = hueAt(flows[item.owner], limb.tip * record.spacing, flowAt(flows[item.owner], limb.tip * record.spacing).path, look);
    } else if (item.kind == strandHair) {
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
        float whole = look.sprayLength * scale * (0.3f + 0.45f * c.y + 0.35f * b.w) * awake * (1 - 0.1f * float(arm)), step = whole / count;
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
            // The finer it is, the more it curls.
            pull += (cross(way, normalize(c.xyz - 0.5f)) * (c.w > 0.5f ? 1 : -1)) * 4.0f * t;
            way = normalize(turnedBy(way, axis, -0.9f / count) + pull / count);
            place += way * step;
        }
        light = awake;
        hue = hueAt(flows[item.owner], u * record.spacing, flowAt(flows[item.owner], u * record.spacing).path, look);
    } else {
        Sheet sheet = sheetAt(sheets[item.owner], frame, posts + item.owner);
        tone = chanceOf(sheet, int(item.index), item.kind).x - 0.5f;
        float grown = smoothstep(0.0f, 0.5f, sheet.shown);
        light = sheet.shown;
        if (sheet.isFan) {
            float middle = sheet.record.startA + 0.5f * sheet.record.length;
            hue = hueAt(flows[sheet.record.limbA], middle, flowAt(flows[sheet.record.limbA], middle).path, look);
        }
        if (item.kind == strandThread || item.kind == strandWebThread) {
            ThreadRoot root = threadRoot(limbs, sheet, item.index, look);
            if (!sheet.isFan) hue = webHue(sheet, root.across, root.edge, flows, look);
            float4 h = chanceOf(sheet, int(item.index), 14);
            float reach = sheet.isFan ? fanLine(sheet, root.across).reach : sheet.length;
            float whole = look.threadLength * sheet.record.gauge * (0.4f + 1.2f * h.x * h.x) * smoothstep(1.0f, 3.0f, reach / sheet.record.gauge) * grown;
            // Only from a point of the margin, and it grows as that does.
            int post = sheet.isFan ? int(item.index) : int(item.index) + 1;
            whole *= sheet.isFan && !isPost(sheet, post) ? 0 : pointAt(sheet, post);
            float3 way = root.forth, axis = normalize(root.aside + 0.6f * (h.yzw - 0.5f)), place = root.place;
            float sign = h.y > 0.5f ? 1 : -1;
            for (int i = 0; i <= count; i++) {
                float t = float(i) / count;
                places[i] = place;
                cools[i] = 0;
                radii[i] = min(0.026f * sheet.state.size * mix(1.0f, 0.22f, pow(t, 0.5f)), 0.05f * whole) * grown;
                heats[i] = 0.5f * rimHeat(sheet, look) * exp(-6 * t);
                // First one way, then the other, and at the end round and round.
                float2 step = curling(t, 0.5f);
                float bend = sign * (2.2f * sin(2.6f * t + h.z) - 0.7f + (1.5f + 3.0f * h.w) * step.y);
                way = turnedBy(way, axis, bend / count);
                axis = normalize(axis + 0.8f / count * (h.zwx - 0.5f));
                place += way * whole * step.x / count;
            }
        } else {
            bool isRib = item.kind == strandRib || item.kind == strandFork || item.kind == strandRoot;
            Limb limb = limbAt(limbs, sheet.record.limbA);
            RibWay way;
            float end = 0;
            if (isRib) way = ribWay(limbs, limb, sheet, ribOf(sheet, item.index, item.kind), look);
            if (item.kind == strandFork) end = edgeAt(limbs, sheet, (float(item.index) + 0.5f) / (ribCount - 1), look);
            float4 knots[mostKnots];
            float3 lights[mostKnots];
            isManyHued = !sheet.isFan;
            int last = min(int(grid.knots), mostKnots) - 1;
            for (int i = 0; i <= last; i++) {
                float t = float(i) / last;
                StrandSpot spot;
                if (isRib) spot = ribSpot(limbs, limb, sheet, way, end, item.index, item.kind, t, flows, look);
                else if (item.kind == strandArc) spot = arcSpot(limbs, sheet, item.index, t, flows, look);
                else spot = rimSpot(limbs, sheet, item.index, t, look);
                knots[i] = float4(spot.place, spot.radius * grown);
                lights[i] = float3(spot.heat, -spot.root, isManyHued ? webHue(sheet, spot.inWeb.x, spot.inWeb.y, flows, look) : hue);
            }
            for (int i = 1; i < count; i++) {
                // The first and the last place make round ends.
                float s = float(i - 1) / float(count - 2) * last;
                int k = min(int(s), last - 1);
                float4 a = k > 0 ? knots[k - 1] : 2 * knots[0] - knots[1], d = k + 2 <= last ? knots[k + 2] : 2 * knots[last] - knots[last - 1];
                float4 spot = curved(a, knots[k], knots[k + 1], d, s - k);
                places[i] = spot.xyz;
                radii[i] = max(mix(knots[k].w, knots[k + 1].w, s - k), 0.0f);
                float3 shine = mix(lights[k], lights[k + 1], s - k);
                (heats[i] = shine.x, cools[i] = shine.y, hues[i] = shine.z);
            }
            (heats[0] = heats[1], heats[count] = heats[count - 1], cools[0] = cools[1], cools[count] = cools[count - 1], hues[0] = hues[1], hues[count] = hues[count - 1]);
            places[0] = places[1] - 0.7f * radii[1] * unit(places[2] - places[1], 0);
            places[count] = places[count - 1] + 0.7f * radii[count - 1] * unit(places[count - 1] - places[count - 2], 0);
            radii[0] = radii[count] = 0;
        }
    }

    // Frames that turn as little as they can. That of a bud begins with the one of its limb, or their strands would not meet.
    float3 forth = unit(places[1] - places[0], frame.forward.xyz), aside = unit(cross(forth, abs(forth.y) < 0.9f ? float3(0, 1, 0) : float3(1, 0, 0)), frame.right.xyz);
    float3 side = unit(first - dot(first, forth) * forth, aside);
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
        p.hue = isManyHued ? hues[i] : hue;
    }
}

struct StrandVertex {
    float4 position [[position, invariant]];
    float3 place, normal, forth;
    float2 around;
    float along, radius, heat, coverage, part;
    float cool, hue;
    float tone [[flat]], light [[flat]];
    uint owner [[flat]], kind [[flat]];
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
    if (p.radius <= 0) v.radius = 0;
    if (p.share <= 0) v.radius = v.coverage = 0;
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
    v.hue = p.hue;
    v.owner = items[instance].owner;
    v.kind = items[instance].kind;
    if (v.kind == strandCurl && row > 0 && row < grid.points) {
        // A bud swells and draws to a point, and is lit as it leans.
        const device StrandPoint &before = points[instance * (grid.points + 1) + row - 1], &after = points[instance * (grid.points + 1) + row + 1];
        v.normal = normalize(out - (after.radius - before.radius) / max(after.along - before.along, 1e-6f) * forth);
    }
    return v;
}

fragment FineMask strandDepthFragment(StrandVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]]) {
    return { samplesOf(in.coverage, in.position.xy + frame.corner) };
}

/// The tissue of the bud at a growing tip. It is the skin of the limb that goes on: the same strands run together to a point, thinner on the way, so that
/// more of the light within comes through between them. `normal` comes back with their relief.
Tissue budTissue(StrandVertex in, const device LimbRecord &limb, LimbFlow flow, float3 view, float3 smooth, float3 forth, thread float3 &normal,
                 constant FrameUniforms &frame, constant LookUniforms &look) {
    float3 across = cross(forth, smooth);
    float tip = tipOf(limb, frame), along = tip + in.along - in.tone, facing = max(dot(view, smooth), 0.0f);
    SkinPlace skin = { normalize(in.around), along, in.radius };
    Weave weave = ::weave(skin, skinReach(skin, blurAt(dot(in.place, frame.forward.xyz), frame)), float2(dot(view, across), dot(view, forth)) / max(facing, 0.3f), 0, limb.seed, look);
    Tissue tissue = limbTissue(weave, limb, tip, along, in.radius, 0, wavesOn(flowAt(flow, along), flow, along, frame, look), in.hue, frame, look);
    float withered = hasWithered ? witheredAt(lifeOf(limb, frame).front, along) : 0;
    normal = normalize(smooth - look.relief * (weave.slope * across + weave.climb * forth));
    // Where it leaves the skin of the limb, after a quarter of it, it is nearly that skin. Farther out it is thin tissue around a light. Straight on one
    // looks through the least of it, and aslant through more and more.
    float thin = smoothstep(0.15f, 0.72f, in.part / budPart), high = smoothstep(-0.25f, 0.5f, weave.height);
    float3 own = emberColor(look.tipGlow * look.glow * in.light, in.hue, look) * (0.10f + 0.34f * facing * facing) * (1.15f - 0.75f * high);
    tissue.emission = mix(tissue.emission, own, thin);
    tissue.albedo *= mix(float3(1), look.thin.rgb * mix(look.gold.rgb, look.pearl.rgb, 0.35f + 0.4f * high), thin);
    tissue.translucency = mix(tissue.translucency, 1.3f, thin);
    // On a short limb where all withers its bud goes dull with the skin.
    if (hasWithered && withered > 0) tissue = whereWithered(tissue, weave, withered, look);
    return tissue;
}

fragment float4 strandFragment(StrandVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                               constant ShadowUniforms &shadows [[buffer(3)]], const device SheetRecord *sheets [[buffer(7)]],
                               const device LimbRecord *records [[buffer(1)]], const device LimbFlow *flows [[buffer(5)]],
                               depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]], texture2d<float> occlusion [[texture(2)]]) {
    float3 view = -normalize(in.place), smooth = unit(in.normal, view), forth = unit(in.forth, view), across = cross(forth, smooth);
    float2 pixel = in.position.xy + frame.corner;
    Tissue tissue;
    float3 normal = smooth;
    if (in.cool > 0.5f) {
        // Hairs are clear as glass, warm where they begin and cool at their ends.
        float clear = saturate(2 * in.cool - 1);
        tissue = { mix(look.pearl.rgb, beadColor(in.hue, look), (0.45f + 0.5f * in.part) * clear), emberColor(in.heat, in.hue, look) + beadColor(in.hue, look) * look.beadLight * 0.09f * in.light * in.part * clear, 1, 1.3f, 0.1f, 1 };
        float isBud = in.kind == strandCurl ? 1 - smoothstep(0.75f * budPart, 1.05f * budPart, in.part) : 0;
        if (isBud > 0) tissue = mix(tissue, budTissue(in, records[in.owner], flows[in.owner], view, smooth, forth, normal, frame, look), isBud);
    } else {
        Sheet sheet = sheetAt(sheets[in.owner], frame);
        tissue = sheetTissue(sheet, frame, look);
        // It is woven as limbs are.
        SkinPlace skin = { normalize(in.around), in.along + 7 * in.tone, in.radius };
        Weave weave = ::weave(skin, skinReach(skin, blurAt(dot(in.place, frame.forward.xyz), frame)), float2(dot(view, across), dot(view, forth)) / max(dot(view, smooth), 0.3f), 0, scatter(in.owner, uint(1000 * (in.tone + 1))), look);
        float high = smoothstep(-0.25f, 0.5f, weave.height), root = saturate(-in.cool);
        normal = normalize(smooth - look.relief * weave.slope * across);
        tissue.albedo = mix(tissue.albedo, look.champagne.rgb * 0.8f, 0.6f * root);
        tissue.albedo = mix(mix(tissue.albedo, look.gold.rgb * 0.8f, 0.45f + 0.3f * root), tissue.albedo, high) * (1 + 0.25f * in.tone + 0.1f * weave.tone);
        tissue.openness = mix(0.5f, 1.0f, high);
        tissue.albedo = mix(tissue.albedo, look.gold.rgb, 0.75f * saturate(0.5f * in.heat));
        tissue.emission = emberColor(in.heat, in.hue, look) * mix(1.0f, 0.55f, high) * 0.8f;
    }
    return litTissue(tissue, in.place, normal, smooth, pixel, in.cool <= 0.5f, frame, look, shadows, fineShadow, wideShadow, occlusion);
}

// MARK: Beads and buds

struct BeadVertex {
    float4 position [[position, invariant]];
    float3 place;
    /// The way a bud points, in the world and in the picture.
    float3 axis [[flat]];
    float2 lean [[flat]];
    float2 spot;
    float radius, coverage, heat [[flat]];
    float cool [[flat]], light [[flat]], hue [[flat]];
    uint limb [[flat]];
};

BeadVertex beadCorner(uint index, float3 center, float radius, float share, constant FrameUniforms &frame) {
    float size = frame.focalPixels / max(length(center), 1e-6f), pixels = radius * size, least = 0.8f;
    BeadVertex v;
    v.coverage = radius > 0 ? min(pixels / least, 1.0f) * share : 0;
    v.radius = radius > 0 ? max(pixels, least) / size : 0;
    v.spot = float2(index & 1 ? 1 : -1, index & 2 ? 1 : -1);
    v.axis = 0;
    v.lean = 0;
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
    float radius = p.cool > 0.5f ? look.beadSize * p.radius * (chance < 0.45f ? 0.9f : 1.2f + 3.6f * chance * chance) : isThread && chance > 0.6f ? 3.2f * p.radius : 0;
    BeadVertex v = beadCorner(index, p.place, radius, p.share, frame);
    v.heat = 0;
    v.cool = p.cool;
    v.light = p.light * (0.4f + 0.6f * chance);
    v.hue = p.hue + 0.12f * (chance - 0.5f);
    v.limb = noLimb;
    return v;
}

/// Buds sit close together around the end of a limb that has done with growing.
vertex BeadVertex budVertex(uint index [[vertex_id]], uint instance [[instance_id]], constant FrameUniforms &frame [[buffer(0)]],
                            const device LimbRecord *records [[buffer(1)]], const device NodeShape *shapes [[buffer(2)]],
                            const device NodeGirth *girths [[buffer(3)]], const device float4 *origins [[buffer(4)]],
                            const device StrandItem *items [[buffer(5)]], constant LookUniforms &look [[buffer(10)]],
                            const device LimbFlow *flows [[buffer(11)]]) {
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
    float sound = (1 - life.growing) * (1 - smoothstep(0.0f, 0.3f, max(life.decay, darkAt(limb.record, frame, limb.tip * limb.record.spacing)))) * (1 - life.ending) * smoothstep(0.0f, 0.02f, life.vigor);
    float radius = look.budSize * scale * (0.45f + 0.75f * h.y * h.y) * sound;
    BeadVertex v = beadCorner(index, here.place + out * (here.radius + 0.25f * radius) + along * 0.4f * radius, radius, item.share, frame);
    v.axis = normalize(out + 0.8f * along);
    float3 toward = -normalize(here.place), right = normalize(cross(frame.up.xyz, toward));
    v.lean = look.budPoint * float2(dot(v.axis, right), dot(v.axis, cross(toward, right)));
    v.heat = 0.25f * look.glow * smoothstep(0.2f, 0.9f, life.glow) * h.z;
    v.cool = 0;
    v.light = 1;
    float arc = u * limb.record.spacing;
    v.hue = hueAt(flows[item.owner], arc, flowAt(flows[item.owner], arc).path, look);
    v.limb = item.owner;
    return v;
}

/// The place on a round bead that a spot on it stands for. A bud is slender, and draws to a point the way it leans.
float2 beadSpot(BeadVertex in) {
    float size = length(in.lean);
    if (size < 1e-3f) return in.spot;
    float2 along = in.lean / size;
    float far = dot(in.spot, along), aside = in.spot.x * along.y - in.spot.y * along.x;
    return { far, aside / (1 - size * (0.5f + 0.9f * smoothstep(-0.6f, 1.0f, far))) };
}

fragment FineMask beadDepthFragment(BeadVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]]) {
    float r = length(beadSpot(in)), soft = max(fwidth(r), 1e-4f);
    return { samplesOf(in.coverage * saturate((1 - r) / soft + 0.5f), in.position.xy + frame.corner) };
}

fragment float4 beadFragment(BeadVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]],
                             constant ShadowUniforms &shadows [[buffer(3)]], depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]],
                             texture2d<float> occlusion [[texture(2)]]) {
    float3 toward = -normalize(in.place), right = normalize(cross(frame.up.xyz, toward)), up = cross(toward, right);
    float2 spot = beadSpot(in);
    if (length(in.lean) > 1e-3f) {
        // Back from along and aside to the picture.
        float2 along = normalize(in.lean);
        spot = spot.x * along + spot.y * float2(along.y, -along.x);
    }
    spot /= max(length(spot), 1.0f);
    float3 normal = normalize(spot.x * right + spot.y * up + sqrt(max(1 - dot(spot, spot), 0.0f)) * toward);
    Tissue tissue = { look.pearl.rgb, 0, 1, 1.3f, 3 * look.sheen, 0.6f };
    if (in.cool > 0.5f) {
        tissue.albedo = beadColor(in.hue, look);
        tissue.emission = beadColor(in.hue, look) * look.beadLight * in.light * (0.35f + 0.65f * (1 - dot(spot, spot)));
    } else if (in.limb != noLimb) {
        // A few leaves close over each other in a spiral toward its tip. Warmth shows between them.
        float3 first = normalize(cross(in.axis, abs(in.axis.y) < 0.9f ? float3(0, 1, 0) : float3(1, 0, 0))), second = cross(in.axis, first);
        float high = dot(normal, in.axis), around = atan2(dot(normal, second), dot(normal, first)) / (2 * M_PI_F);
        float turn = around + 0.22f * high, leaf = fract(5 * turn + in.light), seam = smoothstep(0.0f, 0.34f, leaf) * (1 - 0.45f * leaf);
        // Their fibres run together at the tip, and are lost where they are finer than a pixel.
        float clear = 1 - smoothstep(0.06f, 0.15f, length(fwidth(in.spot)));
        seam *= 1 - 0.3f * clear * (0.5f + 0.5f * cos(2 * M_PI_F * 13 * turn)) * (1 - high * high);
        // Around the tip they are too close to be told apart.
        seam = mix(seam, 0.7f, smoothstep(0.9f, 1.0f, abs(high)));
        tissue.albedo = mix(mix(look.champagne.rgb, look.amber.rgb, 0.5f), mix(look.champagne.rgb, look.ivory.rgb, 0.5f + 0.5f * high), seam);
        tissue.openness = 0.55f + 0.45f * seam;
        tissue.emission = emberColor(in.heat, in.hue, look) * (1.25f - seam) * (0.5f + 0.5f * smoothstep(-0.4f, 1.0f, high));
    }
    return litTissue(tissue, in.place, normal, normal, in.position.xy + frame.corner, false, frame, look, shadows, fineShadow, wideShadow, occlusion);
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
