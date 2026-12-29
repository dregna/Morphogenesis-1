#include <metal_stdlib>
using namespace metal;
// ONE SKIN. Each patch belongs to one organ of a head. Its rows begin at the rim of the wall that it shares with its neighbours, run down the inside of that
// wall to the foot, across the moat and up to the organ's own head, which is again a skin divided among daughters. A wall is therefore a fold of one skin: its
// two sides belong to two neighbours and are joined along the rim.

struct Patch {                      // one organ, or the bare tip of an apex
    float4 O, X, Y, Z;              // the mother's head: origin (from the eye) and size of its unit; axes, with X.w how far it reaches, Y.w how high it is, Z.w its own time
    float4 c;                       // centre of the patch on the mother's head; outward direction there
    float4 K;                       // foot of the organ's own head, and its radius
    float4 E, N, T;                 // axis of the organ, w: swollen out of the skin (0 at birth, then 1); outward, w: radius of the patch; sideways, w: age
    float4 own;                     // own head: how far it reaches, height, well, time
    float4 more;                    // the mother's well; what the organ burns; free; what the mother's head is fed
    float4 look;                    // oldest wall's death; free
    float4 bendA, bendB, ownA, ownB; // the outline of the mother's head and of her own (harmonics 1...4)
    uint edge, cols, rows, kind;    // where its edge points are; kind 0 organ, 1 bare tip
    uint side, shoulder, cap, vertex0;
    uint tri0, order; float fine, vigour;
    uint mother, u0, u1, u2;        // the number, one picture ago, of the organ on whose head this one stands
};
struct Edge { float4 a, b, c; };    // place on the mother's head, free, way along the wall 0...1 | direction of the wall, its length, size of the organs here | sap here, what they have grown on, luck, kind of fold with the sign of the side
struct Job { uint patches, vertices, triangles, zips; float time, detail, u1, u2; };
typedef texture2d_array<float> Folded;
constexpr sampler near_(coord::normalized, address::clamp_to_edge, filter::linear);

/// Where a point of a head was one picture ago, if the patch itself is new: it stood as it stands now on the organ that carries that head.
static float4 carried(device const Patch &p, device const Patch *before, float3 P) { if (p.mother == 0xFFFFFFFFu) return 0; device const Patch &o = before[p.mother]; float3 v = P - p.O.xyz; float k = o.K.w / (p.X.w * p.O.w); return float4(o.K.xyz + (o.N.xyz * dot(v, p.X.xyz) + o.T.xyz * dot(v, p.Y.xyz) + o.E.xyz * dot(v, p.Z.xyz)) * k, 1); }
static float grow(float a, float b, float x) { return smoothstep(a, b, x); }
constant float DOME = 1.15f;
static float lift(float r, float reach, float high, float well) { float u = min(r / reach, 1.0f), a = min(1.0f, 0.55f * reach), k = u * u; return reach * (high * (1 - k * (0.35f + 0.65f * k)) - well * (1 - k) * (1 - k)) + DOME * a * exp(-(r * r) / (a * a)); }
static float outline(float4 a, float4 b, float2 d) { float c2 = d.x * d.x - d.y * d.y, s2 = 2 * d.x * d.y; return a.x * d.x + a.y * d.y + a.z * c2 + a.w * s2 + b.x * (c2 * d.x - s2 * d.y) + b.y * (s2 * d.x + c2 * d.y) + b.z * (c2 * c2 - s2 * s2) + b.w * 2 * c2 * s2; }
static float3 onHead(device const Patch &p, float2 q0) { float r = length(q0), u = r / p.X.w; float2 q = r > 1e-6f ? q0 * (1 + outline(p.bendA, p.bendB, q0 / r) * u * u * u) : q0; return p.O.xyz + (p.X.xyz * q.x + p.Y.xyz * q.y + p.Z.xyz * lift(r, p.X.w, p.Y.w, p.more.x)) * p.O.w; }
static float3 upHead(device const Patch &p, float2 q) { float r = length(q), h = max(r, 1e-4f) * 1e-2f, s = (lift(min(r + h, p.X.w), p.X.w, p.Y.w, p.more.x) - lift(max(r - h, 0.0f), p.X.w, p.Y.w, p.more.x)) / (min(r + h, p.X.w) - max(r - h, 0.0f)); float2 u = q / max(r, 1e-9f); return normalize(p.Z.xyz - (p.X.xyz * u.x + p.Y.xyz * u.y) * s); }

