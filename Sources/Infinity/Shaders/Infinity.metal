#include <metal_stdlib>
using namespace metal;

// The world is one law at every size: a golden spiral that winds toward a pole it never reaches. Along it, at the golden angle and at sizes that
// shrink evenly, stand spirals of the same kind. `v` is the logarithm of how small a place is: e^-v is its size. A step in v is a step of the zoom.

constant float GOLDEN = 2.399963229728653f, PHI = 1.618033988749895f;

struct Frond { float4 place; float4 x, y, z; float4 genome; uint seed; uint level; float open; float born; };
struct Frame {
    float4x4 viewProjection; float4 eye, right, up, forward;
    float focal, height, aspect, time;
    float base, phase, twistA, twistB;      // of the endless spiral, at v = 0
    int firstNode; float firstV, spacing, flow;
    float focus, aperture, exposure, headroom;
    uint2 size; float bloom, taps;
};

/// From 1 at `high` and above down to 0 at `low` and below. For smoothstep itself Metal leaves the result undefined where its first edge is not the lower one.
static float falling(float high, float low, float x) { return 1 - smoothstep(low, high, x); }
static uint mixed(uint a) { a ^= a >> 16; a *= 0x7feb352du; a ^= a >> 15; a *= 0x846ca68bu; return a ^ (a >> 16); }
static float chance(uint s, uint k) { return float(mixed(s + k * 0x9e3779b9u) >> 8) / 16777216.0f; }
static float swing(uint s, uint k) { return 2 * chance(s, k) - 1; }
static float wave(float x, uint seed) {
    float c = floor(x), t = x - c; int i = int(c); t = t * t * t * (t * (6 * t - 15) + 10);
    return mix(swing(seed, uint(i & 1023)), swing(seed, uint((i + 1) & 1023)), t);
}

struct Law { float kappa, omega, width; float base, phase, a, b; uint seed; };
static Law law(constant Frame &f, device const Frond &r) {
    bool endless = r.level == 0;
    return { r.genome.x, r.genome.y, r.genome.z, endless ? f.base : 0, endless ? f.phase : 0, endless ? f.twistA : 0, endless ? f.twistB : 0, r.seed };
}
static float3 course(float v, Law l) {
    float n = v + l.base;
    float turn = l.omega * v + l.phase + 0.55f * wave(0.8f * n, l.seed + 1), r = 1 + 0.22f * wave(0.9f * n, l.seed + 2);
    return exp(-v) * float3(r * cos(turn), r * sin(turn), l.kappa * (1 + 0.6f * wave(0.6f * n, l.seed + 3)));
}
struct Place { float3 p, t, n, b; };
static Place placed(float v, Law l) {
    Place o; o.p = course(v, l);
    float e = 0.01f; o.t = normalize(course(v + e, l) - course(v - e, l));
    o.n = normalize(o.p - dot(o.p, o.t) * o.t); o.b = cross(o.t, o.n); return o;
}
static float3 moved(device const Frond &r, float3 p) { return r.place.xyz + r.place.w * (r.x.xyz * p.x + r.y.xyz * p.y + r.z.xyz * p.z); }
static float3 turned(device const Frond &r, float3 p) { return r.x.xyz * p.x + r.y.xyz * p.y + r.z.xyz * p.z; }

constant uint NODES = 64;
struct Expansion { uint capacity; float leastPixels; };

