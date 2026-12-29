#include <metal_stdlib>
using namespace metal;
// The dividing skin. One closed sheet of cells; every cell knows only the cells it is linked to and what bumps into it.
// A half-edge h belongs to triangle h/3, starts at cell corner[h] and ends at corner[nxt(h)]; twin[h] is the same link seen from the other side.

struct Rules {
    uint cells, sides, table, step;
    float spring, bend, damp, push, reachR, top;          // stretch, bending, memory of speed, pushing apart and its reach, greatest speed
    float liftRim, curveRim, curveFloor, curveOuter, press; // pull of the rim outward, wished curvature per zone, pressure
    float starveAge, hLoss, mSpread, mLoss;                   // inhibitor and rim signal
    float gApex, gFloor, gRim, gWall, gBase;                // division rates (per step)
    float squeeze, slack;                                   // below this mean link length no division; above this always
    float threshold, across;                                // initiation; preference of wall divisions to go across the rim
    float feed, spend, flow, starve, wither, heal;          // food
    float wide, fade;                                     // veins
    float t0, t1, t2, t3, hold, crowd, lift0, calm;
};
struct Organ { float zone, rim, rimRate, vigour; uint gen, parent, links; float press, band, wall, grown, unused2; };        // radius of the central zone, distance from apex to rim, how fast the rim divides, pace of life; links: cells along the rim; press: how hard its walls are drawn together; band: how far from the apex new organs are born
constant uint RIM = 1, OUTER = 2, APEX = 4, WINDOW = 8;
static uint nxt(uint h) { return h % 3 == 2 ? h - 2 : h + 1; }
static uint prv(uint h) { return h % 3 == 0 ? h + 2 : h - 1; }
static uint hashOf(int3 c, uint mask) { uint3 u = uint3(c >> 2), w = uint3(c & 3); return (((u.x * 73856093u ^ u.y * 19349663u ^ u.z * 83492791u) << 6) | w.x | w.y << 2 | w.z << 4) & mask; }      // blocks of 4 x 4 x 4 lie together in memory
static uint mixr(uint s) { s = s * 747796405u + 2891336453u; s = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (s >> 22u) ^ s; }
static float rnd(uint a, uint b) { return float(mixr(mixr(a) ^ b * 0x9E3779B9u) >> 8) / 16777216.0f; }