/// Living cells: they keep their size while the organ grows, so they must divide: the pattern stays with the skin, and as it stretches each cell is parted by finer ones.
static float cells(float3 p) { float3 i = floor(p), f = p - i; float a = 9, b = 9; for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { float3 o = float3(x, y, z); uint3 q = uint3(int3(i + o) + 4096) * uint3(1597334677u, 3812015801u, 2798796415u); uint h = q.x ^ q.y ^ q.z; h = (h ^ (h >> 15)) * 2246822519u; h ^= h >> 13; float3 r = o + 0.5f + 0.38f * (float3(h & 1023u, (h >> 10) & 1023u, (h >> 20) & 1023u) / 511.5f - 1) - f; float d = dot(r, r); if (d < a) { b = a; a = d; } else if (d < b) b = d; }
    float e = sqrt(b) - sqrt(a); return 1 - (1 - saturate(e * 1.6f)) * (1 - saturate(e * 1.6f)); }
/// `at` in units of the organ's own size, `size` that size, `cell` the size of a cell, `fine` points of the net per unit length.
static float skinCells(float3 at, float size, float cell, float fine) { float seen = smoothstep(1.3f, 3.0f, cell * fine); if (seen <= 0) return 0; float l = log2(max(size / cell, 1.0f)), k = floor(l), f = l - k; return mix(cells(at * exp2(k) + 7), cells(at * exp2(k + 1) + 7), smoothstep(0.0f, 1.0f, f)) * cell * 0.22f * seen; }

/// The displacement of a fold (Folds.swift), smooth between the points of its net: cubic B-spline from four looks.
static float3 folded(Folded t, uint slice, float2 uv) { float2 n = float2(129, 65), x = uv * (n - 1), i = floor(x), f = x - i, f2 = f * f, f3 = f2 * f; float2 w0 = (1 - 3 * f + 3 * f2 - f3) / 6, w1 = (4 - 6 * f2 + 3 * f3) / 6, w3 = f3 / 6, w2 = 1 - w0 - w1 - w3, g0 = w0 + w1, g1 = w2 + w3, h0 = (i - 1 + w1 / g0 + 0.5f) / n, h1 = (i + 1 + w3 / g1 + 0.5f) / n;
    return (t.sample(near_, float2(h0.x, h0.y), slice).xyz * g0.x + t.sample(near_, float2(h1.x, h0.y), slice).xyz * g1.x) * g0.y + (t.sample(near_, float2(h0.x, h1.y), slice).xyz * g0.x + t.sample(near_, float2(h1.x, h1.y), slice).xyz * g1.x) * g1.y; }
static float noise1(float3 p) { return sin(p.x * 1.7f + 1.3f * sin(p.y * 1.1f + 0.7f)) * 0.5f + sin(p.y * 2.3f + 1.1f * sin(p.z * 1.9f + 2.1f)) * 0.3f + sin(p.z * 1.3f + p.x * 0.9f + 4.0f) * 0.2f; }