kernel void expand(constant Frame &f [[buffer(0)]], device const Frond *from [[buffer(1)]], device const uint &count [[buffer(2)]], device Frond *into [[buffer(3)]],
                   device atomic_uint &made [[buffer(4)]], constant Expansion &e [[buffer(5)]], uint id [[thread_position_in_grid]]) {
    uint index = id / NODES, k = id % NODES;
    if (index >= count) return;
    device const Frond &m = from[index]; Law l = law(f, m); bool endless = m.level == 0;
    int node = endless ? f.firstNode + int(k) : int(k);
    float v = endless ? f.firstV + f.spacing * float(k) : 0.34f + f.spacing * float(k);
    uint seed = mixed(m.seed * 31u + uint(node) + 77u);
    float reach = m.open * 7;
    if (v > reach) return;
    Place c = placed(v, l);
    float size = exp(-v), angle = GOLDEN * float(node % 6765) + 0.25f * swing(seed, 1);
    float3 out = cos(angle) * c.n + sin(angle) * c.b;
    // A spiral opens as it is come near to: that is growth, and it never ends since the zoom never does.
    float open = endless ? falling(5.2f, 1.2f, v + 0.7f * swing(seed, 2)) : saturate((reach - v) * 0.42f);
    open *= 0.55f + 0.45f * chance(seed, 3);
    if (open < 0.03f) return;
    float scale = size * (endless ? 0.62f : 0.52f) * exp(0.45f * swing(seed, 4));
    float3 root = moved(m, c.p + out * l.width * size * saturate(v * 0.8f + (endless ? 1 : 0)));
    float whole = scale * m.place.w, away = distance(root, f.eye.xyz);
    float pixels = whole / max(away, 1e-4f) * f.focal * f.height * 0.5f;
    if (pixels < e.leastPixels) return;
    float ahead = dot(root - f.eye.xyz, f.forward.xyz);
    if (ahead < -2.2f * whole) return;
    float side = max(abs(dot(root - f.eye.xyz, f.right.xyz)) / f.aspect, abs(dot(root - f.eye.xyz, f.up.xyz)));
    if (side * f.focal > max(ahead, 0.0f) + 3.2f * whole * f.focal) return;
    Frond r;
    r.genome = float4(clamp(m.genome.x + 0.35f * swing(seed, 5), -0.9f, 0.9f), m.genome.y * (chance(seed, 6) < 0.5f ? -1 : 1) * (1 + 0.12f * swing(seed, 7)),
                      clamp(m.genome.z * (1 + 0.25f * swing(seed, 8)), 0.05f, 0.24f), clamp(m.genome.w + 0.3f * swing(seed, 9), 0.0f, 1.0f));
    if (endless) r.genome.z = 0.10f + 0.09f * chance(seed, 8);
    r.seed = seed; r.level = m.level + 1; r.open = open; r.born = v;
    Law own = { r.genome.x, r.genome.y, r.genome.z, 0, 0, 0, 0, seed };
    Place s = placed(0, own);
    float3 go = normalize(turned(m, c.t * (0.55f + 0.35f * swing(seed, 10)) + out));
    float3 bend = turned(m, cos(angle + 1.2f * swing(seed, 11)) * c.b - sin(angle) * c.n + 0.4f * c.t);
    bend = normalize(bend - dot(bend, go) * go); float3 third = cross(go, bend);
    float3x3 turn = float3x3(go, bend, third) * transpose(float3x3(s.t, s.n, s.b));
    r.x = float4(turn[0], 0); r.y = float4(turn[1], 0); r.z = float4(turn[2], 0);
    r.place = float4(root - whole * (turn * s.p), whole);
    uint slot = atomic_fetch_add_explicit(&made, 1, memory_order_relaxed);
    if (slot < e.capacity) into[slot] = r;
}

struct Order { uint capacity, strands, vertices; };
kernel void order(device uint &made [[buffer(0)]], device uint *next [[buffer(1)]], device uint *draw [[buffer(2)]], constant Order &o [[buffer(3)]]) {
    made = min(made, o.capacity);
    next[0] = (made * NODES + 255) / 256; next[1] = 1; next[2] = 1;
    draw[0] = o.vertices; draw[1] = made * o.strands; draw[2] = 0; draw[3] = 0;
}

struct Line {
    float4 position [[position]];
    float3 place, side, along, bulk; float across, v; float wide, size, distance; float4 genome [[flat]]; float seed [[flat]]; float strand [[flat]];
};
struct Bundle { uint strands, left, segments; float girth; };

vertex Line line(uint vid [[vertex_id]], uint iid [[instance_id]], constant Frame &f [[buffer(0)]], device const Frond *fronds [[buffer(1)]], constant Bundle &q [[buffer(2)]]) {
    device const Frond &r = fronds[iid / q.strands]; uint j = iid % q.strands; Law l = law(f, r); bool endless = r.level == 0;
    float away = max(distance(r.place.xyz, f.eye.xyz) - r.place.w, 0.03f), pixels = r.place.w / away * f.focal * f.height * 0.5f;
    float start = endless ? -3.6f : 0, end = endless ? 7.5f : min(r.open * 7, log(max(pixels, 2.0f)) + 0.6f);
    float v = mix(start, end, float(vid / 2) / float(q.segments)), across = (vid & 1) ? 1 : -1;
    Place c = placed(v, l), d = placed(v + 0.02f, l);
    bool left = j < q.left; float count = left ? q.left : q.strands - q.left, n = left ? j : j - q.left;
    float pitch = left ? 2.1f : -1.3f, turn = left ? l.a : l.b;
    float spread = (endless ? 1 : smoothstep(0.0f, 1.3f, v)) * l.width * (1 + 0.35f * wave(1.7f * (v + l.base), l.seed + 40 + j));
    float a = 2 * M_PI_F * n / count + pitch * v + turn, a2 = a + pitch * 0.02f;
    float3 p = moved(r, c.p + exp(-v) * spread * (cos(a) * c.n + sin(a) * c.b));
    float3 p2 = moved(r, d.p + exp(-v - 0.02f) * spread * (cos(a2) * d.n + sin(a2) * d.b));
    float3 along = normalize(p2 - p), view = f.eye.xyz - p; float far = max(length(view), 1e-4f); view /= far;
    float3 side = cross(along, view); float len = length(side); side = len > 1e-4f ? side / len : f.right.xyz;
    float size = r.place.w * exp(-v);
    // Finest at both ends.
    float ends = endless ? 1 : smoothstep(0.0f, 0.9f, v) * 0.72f + 0.28f;
    ends *= endless ? 1 : saturate((r.open * 7 - v) * 1.5f);
    float girth = q.girth * size * ends * (0.6f + 0.8f * chance(r.seed, 60 + j)), unit = far / (f.focal * f.height * 0.5f), least = 0.75f * unit;
    Line o; float w = max(girth, least);
    o.place = p + side * across * w; o.position = f.viewProjection * float4(o.place, 1);
    o.side = side; o.along = along; o.bulk = turned(r, cos(a) * c.n + sin(a) * c.b); o.across = across; o.v = v + l.base; o.wide = girth / unit; o.size = size; o.distance = far;
    o.genome = r.genome; o.seed = chance(r.seed, 90); o.strand = chance(r.seed, 91 + j);
    return o;
}