kernel void clearTable(device uint *head [[buffer(0)]], uint i [[thread_position_in_grid]]) { head[i] = 0xffffffffu; }
kernel void fillTable(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device atomic_uint *head [[buffer(2)]], device uint *link [[buffer(3)]], device const uint *first [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    if (first[i] == 0xffffffffu) return;
    uint h = hashOf(int3(floor(x[i].xyz / r.reachR)), r.table - 1); link[i] = atomic_exchange_explicit(&head[h], i, memory_order_relaxed);
}
/// Normal of each cell and how far it lies from the middle of its neighbours.
kernel void bendPass(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *first [[buffer(4)]], device float4 *nrm [[buffer(5)]], device float4 *lap [[buffer(6)]], device const float4 *sig [[buffer(7)]], device const uint *flag [[buffer(8)]], device const uint *organ [[buffer(9)]], device const Organ *organs [[buffer(10)]], uint i [[thread_position_in_grid]]) {
    uint h0 = first[i]; if (h0 == 0xffffffffu) return; uint h = h0; float3 p = x[i].xyz, n = 0, m = 0; float len = 0; int c = 0; uint zone = flag[i] & 3u;
    do { float3 a = x[corner[nxt(h)]].xyz - p, b = x[corner[prv(h)]].xyz - p; n += cross(a, b); m += a; len += length(a); c++; h = twin[prv(h)]; } while (h != h0 && c < 32);
    float l = length(n); n = l > 1e-9f ? n / l : float3(0, 1, 0); nrm[i] = float4(n, l / 6);
    float grown = organs[organ[i]].grown, curve = zone == RIM ? mix(r.curveFloor, r.curveRim, grown) : zone == OUTER ? r.curveOuter : r.curveFloor; if (zone != RIM) curve = mix(curve, r.curveRim * 0.5f, grown * saturate(sig[i].y - 0.5f)); lap[i] = float4(m / c + n * curve * 0.25f, len / c);   // how far from the bend it wishes
}
kernel void movePass(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *first [[buffer(4)]], device const float4 *nrm [[buffer(5)]], device const float4 *lap [[buffer(6)]], device float4 *v [[buffer(7)]], device float4 *xo [[buffer(8)]], device const uint *head [[buffer(9)]], device const uint *link [[buffer(10)]], device const float4 *sig [[buffer(11)]], device const uint *flag [[buffer(12)]], device float4 *body [[buffer(13)]], device const uint *organ [[buffer(14)]], device const Organ *organs [[buffer(15)]], uint i [[thread_position_in_grid]]) {
    uint h0 = first[i]; if (h0 == 0xffffffffu) { xo[i] = x[i]; return; }
    float3 p = x[i].xyz, n = nrm[i].xyz, f = 0, ml = 0; uint ring[32]; int c = 0; uint h = h0; uint fl = flag[i], zone = fl & 3u; float grown = organs[organ[i]].grown;
    do { uint j = corner[nxt(h)]; ring[c++] = j; float3 d = x[j].xyz - p; float l = max(length(d), 1e-5f), e = l - 1, k = r.spring; if (zone == RIM && (flag[j] & 3u) == RIM) { e += (1 - r.t2) * grown; k *= mix(1.0f, r.t3, grown); } f += d / l * clamp(e, -0.6f, 1.0f) * k; ml += lap[j].xyz; h = twin[prv(h)]; } while (h != h0 && c < 32);
    f += r.bend * (lap[i].xyz - ml / c);
    // what comes near without being linked is pushed away; only the two faces of one veil hold on to each other
    int3 g = int3(floor(p / r.reachR)); float3 q = 0; float near = 0, beyond = 0;
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int w = -1; w <= 1; w++) { int3 gg = g + int3(w, y, z); uint j = head[hashOf(gg, r.table - 1)]; int guard = 0;
        while (j != 0xffffffffu && guard++ < 64) { float3 d = p - x[j].xyz; float l2 = dot(d, d); if (l2 < r.reachR * r.reachR && j != i && all(int3(floor(x[j].xyz / r.reachR)) == gg)) { bool mine = false; for (int k = 0; k < c; k++) if (ring[k] == j) { mine = true; break; }
                if (!mine) { float l = sqrt(max(l2, 1e-8f)), w8 = saturate((0.6f - dot(n, nrm[j].xyz)) * 1.5f); bool back = dot(n, nrm[j].xyz) < -0.5f && dot(d, n) > 0; float e = max(0.0f, 1 - l / 1.9f); if (back) { if (l > 1.9f) e = -r.hold; near += 1; beyond += body[j].z; } q += d / l * e * w8; } } j = link[j]; } }
    f += q * r.push; if (zone == RIM) { float links = organs[organ[i]].links; f += n * grown * mix(0.03f, r.liftRim, smoothstep(30.0f, 70.0f, links)) * min(1.0f, r.t1 / max(links, 1.0f)); }   // a young rim is lifted gently, so as not to disturb the order around the apex
    float3 u = (v[i].xyz + f) * r.damp; float s = length(u); if (s > r.top) u *= r.top / s; v[i] = float4(u, near > 0 ? beyond / near : 1); xo[i] = float4(p + u, x[i].w);
}
/// The straight way to a cell across the opposite side of a triangle, from a heart that lies `a` and `b` away from that side's ends; q: the cell, e: the other end.
static float reachAcross(float a, float b, float3 q, float3 e) {
    float L = max(length(e), 1e-4f), sx = (a * a - b * b + L * L) / (2 * L), yy = a * a - sx * sx; if (yy <= 0) return 1e5f; float sy = -sqrt(yy), px = dot(q, e) / L, py = sqrt(max(dot(q, q) - px * px, 0.0f)); if (py < 1e-3f) return 1e5f;
    float at = sx + (px - sx) * (-sy) / (py - sy); return at < 0 || at > L ? 1e5f : length(float2(px - sx, py - sy));
}
/// Signals wander from cell to cell. sig: x distance to the nearest rim of its own organ, y rim signal, z distance to the apex of its own organ, w food.
kernel void signalPass(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *first [[buffer(4)]], device const float4 *sig [[buffer(5)]], device float4 *so [[buffer(6)]], device const uint *flag [[buffer(7)]], device const uint *organ [[buffer(8)]], device float4 *body [[buffer(9)]], device const float4 *lap [[buffer(10)]], device const Organ *organs [[buffer(11)]], device const float2 *vein [[buffer(12)]], uint i [[thread_position_in_grid]]) {
    uint h0 = first[i]; if (h0 == 0xffffffffu) return; float4 s = sig[i]; float3 p = x[i].xyz; uint fl = flag[i], zone = fl & 3u, o = organ[i]; float2 a = 0; float food = 0, d = 1e4f, edge = 1e4f; int c = 0; uint h = h0;
    do { uint j = corner[nxt(h)], k = corner[prv(h)]; float4 t = sig[j]; a += t.xy; food += vein[j].y; c++;
        if (organ[j] == o) { float3 A = x[j].xyz, q = p - A; d = min(d, t.z + length(q)); edge = min(edge, t.x + length(q)); if (organ[k] == o) edge = min(edge, reachAcross(t.x, sig[k].x, q, x[k].xyz - A)); if (organ[k] == o) d = min(d, reachAcross(t.z, sig[k].z, q, x[k].xyz - A)); } h = twin[prv(h)]; } while (h != h0 && c < 32);
    s.y += r.mSpread * (a.y / c - s.y) - r.mLoss * s.y; s.z = (fl & APEX) ? 0 : d; s.x = zone == RIM ? 0 : edge;
    if (zone == RIM) s.y = 1;
    // growth towards the next division
    float4 b = body[i]; float len = lap[i].w; if (b.z < 0.5f) b.x = 0; Organ g = organs[o]; float rate = 0;
    if (zone == 0) rate = g.zone <= 0 ? 0 : mix(r.gApex, r.gFloor, smoothstep(1.1f, 1.7f, s.z / max(g.zone, 5.0f))) * (1 - smoothstep(0.7f, 1.0f, s.z / r.wide)); else if (zone == RIM) rate = g.rimRate; else rate = r.gBase * g.vigour;
    if (zone != RIM) rate += r.gWall * s.y * g.vigour;
    rate *= smoothstep(r.squeeze, 1.0f, len) * (0.5f + 0.5f * saturate(food / c)); if (zone != RIM) rate += r.t0 * saturate((len - r.slack) * 5) * max(g.vigour, 0.02f);
    b.x += rate * (0.7f + 0.6f * rnd(i, r.step)); b.y += 1; b.w = mix(b.w, rate * 1000, 0.02f); body[i] = b; so[i] = s;
}
/// Food and the ways it takes. Every cell gives what it has to the neighbour on its cheapest way to the nearest heart; ways that carry much become cheaper, so veins form, and part, by themselves.
/// Windows are born on the lining just behind the advancing rim, each where its elder sisters' signals are weakest, so they stand in spirals. They open as they age, but not where much food passes.
/// chem: x distance to the nearest window's heart, y age of that window, z cost of the way to the heart, w what flows through. vein: x flow remembered, y food.
/// Half the width of a veil at the way s from its heart, as the law of the rim makes it: 1/phi in the cup, 2/phi beyond. The one measure of size for everything that sits on a veil.
static float girth(float s) { return s < 14 ? 2 * pow(max(s, 0.5f) * 0.5f, 0.618f) : 6.65f * pow(s / 14, 1.236f); }
kernel void carryPass(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *first [[buffer(4)]], device const float4 *chem [[buffer(5)]], device float4 *co [[buffer(6)]], device uint *to [[buffer(7)]], device const uint *before [[buffer(8)]], device float2 *vein [[buffer(9)]], device const float4 *sig [[buffer(10)]], device float4 *body [[buffer(11)]], device const uint *flag [[buffer(12)]], device const float4 *speed [[buffer(13)]], uint i [[thread_position_in_grid]]) {
    uint h0 = first[i]; if (h0 == 0xffffffffu) return; float4 a = chem[i]; float2 m = float2(1e3f, 0), V = vein[i]; float way = 1e6f, flow = 1, food = 0, given = 0; uint best = 0xffffffffu; int c = 0; uint h = h0; float3 p = x[i].xyz; float mine = sqrt(max(V.x, 0.0f));
    do { uint j = corner[nxt(h)], k = corner[prv(h)]; float4 q = chem[j], z = chem[k]; float3 A = x[j].xyz; float s = min(q.x + distance(A, p), reachAcross(q.x, z.x, p - A, x[k].xyz - A)); if (s < m.x) m = float2(s, q.y); float l = distance(x[j].xyz, p) / (1 + r.fade * (mine + sqrt(max(vein[j].x, 0.0f)))) * (body[j].z < 0.5f ? 8.0f : 1.0f); if (q.z + l < way) { way = q.z + l; best = j; } if (before[j] == i) flow += q.w; food += vein[j].y; given += max(0.0f, 0.5f - body[j].z); c++; h = twin[prv(h)]; } while (h != h0 && c < 32);
    if (flag[i] & APEX) { way = 0; best = 0xffffffffu; } to[i] = best; V.x += (min(flow, 1e6f) - V.x) * 0.004f;
    float rich = smoothstep(r.starve * 0.5f, r.starve * 2, V.x); V.y += r.flow * (food / c - V.y) + 0.02f * given + r.feed * rich * (1 - V.y) + 0.05f * sig[i].y * (1 - V.y) - r.spend * V.y; vein[i] = V;
    uint zone = flag[i] & 3u; if (flag[i] & WINDOW) m = float2(0, a.y + 1); if (zone != 0) m.x = 1e3f;
    float open = r.wither * girth(sig[i].z) * smoothstep(0.0f, 1.0f, m.y / r.starveAge) * (1 - 0.55f * rich) - 0.6f, want = saturate(0.5f + (m.x - open) * 0.4f); if (zone == OUTER) want = saturate(speed[i].w); if (zone == RIM) want = 1;
    body[i].z += (want - body[i].z) * r.heal; co[i] = float4(m, way, min(flow, 1e6f));
}
struct Lists { atomic_uint splits, flips, buds, thick; };
/// Which cells divide, and along which link; where a new organ may begin.
kernel void divideMarks(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *first [[buffer(4)]], device const float4 *sig [[buffer(5)]], device const uint *flag [[buffer(6)]], device const uint *organ [[buffer(7)]], device float4 *body [[buffer(8)]], device const Organ *organs [[buffer(9)]], device Lists &n [[buffer(10)]], device uint *splits [[buffer(11)]], device uint2 *buds [[buffer(12)]], device atomic_uint *rimAt [[buffer(13)]], device uint *thick [[buffer(14)]], device const float4 *chem [[buffer(15)]], uint i [[thread_position_in_grid]]) {
    uint h0 = first[i]; if (h0 == 0xffffffffu) return; uint fl = flag[i], zone = fl & 3u, o = organ[i]; float4 s = sig[i];
    if (zone == RIM) { atomic_fetch_add_explicit(&rimAt[2 * o], uint(clamp(s.z, 0.0f, 4e3f) * 10), memory_order_relaxed); atomic_fetch_add_explicit(&rimAt[2 * o + 1], 1, memory_order_relaxed);
        int mates = 0, c = 0; uint h = h0; do { mates += (flag[corner[nxt(h)]] & 3u) == RIM; c++; h = twin[prv(h)]; } while (h != h0 && c < 32); if (mates != 2) { uint k = atomic_fetch_add_explicit(&n.thick, 1, memory_order_relaxed); if (k < 262144) thick[k] = i; } }
    Organ g = organs[o];
    if (zone == 0 && (g.band > 0 ? s.z > g.band && s.z < g.band + 1.2f : g.band < 0 && s.x > -g.band && s.x < 1.2f - g.band && s.z > 5)) { uint k = atomic_fetch_add_explicit(&n.buds, 1, memory_order_relaxed); if (k < 262144) buds[k] = uint2(i, o); }
    if (zone == 0 && o > 0 && s.x > r.hLoss * (1 + 0.04f * s.z) && s.z > 2.5f && chem[i].x > 0.28f * girth(s.z)) { uint k = atomic_fetch_add_explicit(&n.buds, 1, memory_order_relaxed); if (k < 262144) buds[k] = uint2(i, o | 0x80000000u); }
    if (body[i].x >= 1) { float best = -1; uint pick = h0, h = h0; int c = 0; float3 p = x[i].xyz;
        do { uint j = corner[nxt(h)]; float l = distance(x[j].xyz, p); bool along = zone == RIM && (flag[j] & 3u) == RIM && organ[j] == o; if (zone == RIM) l *= along ? 4 : 1; else { float dm = abs(sig[j].y - s.y); l *= 1 + r.across * min(dm * 4, 1.0f); if ((flag[j] & 3u) == RIM) l *= 0.8f; } l *= 0.95f + 0.1f * rnd(h, r.step); if (l > best) { best = l; pick = h; } c++; h = twin[prv(h)]; } while (h != h0 && c < 32);
        uint k = atomic_fetch_add_explicit(&n.splits, 1, memory_order_relaxed); if (k < 1048576) { splits[k] = pick; body[i].x = 0; } }
}
kernel void flipMarks(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *flag [[buffer(4)]], device Lists &n [[buffer(5)]], device uint *flips [[buffer(6)]], uint h [[thread_position_in_grid]]) {
    uint t = twin[h]; if (t == 0xffffffffu || h > t) return; uint a = corner[h], b = corner[nxt(h)], c = corner[prv(h)], d = corner[prv(t)]; if (a == b) return; if ((flag[a] & 3u) == RIM && (flag[b] & 3u) == RIM) return;
    float3 A = x[a].xyz, B = x[b].xyz, C = x[c].xyz, D = x[d].xyz; float3 u = normalize(A - C), v = normalize(B - C), w = normalize(A - D), z = normalize(B - D);
    float s = acos(clamp(dot(u, v), -1.0f, 1.0f)) + acos(clamp(dot(w, z), -1.0f, 1.0f)); if (s < 3.14159f + 0.12f) return; if (dot(normalize(cross(B - A, C - A)), normalize(cross(A - B, D - B))) < 0.2f) return;
    uint k = atomic_fetch_add_explicit(&n.flips, 1, memory_order_relaxed); if (k < 4194304) flips[k] = h;
}
/// The skin as light sees it: an outer and an inner face, as far apart as the cell is thick; closed where cells have thinned to nothing.
struct Look { float thick, show, veinThick, vein, glow, wander, unused0, unused1; };
static float alive(float life) { return life - 0.5f; }
kernel void clothe(constant Rules &r [[buffer(0)]], device const float4 *x [[buffer(1)]], device const uint *corner [[buffer(2)]], device const uint *twin [[buffer(3)]], device const uint *first [[buffer(4)]], device const float4 *nrm [[buffer(5)]], device const float4 *sig [[buffer(6)]], device const float4 *body [[buffer(7)]], device const uint *flag [[buffer(8)]], device packed_float3 *P [[buffer(9)]], device packed_float3 *N [[buffer(10)]], device float4 *F [[buffer(11)]], device float4 *G [[buffer(12)]], constant Look &k [[buffer(13)]], device const float2 *vein [[buffer(14)]], uint i [[thread_position_in_grid]]) {
    uint h0 = first[i]; if (h0 == 0xffffffffu) { P[2 * i] = P[2 * i + 1] = packed_float3(0); N[2 * i] = N[2 * i + 1] = packed_float3(0, 1, 0); return; }
    float3 n = nrm[i].xyz * 2, p = x[i].xyz, q = 0; int c = 0; uint h = h0; float me = alive(body[i].z), v = 0; float w = 0;
    do { uint j = corner[nxt(h)]; n += nrm[j].xyz; float a = alive(body[j].z); if (me <= 0 && a > 0) { q += mix(p, x[j].xyz, me / (me - a)); w += 1; } v += pow(vein[j].x, k.vein); c++; h = twin[prv(h)]; } while (h != h0 && c < 32);
    n = normalize(n); if (w > 0) p = q / w; float own = pow(vein[i].x, k.vein), way = me <= 0 ? 0 : mix(own, v / c, 0.5f);       // Murray: a vessel's width follows a root of its flow
    float t = me <= 0 ? 0 : (k.thick + k.veinThick * way) * smoothstep(0.0f, 0.35f, me); P[2 * i] = p + n * t * 0.5f; P[2 * i + 1] = p - n * t * 0.5f; N[2 * i] = n; N[2 * i + 1] = -n;
    float young = exp(-body[i].y / 2500), act = saturate(body[i].w / 4), deep = saturate(way * 0.12f); float3 flesh = mix(float3(0.95f, 0.81f, 0.66f), float3(0.97f, 0.91f, 0.84f), young); flesh = mix(flesh, float3(0.90f, 0.46f, 0.20f), deep); float4 f = float4(flesh, k.wander), e = float4(float3(1.0f, 0.40f, 0.12f) * (act * 0.02f + saturate(way * 0.1f) * 0.02f) * k.glow, 0.5f);
    if (k.show > 0) { uint z = flag[i] & 3u; f.rgb = z == 1 ? float3(0.95f, 0.2f, 0.05f) : z == 2 ? float3(0.3f, 0.35f, 0.4f) : float3(0.9f, 0.85f, 0.7f); if (flag[i] & 4u) f.rgb = float3(0.1f, 0.9f, 0.1f); f.w = 0.05f; }
    F[2 * i] = F[2 * i + 1] = f; G[2 * i] = G[2 * i + 1] = e;
}
/// For the eye only: the line where living skin ends is drawn between the cells, so threads one cell wide are left out.
kernel void soften(device const float4 *a [[buffer(1)]], device float4 *b [[buffer(2)]], device const uint *corner [[buffer(3)]], device const uint *twin [[buffer(4)]], device const uint *first [[buffer(5)]], uint i [[thread_position_in_grid]]) {
    b[i] = a[i]; uint h0 = first[i]; if (h0 == 0xffffffffu) return; uint h = h0; float s = 0; int c = 0; do { s += a[corner[nxt(h)]].z > 0.5f; c++; h = twin[prv(h)]; } while (h != h0 && c < 32); s /= c; if (a[i].z > 0.5f && s < 0.45f) b[i].z = 0;
}
/// The points on the edge of a window form a closed thread; it is drawn a little tighter, as an edge under tension is.
kernel void tighten(device const packed_float3 *P [[buffer(1)]], device packed_float3 *Q [[buffer(2)]], device const float4 *life [[buffer(3)]], device const uint *corner [[buffer(4)]], device const uint *twin [[buffer(5)]], device const uint *first [[buffer(6)]], uint i [[thread_position_in_grid]]) {
    Q[2 * i] = P[2 * i]; Q[2 * i + 1] = P[2 * i + 1]; uint h0 = first[i]; if (h0 == 0xffffffffu || life[i].z > 0.5f) return; uint ring[32], h = h0; int c = 0; do { ring[c++] = corner[nxt(h)]; h = twin[prv(h)]; } while (h != h0 && c < 32);
    float3 s = 0; int w = 0; for (int k = 0; k < c; k++) { uint j = ring[k]; if (life[j].z <= 0.5f && (life[ring[(k + 1) % c]].z > 0.5f || life[ring[(k + c - 1) % c]].z > 0.5f)) { s += float3(P[2 * j]); w++; } } if (w > 1) { float3 p = mix(float3(P[2 * i]), s / w, 0.4f); Q[2 * i] = p; Q[2 * i + 1] = p; }
}
kernel void sew(device const uint *corner [[buffer(0)]], device uint *C [[buffer(1)]], device const float4 *body [[buffer(2)]], uint t [[thread_position_in_grid]]) { uint a = corner[3 * t], b = corner[3 * t + 1], c = corner[3 * t + 2]; device uint *o = C + 6 * t; if (max(body[a].z, max(body[b].z, body[c].z)) <= 0.5f) { for (int k = 0; k < 6; k++) o[k] = 0; return; } o[0] = 2 * a; o[1] = 2 * b; o[2] = 2 * c; o[3] = 2 * a + 1; o[4] = 2 * c + 1; o[5] = 2 * b + 1; }
/// Cuts every triangle in four, the new points lifted onto the curve that the normals at the ends of each side describe. The two faces of a veil stay sewn: n and -n lift alike.
/// A cell is a point of the mesh, so half way between two cells stands the wall between them: `wall.x` is how plainly it shows, `wall.y` which cut this is (0 the first).
kernel void refine(device const packed_float3 *P [[buffer(0)]], device const packed_float3 *N [[buffer(1)]], device const float4 *F [[buffer(2)]], device const float4 *G [[buffer(3)]], device const uint *C [[buffer(4)]], device packed_float3 *p [[buffer(5)]], device packed_float3 *n [[buffer(6)]], device float4 *f [[buffer(7)]], device float4 *g [[buffer(8)]], device uint *c [[buffer(9)]], constant float2 &wall [[buffer(10)]], uint t [[thread_position_in_grid]]) {
    uint q[3] = { C[3 * t], C[3 * t + 1], C[3 * t + 2] }, b = 6 * t; device uint *o = c + 12 * t; if (q[0] == q[1]) { for (int k = 0; k < 12; k++) o[k] = 0; for (int k = 0; k < 6; k++) { p[b + k] = P[q[0]]; n[b + k] = N[q[0]]; f[b + k] = F[q[0]]; g[b + k] = G[q[0]]; } return; }
    int heart = wall.y == 1 && (t & 3) < 3 ? int(t & 3) : -1;
    for (int k = 0; k < 3; k++) { uint i = q[k], j = q[(k + 1) % 3]; p[b + k] = P[i]; n[b + k] = N[i]; f[b + k] = F[i]; g[b + k] = G[i];
        float3 A = P[i], B = P[j], u = N[i], v = N[j], m = (A + B) * 0.5f, w = (B - A) * 0.5f, lift = (v * dot(w, v) - u * dot(w, u)) * 0.25f; float top = 0.25f * length(w); lift *= min(1.0f, top / max(length(lift), 1e-6f)); float3 s = u + v, e = length(s) > 0.1f ? normalize(s) : u; float4 flesh = (F[i] + F[j]) * 0.5f, glow = (G[i] + G[j]) * 0.5f;
        if (wall.y == 0) { flesh.rgb *= max(mix(float3(1), float3(0.78f, 0.60f, 0.42f), wall.x), 0.02f); glow.rgb *= max(0.0f, 1 - 0.6f * wall.x); }
        if (heart == k) e = normalize(e + normalize(w) * 0.45f * wall.x); else if (heart == (k + 1) % 3) e = normalize(e - normalize(w) * 0.45f * wall.x);
        p[b + 3 + k] = m + lift; n[b + 3 + k] = e; f[b + 3 + k] = flesh; g[b + 3 + k] = glow; }
    uint r[12] = { 0, 3, 5, 3, 1, 4, 5, 4, 2, 3, 4, 5 }; for (int k = 0; k < 12; k++) o[k] = b + r[k];
}