/// How far the wall has died here: the same law by which its substance goes into the sap (Law.swift).
static float dead(float age, float luck) { return saturate((age - 2.45f - 1.0f * luck) / 0.95f); }
struct Wall { float3 p; float high, died; };
/// The middle of the wall at height `v` (0 foot, 1 rim), `du` further along it than the point of the edge.
static Wall wall(device const Patch &p, Edge e, float du, float v, Folded moved) {
    float2 q = e.a.xy + e.b.xy * (e.b.z * du); float u = saturate(e.a.w + du), r = length(q), hump = 4 * u * (1 - u), age = log(max(r, 1e-3f)), L = e.b.z, size = e.b.w; float2 way = q / max(r, 1e-6f);
    float luck = e.c.z * hump, old = dead(age, luck), stage = grow(0.8f, 3.3f, age + 0.4f * luck) * 23, rim = 1 - smoothstep(0.80f, 1.0f, r / p.X.w);
    float H = size * e.c.y * (0.02f + 1.30f * grow(0.30f, 2.3f, age + 0.5f * luck) * (0.86f + 0.34f * hump + 0.5f * luck)) * grow(-0.1f, 0.2f, age) * rim * (1 - 0.96f * grow(0.55f, 0.92f, old));
    float3 n = upHead(p, q), t = p.X.xyz * e.b.x + p.Y.xyz * e.b.y; t = normalize(t - n * dot(t, n)); float3 s = cross(n, t), out = p.X.xyz * way.x + p.Y.xyz * way.y; out = normalize(out - n * dot(out, n)); float3 across = cross(n, out);
    float3 where_ = float3(way * 3.6f, (age - p.Z.w) * 3.6f + p.vigour * 0); float open = -0.10f + 0.42f * grow(1.0f, 3.0f, age); float2 lean = float2(open + 0.42f * noise1(where_ + 3), 0.42f * noise1(where_.yzx + 9)) * (v * v * H);          // the walls first bend over the young, then open; neighbours lean alike
    uint kind = uint(abs(e.c.w)) - 1, s0 = kind * 24 + min(uint(stage), 22u); float k = stage - min(floor(stage), 22.0f); float3 d = mix(folded(moved, s0, float2(u, v)), folded(moved, s0 + 1, float2(u, v)), k) * (L * min(1.0f, H / max(0.8f * L, 1e-9f)) * smoothstep(0.0f, 0.03f, min(u, 1 - u)) * smoothstep(0.0f, 0.04f, v));       // at its posts and its foot the wall is held: there all its neighbours meet it
    Wall w; w.p = onHead(p, q) + (n * (v * H + d.z) + t * d.x + s * d.y + out * lean.x + across * lean.y) * p.O.w; w.high = H * p.O.w; w.died = old; return w;
}
template<typename F> static uint owner(device const Patch *p, uint n, uint i, F f) { uint a = 0, b = n; while (b - a > 1) { uint m = (a + b) / 2; if (f(p[m]) <= i) a = m; else b = m; } return a; }