constant float3 IVORY = float3(0.88, 0.70, 0.46), PEARL = float3(0.96, 0.87, 0.72), AMBER = float3(1.0, 0.34, 0.045), GOLD = float3(1.0, 0.58, 0.18), BRONZE = float3(0.24, 0.115, 0.05), DEEP = float3(0.0016, 0.0062, 0.0082);

static float3 air(float3 way) { return DEEP * (0.7f + 1.5f * saturate(0.5f + 0.5f * way.y)); }

struct Shade { float4 color [[color(0)]]; };
fragment Shade tissue(Line in [[stage_in]], constant Frame &f [[buffer(0)]]) {
    float cover = saturate(in.wide / 0.75f) * smoothstep(0.16f, 0.55f, in.distance);
    float x = clamp(in.across, -1.0f, 1.0f), bulge = sqrt(1 - x * x);
    float3 view = normalize(f.eye.xyz - in.place), n = normalize(in.side * x + view * bulge);
    // From near a line is itself made of lines, each finer by the golden ratio cubed.
    float near = smoothstep(5.0f, 26.0f, in.wide), around = asin(x), grain = 0;
    if (near > 0) {
        for (int k = 0; k < 3; k++) {
            float many = 5 * pow(PHI, 3.0f * k * 0.62f), fine = smoothstep(2.2f, 5.0f, in.wide / many);
            float s = sin(many * around + (k % 2 ? -1 : 1) * 9.0f * in.v * pow(PHI, float(k)) + 6 * in.strand);
            grain += fine * s / (1.0f + 0.7f * k); n = normalize(n + in.side * 0.45f * fine * cos(many * around + (k % 2 ? -1 : 1) * 9.0f * in.v * pow(PHI, float(k)) + 6 * in.strand));
        }
        grain *= near;
    }
    float3 key = normalize(f.right.xyz * -0.55f + f.up.xyz * 0.75f - f.forward.xyz * 0.35f), back = normalize(f.right.xyz * 0.7f + f.up.xyz * 0.15f + f.forward.xyz * 0.65f);
    // A bundle has a day side and a night side, and is dark within.
    float day = dot(normalize(in.bulk), key), facing = dot(normalize(in.bulk), view), shade = (0.10f + 0.90f * smoothstep(-0.55f, 0.85f, day)) * (0.45f + 0.55f * smoothstep(-0.7f, 0.5f, facing));
    float lit = saturate(0.35f + 0.65f * dot(n, key)), rim = pow(saturate(1 - abs(dot(n, view))), 2.5f) * saturate(0.4f + dot(n, back));
    float3 half_ = normalize(key + view); float sheen = pow(saturate(1 - pow(dot(in.along, half_), 2.0f)), 60.0f);
    // What is large is old and dark. What is small is new, and has the light in it.
    float age = log(max(in.size, 1e-6f)), young = falling(-0.4f, -4.2f, age), old = smoothstep(-0.3f, 2.2f, age);
    float3 body = mix(mix(IVORY, PEARL, in.strand), BRONZE, 0.86f * old) * mix(1.0f, 0.75f, in.genome.w);
    float3 color = body * (0.02f + 0.80f * lit * lit * shade) * (1 + 0.35f * grain) + PEARL * 0.40f * sheen * shade * (1 - 0.7f * old) + mix(AMBER, GOLD, 0.6f) * rim * 0.30f * (0.4f + 0.6f * shade);
    // The light within shows most where no other falls.
    color += AMBER * (0.05f + 0.16f * young) * (1 - shade) * (0.4f + 0.6f * bulge);
    // Light travels inward along the lines, in crests that are never in step.
    float crest = sin(2.6f * in.v - 0.8f * f.time + 6.283f * in.seed) * 0.5f + 0.5f; crest = pow(crest, 7.0f);
    float ember = 0.16f * young + crest * (0.35f + 1.5f * young) * (1 - 0.6f * old);
    color += mix(AMBER, GOLD, saturate(crest * young)) * ember * (0.35f + 0.65f * bulge);
    // Between the fibres one sees into it.
    color += AMBER * 0.5f * saturate(-grain) * (0.2f + crest);
    // A breath of pearl on wet edges only.
    float film = 5.0f * dot(n, view) + 2.0f * in.v; color += 0.045f * rim * (0.5f + 0.5f * cos(film + float3(0, 2.1f, 4.2f)));
    float haze = 1 - exp(-0.17f * max(in.distance - 0.7f, 0.0f));
    color = mix(color, air(-view), haze);
    return { float4(color, cover) };
}

