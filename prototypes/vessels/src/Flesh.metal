// From the field to a skin of triangles: surface nets on a grid that follows the eye, so a triangle is as fine near as far.

struct Grid { float4 eye, right, up, ahead; int4 bricks; float step, near, margin, eps; };     // step: angle of one cell (as a tangent); bricks of 8 x 8 x 8. eye.w = 1: a plain box instead, corner at eye, cells of `step`
static float3 spot(constant Grid &g, float3 c) { if (g.eye.w > 0.5f) return g.eye.xyz + c * g.step; float2 t = (c.xy - float2(g.bricks.xy) * 4) * g.step; float z = g.near * exp(c.z * g.step); return g.eye.xyz + z * (g.ahead.xyz + g.right.xyz * t.x + g.up.xyz * t.y); }
static float grain(constant Grid &g, float z) { return g.eye.w > 0.5f ? g.step : g.near * exp(z * g.step) * g.step; }

struct Point { float d; float away; float vessel; float light; float health; float radius; float t; float f; };
#define BODY constant World &w [[buffer(1)]], device const Room *room [[buffer(2)]], device const uint *rstart [[buffer(3)]], device const uint2 *rlist [[buffer(4)]], device const uint *vstart [[buffer(5)]], device const uint2 *vlist [[buffer(6)]], device const Seg *seg [[buffer(7)]]
#define AT(x) bodyAt(x, w, room, rstart, rlist, vstart, vlist, seg)
/// The whole body at x: the wall, thinned where it is starved, with the vessels in it.
static Point bodyIn(Wall m, float3 x, constant World &w, device const uint *vstart, device const uint2 *vlist, device const Seg *seg) {
    Point p; p.f = m.f; p.t = m.t; p.vessel = 0; p.away = 1e3f; p.light = 0; p.health = 0; p.radius = 0; p.d = m.d; if (m.a < 0 || min(m.gap, m.d) > 40 * m.t) { p.d = max(m.d, m.t); return p; }
    float best = 1e6f, r = 1e-3f * m.f, own = 0; float2 sum = 0; float sw = 0, near = 1e3, ex = 0, k = 0.25f * m.t;
    for (int l = w.smin; l <= w.smax; l++) { float cs = sizeOf(l); int3 c = int3(floor(x / cs)); uint at = cellAt(c, l, w.smask), from = vstart[at], to = vstart[at + 1]; if (from == to) continue; uint sg = signOf(c, l);
        for (uint i = from; i < to; i++) { if (vlist[i].y != sg) continue; device const Seg &s = seg[vlist[i].x]; float2 q = rod(x, s.a, s.b); float rr = mix(s.a.w, s.b.w, q.y); if (q.x < best) { best = q.x; r = rr; own = s.life.z; } float e = max(q.x, 0.0f) / (0.75f * s.life.z), hold_ = max(max(s.a.w, s.b.w) * 1.6f, w.reach * s.life.z), we = (exp(-e * e) + 1e-6f) * (1 - smoothstep(0.6f, 0.98f, (q.x + rr) / hold_));      // fades out before the end of the cells it is kept in
            sum += s.life.xy * we; sw += we; near = min(near, max(q.x, 0.0f) / (s.life.z * (0.25f + 0.75f * smoothstep(0.0f, 0.9f, s.life.y)))); if (q.x < 6 * k) ex += exp(-max(q.x, -8 * k) / k); } }
    if (sw <= 0) { p.d = max(m.d, m.t); return p; } sum /= sw; p.health = sum.y; p.light = sum.x; (void)own; sum.y = max(sum.y, m.fit);       // a wall opens only where its chamber starves, not where its first vessels are still young
    float v = best; if (ex > 0 && best > -7 * k) v = max(-k * log(ex), best - 1.5f * k);
    float open = w.reach * 0.82f * smoothstep(0.02f, 0.80f, sum.y), t = m.d + m.t * (0.25f * (1 - sum.y) + 3 * smoothstep(open * 0.80f, open, near) * (1 - smoothstep(0.55f, 0.85f, sum.y)));                 // no wall without the net that feeds it: a starved wall thins, and opens in the middle of each mesh
    float b = clamp(0.9f * r, 0.1f * m.t, 3 * m.t), h = saturate(0.5f + 0.5f * (t - v) / b); p.d = mix(t, v, h) - b * h * (1 - h); p.away = v; p.vessel = v < 0 ? 1.0f : exp(-v / (0.5f * r + 0.6f * m.t)) * smoothstep(0.0f, 0.5f * m.t, r); p.radius = r;
    if (m.d > 3 * m.t + 4 * r) p.d = max(p.d, 0.2f * m.t);                         // nothing stands away from the wall
    return p;
}
static Point bodyAt(float3 x, constant World &w, device const Room *room, device const uint *rstart, device const uint2 *rlist, device const uint *vstart, device const uint2 *vlist, device const Seg *seg) { return bodyIn(wallAt(x, w, room, rstart, rlist), x, w, vstart, vlist, seg); }