struct Form { float3 P, up, at; float v, far, vein, high, died; bool gone; };        // v: height on the wall (0 below it); far: 0 at the foot of the wall ... 1 on the organ's head
/// Where the point in this row and at this place of the edge lies on organ `p`; `n` tells how finely the organ is divided.
static Form form(device const Patch &p, device const Patch &n, Edge e, uint row, Folded moved, Folded tissue) {
    Form f; f.gone = false; f.vein = 0; f.far = 0; float2 d2 = e.a.xy - p.c.xy, er = p.c.zw; float2 dir = float2(dot(d2, er), dot(d2, float2(-er.y, er.x))); float len = max(length(dir), 1e-9f); dir /= len; float3 centre = -(p.N.xyz * dir.x + p.T.xyz * dir.y), E = p.E.xyz; float unit = p.O.w, size = e.b.w * unit, u = e.a.w, L = e.b.z * unit;
    float lw = float(min(row, n.side)) / n.side, v = 1 - pow(lw, 1.15f); Wall w = wall(p, e, 0, v, moved); f.high = w.high; f.v = v; f.died = w.died; f.up = E;
    // the two sides of the wall stand off from its middle
    float eps = 0.012f, u0 = max(u - eps, 0.0f) - u, u1 = min(u + eps, 1.0f) - u, v0 = max(v - eps, 0.0f), v1 = min(v + eps, 1.0f); float3 tu = wall(p, e, u1, v, moved).p - wall(p, e, u0, v, moved).p, tv = wall(p, e, 0, v1, moved).p - wall(p, e, 0, v0, moved).p; f.up = w.high > size * 0.05f ? normalize(tv) : E; float3 face = cross(tu, tv); float fl = length(face); face = fl > 0 ? face / fl * -sign(e.c.w) : centre; if (dot(face, centre) < 0 && w.high < size * 0.05f) face = centre;
    float corner = min(u, 1 - u) * L / max(size, 1e-12f), near = 1 - smoothstep(0.0f, 0.22f, corner); face = normalize(mix(face, centre, near * 0.75f));
    float2 tis = tissue.sample(near_, float2(u * 959 + 0.5f, v * 863 + 0.5f) / float2(960, 864), uint(abs(e.c.w)) - 1).xy; float seen = smoothstep(14.0f, 40.0f, float(n.side)), age = log(max(length(e.a.xy), 1e-3f)), thin = mix(0.055f, 0.012f, grow(0.7f, 2.6f, age)), done = w.died;
    float vein = tis.x * grow(1.0f, 2.4f, age) * seen; f.vein = vein;
    float thr = done * 0.97f * (1 - grow(0.88f, 1.0f, done)) * seen, left = thr > 0 ? smoothstep(thr, thr + 0.05f, tis.y) : 1; f.gone = thr > 0 && tis.y <= thr;
    float artery = pow(max(e.c.x, 0.0f), 0.4f), th = size * (thin * (1 + 1.7f * vein) + 0.05f * artery * exp(-v * v * 60) + 0.10f * pow(1 - v, 4.0f) + 0.03f * near * (1 - 0.7f * v)); float edgeAt = (1 - v) * w.high, round_ = min(1.0f, edgeAt / max(size * thin * 1.3f, 1e-12f)); th *= sqrt(max(1 - (1 - round_) * (1 - round_), 0.0f)) * left; th *= 1 - 0.9f * grow(0.75f, 1.0f, done); th = min(th, size * 0.4f * len / max(e.b.w, 1e-9f));
    float3 foot = w.p + face * th;
    if (row <= n.side) { f.P = foot; f.at = float3(u * e.b.z, v * w.high / unit, 0) / e.b.w + p.vigour * 0 + abs(e.c.w) * 3; if (p.E.w < 1 && row > 0) f.P = mix(onHead(p, e.a.xy), f.P, p.E.w); return f; }
    f.v = 0; f.vein = 0; f.gone = false; f.up = E;
    if (row <= n.side + n.shoulder) {      // the moat, and the flank of the organ
        float s = float(row - n.side) / n.shoulder, ph = s * 1.5707963f; float3 M = p.K.xyz - centre * (p.K.w * (1 + outline(p.ownA, p.ownB, dir))), g = M - foot; float rise = dot(g, E); float3 flat = g - E * rise; float o = grow(1.2f, 2.8f, p.T.w); f.P = foot + flat * mix(1 - cos(ph), s, o) + E * (rise * mix(sin(ph) * smoothstep(0.0f, 0.35f, s), s * s * (3 - 2 * s), o) - 0.05f * p.N.w * sin(3.14159f * min(s * 1.6f, 1.0f)) * p.E.w * (1 - grow(0.8f, 2.4f, p.T.w))); f.far = 0.6f * s; f.at = float3(dir * mix(len, p.K.w / unit, s) / (p.N.w / unit), s * 0.2f);
    } else { float s = 1 - float(row - n.side - n.shoulder) / n.cap; float2 q = dir * s; f.P = p.K.xyz + (p.N.xyz * q.x + p.T.xyz * q.y) * (p.K.w * (1 + outline(p.ownA, p.ownB, dir) * s * s * s)) + E * (lift(s * p.own.x, p.own.x, p.own.y, p.own.z) * p.K.w / p.own.x); f.far = 0.6f + 0.4f * (1 - s); f.at = float3(q, 0); }
    return f;
}