// How far the lens spreads what lies at this depth, in pixels: below zero in front of what is in focus.
static float spread(float d, float height, float most, constant Frame &f) { float z = 0.004f / max(d, 1e-6f); return clamp(f.aperture * height * (1 / f.focus - 1 / z), -most, most); }

// The picture as a lens would give it.
kernel void lens(texture2d<float, access::sample> sharp [[texture(0)]], depth2d<float, access::sample> depth [[texture(1)]], texture2d<float, access::write> into [[texture(2)]],
                 constant Frame &f [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge); constexpr sampler near(filter::nearest, address::clamp_to_edge);
    float2 size = float2(into.get_width(), into.get_height()), uv = (float2(id) + 0.5f) / size;
    float most = 0.016f * size.y;
    float own = spread(depth.sample(near, uv), size.y, most, f); float3 sum = sharp.sample(s, uv).rgb; float weight = 1;
    float turn = 6.283f * chance(id.x * 7919u + id.y, 3);
    for (int k = 1; k <= int(f.taps); k++) {
        float r = most * sqrt(float(k) / f.taps), a = GOLDEN * k + turn; float2 at = uv + r * float2(cos(a), sin(a)) / size;
        float c = spread(depth.sample(near, at), size.y, most, f), reach = c < own ? abs(c) : min(abs(c), abs(own) + 0.5f), w = smoothstep(r - 1.2f, r + 1.2f, reach) / max(reach * reach, 1.0f) * max(own * own, 1.0f);
        w = min(w, 4.0f); sum += w * min(sharp.sample(s, at).rgb, 12.0f); weight += w;
    }
    into.write(float4(sum / weight, 1), id);
}
kernel void bright(texture2d<float, access::sample> in [[texture(0)]], texture2d<float, access::write> into [[texture(1)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 size = float2(into.get_width(), into.get_height()); float3 c = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) c += min(in.sample(s, (float2(id) + 0.5f + 0.33f * float2(x, y)) / size).rgb, 8.0f);
    into.write(float4(c / 9, 1), id);
}
static float3 film(float3 x) { return saturate((x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f)); }
kernel void develop(texture2d<float, access::sample> in [[texture(0)]], texture2d<float, access::sample> glow [[texture(1)]], texture2d<float, access::sample> halo [[texture(2)]],
                    texture2d<float, access::write> into [[texture(3)]], constant Frame &f [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 size = float2(into.get_width(), into.get_height()), uv = (float2(id) + 0.5f) / size;
    float3 c = in.sample(s, uv).rgb + f.bloom * (0.55f * glow.sample(s, uv).rgb + 0.45f * halo.sample(s, uv).rgb);
    float2 m = (uv - 0.5f) * float2(f.aspect, 1); c *= f.exposure * (1 - 0.32f * dot(m, m));
    float3 o = film(c);
    // Where the display can, the inner light goes beyond white.
    if (f.headroom > 1.01f) { float over = saturate((max(c.r, max(c.g, c.b)) - 0.9f) / 3.0f); o = pow(o, 1.0f) * (1 + (f.headroom - 1) * over * over * 1.5f); }
    else o = select(1.055f * pow(o, 1 / 2.4f) - 0.055f, 12.92f * o, o < 0.0031308f);
    o += (chance(id.x + id.y * 8191u, uint(f.time * 60) & 255) - 0.5f) * 0.008f;
    into.write(float4(o, 1), id);
}
