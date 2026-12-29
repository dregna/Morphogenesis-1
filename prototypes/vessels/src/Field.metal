#include <metal_stdlib>
using namespace metal;
// The form of the body at any point, from the chambers (hollow) and the vessels (tubes in the walls between them).
// Everything is measured against the size of the chamber it belongs to, so the body looks the same at every scale. The eye is always at the origin.

struct Room { float4 ball, axis, side; float4 life; int parent, depth, unused0, unused1; };      // centre, radius | axis, radius of the mouth | zero of azimuth, wall flow in this tick | health, burn, push, beat
struct World { float grain, thick, fillet, shell; int rooms; uint mask; int lmin, lmax; uint smask; int smin, smax; float ring, near, wide, flux, end, reach, relief; float lipped, rind, beats, unused2; };
struct Seg { float4 a, b; float4 life; };      // two ends with radii | light given off, health, spacing of the net, flow
static uint stir(uint s) { s = s * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
/// Space is kept in cells of many sizes at once: each thing lies in cells of about its own size. A cell's place in the table is a scramble of its number; `sign` tells apart cells that fall on the same place.
static uint cellAt(int3 c, int level, uint mask) { int3 b = c >> 2; uint h = stir(uint(b.x) * 73856093u ^ uint(b.y) * 19349663u ^ uint(b.z) * 83492791u ^ uint(level + 64) * 2971215073u); return ((h & (mask >> 6)) << 6) | uint(c.x & 3) | uint((c.y & 3) << 2) | uint((c.z & 3) << 4); }
static uint signOf(int3 c, int level) { return stir(uint(c.x) * 2654435761u + stir(uint(c.y) * 2246822519u + stir(uint(c.z) * 3266489917u + uint(level + 64)))); }
static float sizeOf(int level) { return ldexp(1.0f, level); }
static int levelOf(float s) { return int(floor(log2(s))); }

static float2 rod(float3 x, float4 a, float4 b) { float3 u = b.xyz - a.xyz, v = x - a.xyz; float h = saturate(dot(v, u) / max(dot(u, u), 1e-20f)); return float2(length(v - u * h) - mix(a.w, b.w, h), h); }

struct Wall { float d, gap, t, f; int a, b; float3 n; float rim, fit; };      // distance to the wall's skin | to its middle | half thickness | size of the forms here | the two chambers it parts (-1: the outside) | way to the middle | distance to the lip of a mouth
constant int NEAR = 10; constant float FAR = 0.7f;       // a chamber matters up to FAR times its own radius from its skin
#define ROOMS constant World &w [[buffer(0)]], device const Room *room [[buffer(1)]], device const uint *rstart [[buffer(2)]], device const uint2 *rlist [[buffer(3)]]
static Wall wallAt(float3 x, constant World &w, device const Room *room, device const uint *rstart, device const uint2 *rlist) {
    Wall o; o.d = 1e3; o.gap = 1e3; o.a = o.b = -1; o.n = 0; o.t = 1e-3; o.f = 1; o.rim = 1e3; o.fit = 1; int id[NEAR]; float D[NEAR]; for (int i = 0; i < NEAR; i++) { id[i] = -1; D[i] = 1e6; } float sw = 0, sr = 0, sh = 0;
    for (int l = w.lmin; l <= w.lmax; l++) { int3 c = int3(floor(x / sizeOf(l))); uint at = cellAt(c, l, w.mask), from = rstart[at], to = rstart[at + 1]; if (from == to) continue; uint sg = signOf(c, l);
        for (uint i = from; i < to; i++) { if (rlist[i].y != sg) continue; int k = rlist[i].x; float4 B = room[k].ball; float d = distance(x, B.xyz) - B.w; if (d >= FAR * B.w) continue; float q = min(1 - d / (FAR * B.w), 1.0f); q *= q; sw += q; sr += q / B.w; sh += q * room[k].life.x;
            if (d >= D[NEAR - 1]) continue; int j = NEAR - 1; while (j > 0 && D[j - 1] > d) { D[j] = D[j - 1]; id[j] = id[j - 1]; j--; } D[j] = d; id[j] = k; } }
    o.a = id[0]; if (o.a < 0) return o; float f = sw / sr; o.f = f; o.fit = sh / sw; float t = max(w.thick * f, w.grain * length(x)); o.t = t; float k = min(0.8f * t + w.fillet * f, 6 * t), top = exp(-4.0f), e = 0; float3 ua = normalize(x - room[o.a].ball.xyz + 1e-12f), nn = 0; float gap = 1e3;
    float ks = w.relief * f, es = 0; float3 us = 0; for (int i = 0; i < NEAR && id[i] >= 0; i++) { float q = exp(-(D[i] - D[0]) / ks); if (q < 1e-3f) break; es += q; us += q * normalize(x - room[id[i]].ball.xyz + 1e-12f); }
    float ls = length(us / es), so = (w.shell * f - D[0] + ks * log(es)) / max(ls, 0.5f); { float g = abs(so); gap = g; nn = (so > 0 ? us : -us) / max(length(us), 1e-12f); e += max(exp(-(g - w.rind * t) / k) - top, 0.0f); }        // the outer skin: a smooth envelope, with no crevices between neighbours; it is thicker than the walls inside
    for (int i = 1; i < NEAR && id[i] >= 0; i++) { float h = D[i] - D[0]; if (h > 12 * k + 2 * f) break; float3 u = normalize(x - room[id[i]].ball.xyz + 1e-12f) - ua; float m = max(length(u), 0.6f), g = h / m; float3 un = -u / m; int pi = room[id[i]].parent, pa = room[o.a].parent;
        if (pi == o.a || pa == id[i]) { device const Room &q = room[pi == o.a ? id[i] : o.a]; float3 v = x - q.ball.xyz, ax = q.axis.xyz, r = v - ax * dot(v, ax); float rho = length(r), mw = max(q.axis.w - 3 * w.grain * length(x), 0.0f), in = mw - rho; float lip = sqrt(g * g + in * in); if (mw > 1e-3f * q.ball.w) o.rim = min(o.rim, lip); if (in > 0) { un = (un * g + r / max(rho, 1e-12f) * in) / max(lip, 1e-12f); g = lip; } }
        if (g < gap) { gap = g; o.b = id[i]; nn = un; } float reach = D[i] / (FAR * room[id[i]].ball.w); e += (1 - smoothstep(0.35f, 0.95f, reach)) * max(exp(-g / k) - top, 0.0f); }       // a chamber fades in as one comes near it: without this its wall began with a step, which stood in the light as a dark fold
    float lipT = 1 + w.lipped * exp(-o.rim * o.rim / (9 * t * t)); o.gap = gap; o.n = nn; o.t = t * lipT; o.d = -k * log(e + top) - o.t; return o;
}
/// Puts each chamber into the cells where it matters.
static void span(float4 b, thread int &l, thread int3 &lo, thread int3 &hi) { l = levelOf(b.w); float s = sizeOf(l), m = b.w * (1 + FAR); lo = int3(floor((b.xyz - m) / s)); hi = int3(floor((b.xyz + m) / s)); }
static bool touches(float4 b, int3 c, float s) { float3 q = clamp(b.xyz, float3(c) * s, float3(c + 1) * s); return distance(q, b.xyz) < b.w * (1 + FAR); }
kernel void roomCount(constant World &w [[buffer(0)]], device const Room *room [[buffer(1)]], device atomic_uint *n [[buffer(2)]], uint id [[thread_position_in_grid]]) { float4 b = room[id].ball; if (room[id].life.z <= 0) return; int l; int3 lo, hi; span(b, l, lo, hi); float s = sizeOf(l); for (int z = lo.z; z <= hi.z; z++) for (int y = lo.y; y <= hi.y; y++) for (int x = lo.x; x <= hi.x; x++) { int3 c(x, y, z); if (touches(b, c, s)) atomic_fetch_add_explicit(&n[cellAt(c, l, w.mask)], 1, memory_order_relaxed); } }
kernel void roomFill(constant World &w [[buffer(0)]], device const Room *room [[buffer(1)]], device const uint *start [[buffer(2)]], device atomic_uint *used [[buffer(3)]], device uint2 *list [[buffer(4)]], uint id [[thread_position_in_grid]]) { float4 b = room[id].ball; if (room[id].life.z <= 0) return; int l; int3 lo, hi; span(b, l, lo, hi); float s = sizeOf(l); for (int z = lo.z; z <= hi.z; z++) for (int y = lo.y; y <= hi.y; y++) for (int x = lo.x; x <= hi.x; x++) { int3 c(x, y, z); if (!touches(b, c, s)) continue; uint at = cellAt(c, l, w.mask); list[start[at] + atomic_fetch_add_explicit(&used[at], 1, memory_order_relaxed)] = uint2(id, signOf(c, l)); } }
kernel void clear(device uint *a [[buffer(0)]], uint id [[thread_position_in_grid]]) { a[id] = 0; }

// ---- how the wall moves with the chambers (the same law as in Chambers.swift)
static float pitchOf(float t, constant World &w) { return w.near + (w.wide - w.near) * smoothstep(w.ring * 0.6f, 1.35f, t); }
static float flowOf(float t, constant World &w) { float a = max(t, w.ring), p = pitchOf(a, w), v = w.flux * 0.87f * p * p / (6.2831853f * max(sin(a), 0.2f)); return t < w.ring ? v * t / w.ring : v; }
/// Where a piece of chamber k's wall goes in this tick. `own`: it is her own wall, which flows; else it only goes along.
static float3 carried(float3 x, device const Room &p, device const Room &q, bool own, constant World &w) {
    float3 v = x - p.ball.xyz, u = cross(p.axis.xyz, p.side.xyz); float3 l = float3(dot(v, p.side.xyz), dot(v, u), dot(v, p.axis.xyz)) * (q.ball.w / p.ball.w);
    if (own && q.side.w > 0) { float r = length(l), s = length(l.xy), t = atan2(s, l.z), n = min(t + flowOf(t, w) * q.side.w * (1 - smoothstep(2.2f, 2.9f, t)), 3.1f); float2 d = l.xy / max(s, 1e-12f); l = float3(d * sin(n), cos(n)) * r; }
    return q.ball.xyz + q.side.xyz * l.x + cross(q.axis.xyz, q.side.xyz) * l.y + q.axis.xyz * l.z;
}