kernel void swell(device const Patch *patches [[buffer(0)]], device const Edge *edge [[buffer(1)]], constant Job &job [[buffer(2)]], device packed_float3 *place [[buffer(3)]], device float4 *flesh [[buffer(4)]], device float4 *glow [[buffer(5)]], device float *bump [[buffer(6)]], device const Patch *before [[buffer(7)]], device float4 *was [[buffer(8)]], device packed_float3 *normal [[buffer(9)]], Folded moved [[texture(0)]], Folded tissue [[texture(1)]], uint id0 [[thread_position_in_grid]]) {
    uint id = id0 + job.zips;
    uint k = owner(patches, job.patches, id, [](device const Patch &q) { return q.vertex0; }); device const Patch &p = patches[k]; uint i = id - p.vertex0, col = i % p.cols, row = i / p.cols; Edge e = edge[p.edge + col];
    float3 ember = float3(1.0f, 0.52f, 0.25f), ivory = float3(0.984f, 0.935f, 0.870f), dawn = float3(1.0f, 0.70f, 0.45f), amber = float3(0.93f, 0.57f, 0.25f), pearl = float3(0.984f, 0.922f, 0.845f); float fed = p.more.y;
    if (p.kind == 1) {              // the bare tip: soft, shining, not yet divided
        float s = float(row) / (p.rows - 1); float2 q = e.a.xy * (1 - s); float T = p.Z.w, cell = p.O.w * p.more.z * 1.1f, h = skinCells(float3(q * exp(-T), 0.3f), p.O.w * exp(T), cell, p.fine), body = saturate(h / (cell * 0.22f)), seen = smoothstep(1.3f, 3.0f, cell * p.fine); float rim = grow(0.0f, 0.12f, s); bump[id] = 1.7f * h * rim; place[id] = packed_float3(onHead(p, q)); normal[id] = packed_float3(upHead(p, q)); was[id] = p.order != 0xFFFFFFFFu ? float4(onHead(before[p.order], q), 1) : carried(p, before, onHead(p, q));
        float hearth = mix(0.08f * min(e.c.x, 3.0f) + 0.6f * fed, 0.95f * fed, smoothstep(0.0f, 0.8f, s)) * mix(1.0f, 0.55f + 0.75f * body, seen * rim); flesh[id] = float4(mix(ivory, amber, 0.32f * mix(0.4f, 1 - body, seen * rim) ), p.O.w * mix(0.06f, 0.09f, s)); glow[id] = float4(dawn * 0.036f * hearth, 0.35f); return;
    }
    Form f = form(p, p, e, row, moved, tissue); float age = p.T.w, R = p.N.w, size = e.b.w * p.O.w;
    if (p.order != 0xFFFFFFFFu) { device const Patch &o = before[p.order]; float g = length(o.c.xy) / max(length(p.c.xy), 1e-9f); Edge h = e; h.a.xy *= g; h.b.zw *= g; was[id] = float4(form(o, p, h, row, moved, tissue).P, 1); } else was[id] = carried(p, before, f.P);
    place[id] = packed_float3(f.P); normal[id] = packed_float3(row == 0 ? normalize(mix(upHead(p, e.a.xy), f.up, smoothstep(0.03f, 0.25f, f.high / max(size, 1e-20f)))) : float3(0));
    // Sap: the wall takes it up from its foot and through its veins; the organ burns it.
    float sap = min(e.c.x, 3.0f), old = grow(2.4f, 3.6f, log(max(length(e.a.xy), 1e-3f))), unitOwn = p.K.w / max(p.own.x, 1e-6f), cell = unitOwn * p.look.y;
    float3 c; float w, wet, lit; bool onWall = row < p.side;
    if (row <= p.side) { float a = pow(1 - f.v, 3.0f); c = mix(pearl, amber, saturate(0.75f * a + 0.75f * f.vein * (1 - 0.4f * f.v))); c = mix(c, float3(0.94f, 0.82f, 0.62f), 0.45f * old); w = size * (0.004f + 0.75f * mix(0.055f, 0.012f, grow(0.7f, 2.6f, log(max(length(e.a.xy), 1e-3f))))); lit = 0.13f * sap * (a + 1.1f * f.vein * (1 - 0.6f * f.v)) * mix(1.0f, 4.5f, grow(0.7f, 2.6f, log(max(length(e.a.xy), 1e-3f)))); wet = 0.45f + 0.4f * old; }
    else { c = mix(amber, ivory, smoothstep(0.15f, 0.8f, f.far)); w = mix(size * 0.045f, unitOwn * 0.05f + R * 0.05f, smoothstep(0.0f, 1.0f, f.far)); lit = mix(0.10f * sap, 0.85f * fed, smoothstep(0.2f, 0.9f, f.far)); wet = 0.35f; }
    if (row <= p.side + p.shoulder) bump[id] = skinCells(f.at + 5, onWall ? size : R, cell * (onWall ? 1.3f : 1.0f), p.fine) * (onWall ? grow(0.0f, 0.15f, 1 - f.v) * 0.5f : 1.0f - 0.8f * smoothstep(0.7f, 1.0f, float(row - p.side) / p.shoulder)) * p.E.w * (row == p.rows - 1 ? 0 : 1);
    else bump[id] = skinCells(float3(f.at.xy * p.own.x * exp(-p.own.w), 0.3f), unitOwn * exp(p.own.w), cell, p.fine) * p.E.w * (row == p.rows - 1 ? 0 : 1);
    if (row > p.side) { float seen = smoothstep(1.3f, 3.0f, cell * p.fine) * smoothstep(0.3f, 0.7f, f.far) * p.E.w, body = saturate(bump[id] / (cell * 0.22f)); c = mix(c, amber, 0.32f * mix(0.4f, 1 - body, seen)); lit *= mix(1.0f, 0.55f + 0.75f * body, seen); bump[id] *= 1.5f; }        // light comes from the bodies of the cells, their walls are darker
    if (f.gone) bump[id] = -1e9f;                                                       // flesh used up between the veins: here the wall is open
    flesh[id] = float4(c, w); glow[id] = float4(mix(ember, dawn, onWall ? 0.0f : smoothstep(0.3f, 0.9f, f.far)) * 0.05f * lit, wet);
}