/// Bricks the skin may pass through: 1. Others: 0 hollow, 2 solid.
kernel void bricks(constant Grid &g [[buffer(0)]], BODY, device uint *flag [[buffer(8)]], uint id [[thread_position_in_grid]]) {
    int3 n = g.bricks.xyz, c = int3(id % n.x, (id / n.x) % n.y, id / (n.x * n.y)); float3 x = spot(g, float3(c * 8) + 4), q = spot(g, float3(c * 8 + 8) + 0.5f); float hd = distance(x, q);
    Wall m = wallAt(x, w, room, rstart, rlist); flag[id] = min(m.gap, m.d) < 1.1f * hd + m.t * 4 + g.margin * length(x) ? 1 : 0;
}
kernel void gather(device const uint *flag [[buffer(0)]], device const uint *start [[buffer(1)]], device uint *brick [[buffer(2)]], device uint *slot [[buffer(3)]], uint id [[thread_position_in_grid]]) { if (flag[id] == 1) { brick[start[id]] = id; slot[id] = start[id]; } else slot[id] = flag[id] == 2 ? 0xFFFFFFFEu : 0xFFFFFFFFu; }
static int3 place(constant Grid &g, uint b) { int3 n = g.bricks.xyz; return int3(b % n.x, (b / n.x) % n.y, b / (n.x * n.y)); }
/// The same question for each eighth of a brick, so that air is not measured point by point.
kernel void sift(constant Grid &g [[buffer(0)]], BODY, device const uint *brick [[buffer(8)]], device uchar *near [[buffer(9)]], constant uint &first [[buffer(20)]], uint id [[thread_position_in_grid]]) { id += first;
    int3 c = place(g, brick[id >> 3]) * 8 + int3(id & 1, (id >> 1) & 1, (id >> 2) & 1) * 4; float3 x = spot(g, float3(c) + 1.5f); float hd = distance(x, spot(g, float3(c) + 3.0f)); Wall m = wallAt(x, w, room, rstart, rlist); near[id] = min(m.gap, m.d) < 1.35f * hd + m.t * 4 + 0.75f * g.margin * length(x) ? 1 : 0;
}
kernel void measure(constant Grid &g [[buffer(0)]], BODY, device const uint *brick [[buffer(8)]], device half *value [[buffer(9)]], device const uchar *near [[buffer(10)]], constant uint &first [[buffer(20)]], uint id [[thread_position_in_grid]]) { id += first;
    int3 i = int3(id & 7, (id >> 3) & 7, (id >> 6) & 7); if (!near[(id >> 9) * 8 + (i.x >> 2) + (i.y >> 2) * 2 + (i.z >> 2) * 4]) { value[id] = 50; return; } int3 b = place(g, brick[id >> 9]), c = b * 8 + i; float d; if (any(c == 0) || any(c == g.bricks.xyz * 8 - 1)) d = 1; else d = AT(spot(g, float3(c))).d / grain(g, c.z); value[id] = half(clamp(d, -50.0f, 50.0f));
}
static float valueAt(int3 c, constant Grid &g, device const uint *slot, device const half *value) { int3 b = c >> 3; if (any(b < 0) || any(b >= g.bricks.xyz)) return 8; uint s = slot[b.x + g.bricks.x * (b.y + g.bricks.y * b.z)]; if (s >= 0xFFFFFFFEu) return s == 0xFFFFFFFEu ? -8 : 8; int3 i = c & 7; return value[s * 512 + i.x + 8 * (i.y + 8 * i.z)]; }
/// One corner of the skin for each cell the surface crosses. First pass (count only), second pass writes.
static bool corners(int3 c, uint s, constant Grid &g, device const uint *slot, device const half *value, thread float *v) { int3 i = c & 7; bool in = false, out = false; for (int k = 0; k < 8; k++) { int3 o = int3(k & 1, (k >> 1) & 1, k >> 2), j = i + o; v[k] = all(j < 8) ? float(value[s * 512 + j.x + 8 * (j.y + 8 * j.z)]) : valueAt(c + o, g, slot, value); if (v[k] < 0) in = true; else out = true; } return in && out; }
kernel void countCorners(constant Grid &g [[buffer(0)]], device const uint *brick [[buffer(1)]], device const uint *slot [[buffer(2)]], device const half *value [[buffer(3)]], device uint *start [[buffer(4)]], uint id [[thread_position_in_grid]]) { int3 c = place(g, brick[id >> 9]) * 8 + int3(id & 7, (id >> 3) & 7, (id >> 6) & 7); float v[8]; start[id] = corners(c, id >> 9, g, slot, value, v) ? 1 : 0; }
/// Where this piece of flesh was one tick ago: the law by which walls move, backwards.
static float3 went(Wall m, float3 x, constant World &w, device const Room *room, device const Room *before) {
    int k = m.a; bool own = true; if (k < 0) return x; if (m.b >= 0) { if (room[m.b].parent == k) { k = m.b; own = false; } else if (room[k].parent == m.b) own = false; } device const Room &q = room[k], &p = before[k]; if (p.life.z <= 0) return x;
    float3 v = x - q.ball.xyz, u = cross(q.axis.xyz, q.side.xyz); float3 l = float3(dot(v, q.side.xyz), dot(v, u), dot(v, q.axis.xyz)) * (p.ball.w / q.ball.w);
    if (own && q.side.w > 0) { float r = length(l), s = length(l.xy), t = atan2(s, l.z), n = max(t - flowOf(t, w) * q.side.w * w.beats * (1 - smoothstep(2.2f, 2.9f, t)), 0.0f); float2 d = l.xy / max(s, 1e-12f); l = float3(d * sin(n), cos(n)) * r; }
    return p.ball.xyz + p.side.xyz * l.x + cross(p.axis.xyz, p.side.xyz) * l.y + p.axis.xyz * l.z;
}
kernel void makeCorners(constant Grid &g [[buffer(0)]], BODY, device const uint *brick [[buffer(8)]], device const uint *slot [[buffer(9)]], device const half *value [[buffer(10)]], device const uint *start [[buffer(11)]], device packed_float3 *place_ [[buffer(12)]], device packed_float3 *normal [[buffer(13)]], device float4 *flesh [[buffer(14)]], device float4 *glow [[buffer(15)]], constant float4 *look [[buffer(16)]], device const Room *before [[buffer(17)]], device packed_float3 *was [[buffer(18)]], constant uint &first [[buffer(20)]], uint id [[thread_position_in_grid]]) { id += first;
    if (start[id] == start[id + 1]) return; int3 c = place(g, brick[id >> 9]) * 8 + int3(id & 7, (id >> 3) & 7, (id >> 6) & 7); float v[8]; corners(c, id >> 9, g, slot, value, v); float3 sum = 0; float n = 0;
    for (int a = 0; a < 3; a++) for (int k = 0; k < 4; k++) { int b0 = (a + 1) % 3, b1 = (a + 2) % 3, i = ((k & 1) << b0) | ((k >> 1) << b1), j = i | (1 << a); if ((v[i] < 0) != (v[j] < 0)) { float t = v[i] / (v[i] - v[j]); float3 o = float3(i & 1, (i >> 1) & 1, i >> 2); o[a] = t; sum += o; n++; } }
    float3 x = spot(g, float3(c) + sum / n); float e = grain(g, c.z) * 0.75f; const float2 q = float2(1, -1);
    float3 nn; if (g.eps > 0) { float3 h = sum / n; nn = 0; for (int i = 0; i < 8; i++) { float3 o = float3(i & 1, (i >> 1) & 1, i >> 2), z = mix(1 - h, h, o); nn += v[i] * (o * 2 - 1) * float3(z.y * z.z, z.x * z.z, z.x * z.y); } if (g.eye.w < 0.5f) { float3 r = g.right.xyz, u = g.up.xyz, a = (x - g.eye.xyz) / dot(x - g.eye.xyz, g.ahead.xyz); nn = r * nn.x + u * nn.y + g.ahead.xyz * (nn.z - nn.x * dot(a, r) - nn.y * dot(a, u)); } }      // from the corners of the cell, for films
    else nn = q.xyy * AT(x + q.xyy * e).d + q.yyx * AT(x + q.yyx * e).d + q.yxy * AT(x + q.yxy * e).d + q.xxx * AT(x + q.xxx * e).d;
    float l = length(nn); nn = l > 1e-9f ? nn / l : float3(0, 0, 1);
    uint o = start[id]; place_[o] = x; normal[o] = nn; Wall z = wallAt(x, w, room, rstart, rlist); if (g.eps > 0) was[o] = went(z, x, w, room, before); Point m = bodyIn(z, x - nn * e * 0.5f, w, vstart, vlist, seg); if (z.a >= 0) { float3 at = x + z.n * z.gap; Wall y = z; if (z.gap > 1.5f * z.t) { y = wallAt(at, w, room, rstart, rlist); if (y.a >= 0) at += y.n * y.gap; else y = z; } y.gap = 0; y.d = -y.t; Point c = bodyIn(y, at, w, vstart, vlist, seg); if (c.health > 0 || c.light > 0) m.light = c.light;         // the skin of a fold is far from any vessel: it has the light of the wall behind it
        float line = exp(-pow(max(c.away, 0.0f) / max(0.75f * c.radius, 0.5f * e), 2.0f)) * (0.9f * smoothstep(0.45f * m.t, 1.3f * m.t, c.radius) + 0.10f * smoothstep(0.1f * m.t, 0.45f * m.t, c.radius)); line *= 1 - smoothstep(2.5f * z.t, 4 * z.t, z.gap); if (line > m.vessel) { m.vessel = line; m.radius = c.radius; } }      // a vessel sunk in the wall shines through to both faces

    float big = m.vessel * smoothstep(look[3].y, look[3].z, m.radius / m.f); float3 skin = mix(look[0].rgb, look[1].rgb, m.vessel * mix(look[3].w, 1.0f, big)); float wander = mix(look[0].w * m.t, look[1].w * max(m.radius, 0.3f * m.t), m.vessel);
    float E = m.light * mix(look[3].x, 1.0f, max(big, 0.35f * m.vessel)), hot = smoothstep(0.15f, 1.1f, m.light); flesh[o] = float4(skin, max(wander, 1e-7f)); glow[o] = float4(mix(look[2].rgb, look[4].rgb, hot) * E, look[2].w * (1 - 0.7f * m.vessel));
}
kernel void countFaces(constant Grid &g [[buffer(0)]], device const uint *brick [[buffer(1)]], device const uint *slot [[buffer(2)]], device const half *value [[buffer(3)]], device const uint *corner [[buffer(4)]], device uint *start [[buffer(5)]], uint id [[thread_position_in_grid]]) {
    uint s = id >> 9; int3 i = int3(id & 7, (id >> 3) & 7, (id >> 6) & 7), c = place(g, brick[s]) * 8 + i; uint n = 0; float a = value[id];
    for (int k = 0; k < 3; k++) { int3 o = 0; o[k] = 1; float b = valueAt(c + o, g, slot, value); if ((a < 0) != (b < 0)) { bool ok = true; for (int m = 0; m < 4; m++) { int3 q = c; q[(k + 1) % 3] -= m & 1; q[(k + 2) % 3] -= m >> 1; int3 bb = q >> 3; if (any(q < 0) || slot[bb.x + g.bricks.x * (bb.y + g.bricks.y * bb.z)] >= 0xFFFFFFFEu) ok = false; } if (ok) n++; } } start[id] = n; (void)corner;
}
static uint cornerOf(int3 q, constant Grid &g, device const uint *slot, device const uint *corner) { int3 b = q >> 3, i = q & 7; return corner[slot[b.x + g.bricks.x * (b.y + g.bricks.y * b.z)] * 512 + i.x + 8 * (i.y + 8 * i.z)]; }
kernel void makeFaces(constant Grid &g [[buffer(0)]], device const uint *brick [[buffer(1)]], device const uint *slot [[buffer(2)]], device const half *value [[buffer(3)]], device const uint *corner [[buffer(4)]], device const uint *start [[buffer(5)]], device packed_uint3 *face [[buffer(6)]], uint id [[thread_position_in_grid]]) {
    if (start[id] == start[id + 1]) return; uint s = id >> 9, at = start[id] * 2; int3 i = int3(id & 7, (id >> 3) & 7, (id >> 6) & 7), c = place(g, brick[s]) * 8 + i; float a = value[id];
    for (int k = 0; k < 3; k++) { int3 o = 0; o[k] = 1; float b = valueAt(c + o, g, slot, value); if ((a < 0) != (b < 0)) { uint v[4]; bool ok = true; for (int m = 0; m < 4; m++) { int3 q = c; q[(k + 1) % 3] -= m & 1; q[(k + 2) % 3] -= m >> 1; int3 bb = q >> 3; if (any(q < 0) || slot[bb.x + g.bricks.x * (bb.y + g.bricks.y * bb.z)] >= 0xFFFFFFFEu) { ok = false; break; } v[m] = cornerOf(q, g, slot, corner); } if (!ok) continue;
        bool hand = dot(cross(float3(g.right.xyz), float3(g.up.xyz)), g.ahead.xyz) > 0; bool f = (a < 0) == hand; if (!f) { face[at++] = uint3(v[0], v[2], v[1]); face[at++] = uint3(v[1], v[2], v[3]); } else { face[at++] = uint3(v[0], v[1], v[2]); face[at++] = uint3(v[1], v[3], v[2]); } } }
}
/// Which corners hang together: every corner takes the lowest number among its neighbours, and jumps along the chain, until nothing changes.
kernel void joinStart(device uint *root [[buffer(0)]], uint id [[thread_position_in_grid]]) { root[id] = id; }
kernel void joinHook(device atomic_uint *root [[buffer(0)]], device const packed_uint3 *face [[buffer(1)]], device atomic_uint *changed [[buffer(2)]], uint id [[thread_position_in_grid]]) {
    uint3 f = face[id]; uint a = atomic_load_explicit(&root[f.x], memory_order_relaxed), b = atomic_load_explicit(&root[f.y], memory_order_relaxed), c = atomic_load_explicit(&root[f.z], memory_order_relaxed), m = min(a, min(b, c)); if (a == m && b == m && c == m) return;
    if (a != m) atomic_fetch_min_explicit(&root[a], m, memory_order_relaxed); if (b != m) atomic_fetch_min_explicit(&root[b], m, memory_order_relaxed); if (c != m) atomic_fetch_min_explicit(&root[c], m, memory_order_relaxed); atomic_store_explicit(changed, 1, memory_order_relaxed);
}
kernel void joinJump(device uint *root [[buffer(0)]], uint id [[thread_position_in_grid]]) { uint r = root[id]; for (int i = 0; i < 16; i++) { uint q = root[r]; if (q == r) break; r = q; } root[id] = r; }
kernel void joinCount(device const uint *root [[buffer(0)]], device atomic_uint *size [[buffer(1)]], uint id [[thread_position_in_grid]]) { atomic_fetch_add_explicit(&size[root[id]], 1, memory_order_relaxed); }
/// Folds away the faces of every part that does not hang on the body.
kernel void joinKeep(device const uint *root [[buffer(0)]], device const uint *keep [[buffer(1)]], device packed_uint3 *face [[buffer(2)]], uint id [[thread_position_in_grid]]) { uint3 f = face[id]; if (keep[root[f.x]] == 0) face[id] = uint3(f.x, f.x, f.x); }