/// The outward direction of the skin, from the points around; on the rim of a wall and on the bare skin that of the fold itself, so that nothing breaks.
kernel void face(device const Patch *patches [[buffer(0)]], constant Job &job [[buffer(2)]], device const packed_float3 *place [[buffer(3)]], device packed_float3 *normal [[buffer(4)]], uint id0 [[thread_position_in_grid]]) {
    uint id = id0 + job.zips;
    uint k = owner(patches, job.patches, id, [](device const Patch &q) { return q.vertex0; }); device const Patch &p = patches[k]; uint i = id - p.vertex0, col = i % p.cols, row = i / p.cols; float3 n;
    if (row == 0) return;
    if (row == p.rows - 1) n = p.kind == 1 ? p.Z.xyz : p.E.xyz;
    else { uint a = p.vertex0 + row * p.cols; float3 u = float3(place[a + (col + 1) % p.cols]) - float3(place[a + (col + p.cols - 1) % p.cols]), v = float3(place[id + p.cols]) - float3(place[id - p.cols]); n = cross(u, v); }
    float l = length(n); normal[id] = packed_float3(l > 0 ? n / l : (p.kind == 1 ? p.Z.xyz : p.E.xyz));
}
/// Lifts each cell a little out of the skin.
kernel void pucker(constant Job &job [[buffer(2)]], device packed_float3 *place [[buffer(3)]], device const packed_float3 *normal [[buffer(4)]], device const float *bump [[buffer(6)]], device float4 *was [[buffer(8)]], uint id0 [[thread_position_in_grid]]) { uint id = id0 + job.zips; if (bump[id] > -1e8f) { float3 v = float3(normal[id]) * bump[id]; place[id] = packed_float3(float3(place[id]) + v); was[id].xyz += v; } }
kernel void knit(device const Patch *patches [[buffer(0)]], constant Job &job [[buffer(2)]], device packed_uint3 *corner [[buffer(3)]], device const float *bump [[buffer(6)]], uint id0 [[thread_position_in_grid]]) {
    uint id = id0 + job.zips;
    uint k = owner(patches, job.patches, id, [](device const Patch &q) { return q.tri0; }); device const Patch &p = patches[k]; uint i = id - p.tri0, cell = i / 2, col = cell % p.cols, row = cell / p.cols;
    uint a = p.vertex0 + row * p.cols + col, b = p.vertex0 + row * p.cols + (col + 1) % p.cols, c = a + p.cols, d = b + p.cols;
    uint3 t = i % 2 == 0 ? uint3(a, b, d) : uint3(a, d, c); if (bump[t.x] < -1e8f && bump[t.y] < -1e8f && bump[t.z] < -1e8f) t = uint3(a); corner[id] = packed_uint3(t);
}
