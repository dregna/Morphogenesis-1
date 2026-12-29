#include <metal_stdlib>
using namespace metal;
// THE FORM (LAWS-2, section 1) and its lines. Every organ is a cell of its mother's skin, and its rim is that cell's wall; the same lift is applied to its own result up to the root.
constant int SIDES = 10;
struct Organ { float4 now, was;      // s, f, room, (own crown's depth S)   -- was: the step before, for smooth pictures between two steps
  float4 amp, ampWas;                // living amplitude, dormant amount, inflow
  float4 normal;                     // xyz, shade
  float4 lean;                       // xy lean, log2(what lives in it), fresh
  int4 kin;                          // mother, first sister, sisters, level
  int4 net; float4 flow; float4 packet; };   // three older contacts, first child; what came through them (and from the mother) in the last step, and in all, as thirds of what the pair holds
struct Cell { float2 p[10]; int who[10]; int n; float mu, r0, pad; };
struct Spot { float4 at, up; };      // apex and mean radius in space; the way it points
struct View { float4 eye, right, up, ahead; float4 lens;   // focal length in pixels, width, height, near
  float4 blur;                       // focus distance, blur strength in pixels, far fade begin, far fade length
  float4 look;                       // exposure, line width, fraction between two steps, table step
  float4 tone; int4 count;           // count.z: a child of the root on its way to become the root itself; m: its frame
  float4 m0, m1, m2, m3; };        // organs, table length, table start, sectors
constant float PI = 3.14159265358979f;

constant int STEEPS = 16;             // profiles from flat (0) to full (15); 16 is the root's
inline float3 profile(const device float4* T, constant View& v, float full, float s) { float q = clamp((v.tone.w - s)/v.look.w, 0.0f, float(v.count.y) - 1.001f); int i = int(q); float f = q - float(i); if (full < 0) { int b = STEEPS*v.count.y + i; return mix(T[b].xyz, T[b + 1].xyz, f); }
  float h = clamp(full, 0.0f, 0.9999f)*float(STEEPS - 1); int a = int(h), b = a*v.count.y + i, c = b + v.count.y; return mix(mix(T[b].xyz, T[b + 1].xyz, f), mix(T[c].xyz, T[c + 1].xyz, f), h - float(a)); }
/// (s, angle, height) on a crown's skin -> the crown's own space. Conformal: a small step d in (s, angle) is r d in space.
inline float3 skin(const device float4* T, constant View& v, float full, float s, float f, float e) { float3 g = profile(T, v, full, s); float k = sqrt(max(0.0f, 1 - g.z*g.z)), c = cos(f), y = sin(f); float w = full < 0 ? v.tone.z : 1.0f; return float3(g.x*c, g.x*y, g.y) + e*g.x*float3(w*k*c, w*k*y, g.z); }
/// The maps of SO(4,1) that keep a rim in place: y -> (y + a)/(1 + conj(a) y), y = exp(s + i f). The tip leans, no contact changes.
inline float2 leaned(float2 x, float2 a) { if (dot(a, a) < 1e-10f) return x; float r = exp(x.x); float2 y = r*float2(cos(x.y), sin(x.y)), n = y + a, d = float2(1 + a.x*y.x + a.y*y.y, a.x*y.y - a.y*y.x); float2 q = float2(n.x*d.x + n.y*d.y, n.y*d.x - n.x*d.y)/dot(d, d); return float2(log(max(length(q), 1e-12f)), atan2(q.y, q.x)); }
/// A point on side j. A side that faces only the mother's bare skin is an arc, not a chord.
inline float2 edge(const device Cell& c, uint j, float t) { float2 a = c.p[j], b = c.p[(j + 1) % c.n], p = mix(a, b, t); if (c.who[j] != -2) return p; return p + normalize(p)*(t*(1 - t)*distance_squared(a, b)/(2*c.pad)); }
inline float ray(const device Cell& c, float2 d) { float b = 1e9; for (int j = 0; j < c.n; j++) { float2 p = c.p[j], e = c.p[(j + 1) % c.n] - p; float den = d.x*e.y - d.y*e.x; if (abs(den) < 1e-12f) continue; float t = (p.x*e.y - p.y*e.x)/den, u = (p.x*d.y - p.y*d.x)/den; if (t > 0 && u >= -1e-4f && u <= 1.0001f) b = min(b, c.who[j] == -2 ? t + u*(1 - u)*dot(e, e)/(2*c.pad) : t); } return b < 1e8 ? b : c.mu; }
inline float2 mid(const device Organ& o, float t) { return float2(mix(o.was.x, o.now.x, t), o.now.y); }
/// One level up: a point of organ i's own space (its rim is the unit circle at height 0) -> its mother's space.
inline float3 lift(const device Organ* O, const device Cell* C, const device float4* T, constant View& v, int i, float3 p) {
  const device Organ& o = O[i]; const device Cell& c = C[i]; float R = length(p.xy); float2 d = R > 1e-9f ? p.xy/R : float2(1, 0); float w = ray(c, d), q = R*(c.r0*(1 - min(R, 1.0f)) + min(R, 1.0f)*w);
  float2 x = mid(o, v.look.z) + q*d; int m = o.kin.x; x = leaned(x, O[m].lean.xy); float3 y = skin(T, v, O[m].lean.w, x.x, x.y, p.z*c.mu); if (i == v.count.z) y = mix(y, v.m0.xyz*p.x + v.m1.xyz*p.y + v.m2.xyz*p.z + v.m3.xyz, v.m3.w); return y; }
inline float3 toWorld(const device Organ* O, const device Cell* C, const device float4* T, constant View& v, int i, float3 p) { while (O[i].kin.x >= 0) { p = lift(O, C, T, v, i, p); i = O[i].kin.x; } return p; }
/// A point on the skin of crown m, in unrolled coordinates.
inline float3 onSkin(const device Organ* O, const device Cell* C, const device float4* T, constant View& v, int m, float2 x) { x = leaned(x, O[m].lean.xy); return toWorld(O, C, T, v, m, skin(T, v, O[m].lean.w, x.x, x.y, 0)); }

/// The cell of organ i among its sisters: power diagram in the unrolled skin, inside the mother's rim, inside its own disc.
kernel void cells(const device Organ* O [[buffer(0)]], device Cell* C [[buffer(1)]], constant View& v [[buffer(3)]], uint id [[thread_position_in_grid]]) {
  const device Organ& o = O[id]; device Cell& c = C[id]; if (o.kin.x < 0) { c.n = 0; c.mu = 1; c.r0 = 1; c.pad = 1; return; }
  float t = v.look.z, room = max(mix(o.was.z, o.now.z, t), 0.0f), claim = room*v.tone.x, disc = v.tone.y*sqrt(room); float2 x = mid(o, t);
  float2 P[24], Q[24]; int W[24], U[24], n = 10; for (int j = 0; j < n; j++) { float a = (float(j) + 0.5f)*2*PI/n + o.now.y*3; P[j] = disc*float2(cos(a), sin(a)); W[j] = -2; }
  auto cut = [&](float2 d, float lim, int who) { bool any = false; for (int j = 0; j < n; j++) any = any || dot(P[j], d) > lim; if (!any || n == 0) return; int m = 0;
    for (int j = 0; j < n && m < 22; j++) { float2 p = P[j], q = P[(j + 1) % n]; float a = dot(p, d) - lim, b = dot(q, d) - lim; if (a <= 0) { Q[m] = p; U[m++] = W[j]; if (b > 0) { Q[m] = p + (q - p)*(a/(a - b)); U[m++] = who; } } else if (b <= 0) { Q[m] = p + (q - p)*(a/(a - b)); U[m++] = W[j]; } }
    n = m; for (int j = 0; j < m; j++) { P[j] = Q[j]; W[j] = U[j]; } };
  cut(float2(1, 0), -x.x, -1); int a = o.kin.y, b = a + o.kin.z;
  for (int j = max(a, int(id) - 70); j < min(b, int(id) + 71); j++) { const device Organ& k = O[j]; float2 y = mid(k, t); float r2 = max(mix(k.was.z, k.now.z, t), 0.0f)*v.tone.x, reach = disc + v.tone.y*sqrt(r2/v.tone.x); float ds = y.x - x.x; if (abs(ds) > reach) continue; float df = y.y - x.y; df -= 2*PI*rint(df/(2*PI));
    for (int z = -1; z <= 1; z++) { if (j == int(id) && z == 0) continue; float2 d = float2(ds, df + 2*PI*z); float l = dot(d, d); if (l > reach*reach || l < 1e-9f) continue; cut(d, (l + claim - r2)/2, j); } }
  // short sides are of no use to anyone; keep at most ten
  while (n > SIDES) { int s = 0; float least = 1e9; for (int j = 0; j < n; j++) { float l = distance(P[j], P[(j + 1) % n]); if (l < least) { least = l; s = j; } } for (int j = s; j < n - 1; j++) { P[j] = P[j + 1]; W[j] = W[j + 1]; } n--; }
  float area = 0; for (int j = 0; j < n; j++) { float2 p = P[j], q = P[(j + 1) % n]; area += (p.x*q.y - p.y*q.x)/2; }
  if (n < 3 || area < 1e-8f) { c.n = 0; c.mu = 1e-5f; c.r0 = 1e-5f; return; }
  // the organ's own middle must lie inside its cell
  c.n = n; for (int j = 0; j < n; j++) { c.p[j] = P[j]; c.who[j] = W[j]; } float least = 1e9; for (int j = 0; j < n; j++) { float2 p = P[j], e = P[(j + 1) % n] - p; least = min(least, abs(p.x*e.y - p.y*e.x)/max(length(e), 1e-6f)); }
  c.mu = sqrt(area/PI); c.r0 = min(c.mu, 1.6f*max(least, 0.15f*c.mu)); c.pad = disc; }

kernel void spots(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], device Spot* S [[buffer(4)]], uint id [[thread_position_in_grid]]) {
  if (O[id].kin.x < 0) { S[id].at = float4(0, 0, 0, 1); S[id].up = 0; return; } if (C[id].n < 3) { S[id].at = float4(0, 0, 0, -1); S[id].up = 0; return; } float3 q[4], c = 0; for (int k = 0; k < 4; k++) { float a = k*PI/2 + 0.4f; q[k] = toWorld(O, C, T, v, id, float3(cos(a), sin(a), 0)); c += q[k]/4; } float z = 0; for (int k = 0; k < 4; k++) z += distance(c, q[k])/4;
  float3 up = cross(q[2] - q[0], q[3] - q[1]); float l = length(up); S[id].up = float4(l > 0 ? up/l*(v.tone.z) : float3(0), distance(q[0], q[2])); S[id].at = float4(onSkin(O, C, T, v, id, float2(-2.2f - O[id].now.w, 0)), z); }

/// Frames of a few crowns: the middle and two points half way to the rim.
kernel void frames(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], const device int* who [[buffer(4)]], device float4* out [[buffer(5)]], uint id [[thread_position_in_grid]]) { int i = who[id/4], k = id % 4; float a = k*PI/2; out[id] = float4(toWorld(O, C, T, v, i, float3(0.3f*cos(a), 0.3f*sin(a), 0)), 1); }
kernel void gap(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], device float* out [[buffer(4)]], uint id [[thread_position_in_grid]]) { const device Cell& c = C[id]; if (O[id].kin.x < 0 || c.n < 3) { out[id] = -1; return; } float worst = 0; float3 a = 0; float size = 0; for (int j = 0; j < c.n; j++) for (int k = 1; k < 4; k++) { float2 w = edge(c, j, k*0.25f); float3 p = onSkin(O, C, T, v, O[id].kin.x, w + mid(O[id], v.look.z)), q = toWorld(O, C, T, v, id, float3(normalize(w), 0)); if (j == 0 && k == 1) a = p; size = max(size, distance(a, p)); worst = max(worst, distance(p, q)); } out[id] = worst/max(size, 1e-12f); }

// WHAT IS SEEN. Each job is one stretch of a wall, a tie or a patch of skin, as fine as its size in the picture asks. Order plays no part (greatest light wins, nearest skin wins).
struct Jobs { atomic_uint walls, ties, covers, small; };
struct Order { uint4 draw[4]; uint4 work[4]; };
constant int CUT = 4, FALL = 6;       // segments in a wall job; in a tie job
kernel void plan(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], constant View& v [[buffer(3)]], const device Spot* S [[buffer(4)]], device Jobs& J [[buffer(5)]], device uint2* W [[buffer(6)]], device uint2* R [[buffer(7)]], device uint2* H [[buffer(8)]], device uint2* F [[buffer(9)]], uint id [[thread_position_in_grid]]) {
  const device Organ& o = O[id]; const device Cell& c = C[id]; float size = S[id].at.w; if (o.kin.x < 0 || c.n < 3 || size <= 0) return; float3 to = S[id].at.xyz - v.eye.xyz; float z = dot(to, v.ahead.xyz), far = size*2.6f; if (z < -far) return; float x = dot(to, v.right.xyz), y = dot(to, v.up.xyz), near = max(z, v.lens.w), px = size/near*v.lens.x; float2 lim = v.lens.yz*0.5f/v.lens.x;
  bool bare = o.net.w < 0; if (z > far && (abs(x) - far*1.3f > lim.x*z || abs(y) - far*1.3f > lim.y*z)) return; float d = length(to); if (d > size*4 && dot(S[id].up.xyz, to) > d*(bare ? 0.45f : 0.75f)) return;
  float px1 = px/v.look.y; uint n = c.n;
  if (px1 > 1.2f) { uint parts = clamp(uint(px*1.3f/(9*v.look.y)/CUT) + 1, 1u, 24u); uint many = 0; for (uint j = 0; j < n; j++) { int w = c.who[j]; if (w == -1 || (w >= 0 && w < int(id))) continue; many += parts; } uint at = atomic_fetch_add_explicit(&J.walls, many, memory_order_relaxed); for (uint j = 0; j < n; j++) { int w = c.who[j]; if (w == -1 || (w >= 0 && w < int(id))) continue; for (uint k = 0; k < parts; k++) W[at++] = uint2(id, j | k << 8 | parts << 16); } }
  if (bare && px1 > 5) { uint many = 0; for (uint j = 0; j < n; j++) if (c.who[j] != -1) many += c.who[j] == -2 ? 2 : 1; uint at = atomic_fetch_add_explicit(&J.ties, many, memory_order_relaxed); for (uint j = 0; j < n; j++) if (c.who[j] != -1) { R[at++] = uint2(id, j); if (c.who[j] == -2) R[at++] = uint2(id, j | 256); } }
  if (px < 7) { if (!bare && px < 2) return; uint at = atomic_fetch_add_explicit(&J.small, n, memory_order_relaxed); for (uint j = 0; j < n; j++) F[at++] = uint2(id, j); return; }
  uint cols = clamp(uint(px/60) + 1, 1u, 6u), rows = bare ? (px > 90 ? 2 : 1) : clamp(uint((o.now.w + 2)/1.2f) + 1, 2u, 8u); uint at = atomic_fetch_add_explicit(&J.covers, n*cols*rows, memory_order_relaxed); for (uint j = 0; j < n; j++) for (uint k = 0; k < cols; k++) for (uint r = 0; r < rows; r++) H[at++] = uint2(id, j | k << 8 | cols << 12 | r << 16 | rows << 20); }
kernel void orders(device Jobs& J [[buffer(5)]], device Order& Q [[buffer(6)]], constant uint4& cap [[buffer(7)]]) { uint n[4] = { atomic_load_explicit(&J.walls, memory_order_relaxed), atomic_load_explicit(&J.ties, memory_order_relaxed), atomic_load_explicit(&J.covers, memory_order_relaxed), atomic_load_explicit(&J.small, memory_order_relaxed) }; uint verts[4] = { 24, 36, 36, 3 }, pts[4] = { 5, 7, 12, 3 };
  for (int k = 0; k < 4; k++) { uint m = min(n[k], cap[k]); Q.draw[k] = uint4(m*verts[k], 1, 0, 0); Q.work[k] = uint4((m*pts[k] + 63)/64, 1, 1, m*pts[k]); } }

/// Points along the walls: five for each job.
kernel void walls(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], const device uint2* W [[buffer(4)]], device float4* out [[buffer(5)]], constant uint4& work [[buffer(6)]], uint id [[thread_position_in_grid]]) {
  if (id >= work.w) return; uint2 w = W[id/5]; uint i = w.x, side = w.y & 255, part = w.y >> 8 & 255, parts = w.y >> 16; const device Cell& c = C[i]; float t = (float(part) + float(id % 5)/CUT)/float(parts);
  out[id] = float4(onSkin(O, C, T, v, O[i].kin.x, edge(c, side, t) + mid(O[i], v.look.z)), 1); }
/// Contacts: from the apex of a bare organ down its own skin to the middle of each side it shares; where that side is the mother's bare tip, on to her apex.
constant float DOWN[7] = {14.0f, 2.6f, 1.7f, 1.05f, 0.55f, 0.22f, 0.0f};
kernel void rays(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], const device uint2* W [[buffer(4)]], device float4* out [[buffer(5)]], constant uint4& work [[buffer(6)]], uint id [[thread_position_in_grid]]) {
  if (id >= work.w) return; uint i = W[id/7].x, side = W[id/7].y & 255, t = id % 7; const device Cell& c = C[i]; const device Organ& o = O[i]; float2 w = edge(c, side, 0.5f);
  if (W[id/7].y < 256) { out[id] = float4(t == 6 ? onSkin(O, C, T, v, o.kin.x, w + mid(o, v.look.z)) : onSkin(O, C, T, v, i, float2(-DOWN[t], atan2(w.y, w.x))), 1); return; }
  float2 x = w + mid(o, v.look.z); if (x.x > -O[o.kin.x].now.w - 0.2f) { out[id] = float4(0, 0, 0, -1); return; } out[id] = float4(onSkin(O, C, T, v, o.kin.x, x - float2(t == 6 ? 14.0f : 0.35f*t, 0)), 1); }
/// The skin itself, only to cover what lies behind it: patches of 2 x 3, and for the smallest organs a single triangle per side.
kernel void hide(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], const device uint2* W [[buffer(4)]], device float4* out [[buffer(5)]], constant uint4& work [[buffer(6)]], uint id [[thread_position_in_grid]]) {
  if (id >= work.w) return; uint2 g = W[id/12]; uint i = g.x, side = g.y & 255, part = g.y >> 8 & 15, parts = g.y >> 12 & 15, block = g.y >> 16 & 15, blocks = g.y >> 20, k = id % 12; const device Cell& c = C[i]; float t = (float(part) + float(k % 3)/2)/float(parts), row = float(block*3 + k/3)/float(blocks*3); float2 w = edge(c, side, t);
  if (row == 0) { out[id] = float4(onSkin(O, C, T, v, O[i].kin.x, w + mid(O[i], v.look.z)), 1); return; } out[id] = float4(onSkin(O, C, T, v, i, float2(row > 0.999f ? -14.0f : -(O[i].now.w + 1.9f)*row, atan2(w.y, w.x))), 1); }
kernel void hideSmall(const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], const device float4* T [[buffer(2)]], constant View& v [[buffer(3)]], const device uint2* W [[buffer(4)]], device float4* out [[buffer(5)]], constant uint4& work [[buffer(6)]], const device Spot* S [[buffer(7)]], uint id [[thread_position_in_grid]]) {
  if (id >= work.w) return; uint2 g = W[id/3]; uint i = g.x, k = id % 3; const device Cell& c = C[i]; if (k == 2) { out[id] = float4(S[i].at.xyz, 1); return; } out[id] = float4(onSkin(O, C, T, v, O[i].kin.x, c.p[(g.y + k) % c.n] + mid(O[i], v.look.z)), 1); }

struct Out { float4 at [[position]]; float2 q [[center_no_perspective]]; float len [[flat]], half_ [[flat]]; float3 light [[flat]]; float2 way [[flat]]; float soft [[flat]]; float pulse [[flat]]; float3 spark [[flat]]; };
inline float3 see(constant View& v, float3 p) { p -= v.eye.xyz; return float3(dot(p, v.right.xyz), dot(p, v.up.xyz), dot(p, v.ahead.xyz)); }
inline float4 project(constant View& v, float2 px, float z) { return float4(px/(v.lens.yz*0.5f)*z, v.lens.w, z); }     // depth = near/z, larger is nearer
inline float2 spinor(float2 a, float2 b) { return float2(a.x*b.x - a.y*b.y, a.x*b.y + a.y*b.x); }
/// Phase carried from j to i: <n_i|n_j>/|<n_i|n_j>| (charge 1).
inline float2 carry(float3 a, float3 b) { float ca = sqrt(max(0.0f, (1 + a.z)/2)), cb = sqrt(max(0.0f, (1 + b.z)/2)), sa = sqrt(max(0.0f, (1 - a.z)/2)), sb = sqrt(max(0.0f, (1 - b.z)/2)); float2 u = length(a.xy) > 1e-6f ? normalize(a.xy) : float2(1, 0), w = length(b.xy) > 1e-6f ? normalize(b.xy) : float2(1, 0); float2 z = float2(ca*cb, 0) + sa*sb*float2(u.x*w.x + u.y*w.y, u.x*w.y - u.y*w.x); float m = length(z); return m > 1e-6f ? z/m : float2(1, 0); }
constant float3 IVORY = float3(1.00f, 0.84f, 0.60f), AMBER = float3(1.00f, 0.37f, 0.065f), EMBER = float3(0.42f, 0.085f, 0.022f), COOL = float3(0.13f, 0.30f, 0.50f);

inline Out stroke(constant View& v, float3 A, float3 B, uint k, float width, float3 light, float bias) {
  Out o; o.way = 0; o.soft = 1; o.pulse = 0; o.spark = 0; o.at = float4(0, 0, -1, 1); o.q = 0; o.len = 0; o.half_ = 1; o.light = 0; float near = v.lens.w*1.01f; if (A.z < near && B.z < near) return o; if (A.z < near) A = mix(B, A, (B.z - near)/(B.z - A.z)); if (B.z < near) B = mix(A, B, (A.z - near)/(A.z - B.z));
  float2 a = A.xy/A.z*v.lens.x, b = B.xy/B.z*v.lens.x; float2 lim = v.lens.yz*0.5f + 200; if (any(max(a, b) < -lim) || any(min(a, b) > lim)) return o; float2 d = b - a; float len = length(d); d = len > 1e-4f ? d/len : float2(1, 0);
  bool end = k & 1; float side = k & 2 ? 1.0f : -1.0f; float z = end ? B.z : A.z, coc = min(v.blur.y*max(abs(1 - v.blur.x/z) - 0.06f, 0.0f), 9*v.look.y), wide = max(width, 0.0f) + coc, faint = 1; if (wide < 1.0f) { faint = wide; wide = 1.0f; } faint *= max(width, 0.25f)/(max(width, 0.25f) + coc);
  float h = wide*0.5f, pad = h + 1 + coc*0.6f; o.soft = 1 + coc*1.2f; float2 px = (end ? b : a) + d*(end ? pad : -pad) + float2(-d.y, d.x)*side*pad; o.at = project(v, px, max(z - bias, near)); o.at.z = v.lens.w; o.q = float2(end ? len + pad : -pad, side*pad); o.len = len; o.half_ = h; o.light = light*faint; return o; }

inline float far(constant View& v, float z) { return exp(-max(0.0f, z - v.blur.z)/v.blur.w); }
/// The light where two organs meet: the two waves interfere, |a_i + U a_j|^2; and what sleeps in both, cool.
inline float3 meet(const device Organ& o, const device Organ& p, float u) { float4 x = mix(o.ampWas, o.amp, u), y = mix(p.ampWas, p.amp, u); float2 sum = x.xy + spinor(carry(o.normal.xyz, p.normal.xyz), y.xy); float live = dot(sum, sum)*0.5f, sleep = (x.z + y.z)*0.5f, warm = live/(live + 2.5f), t = warm*2; float own = (dot(x.xy, x.xy) + dot(y.xy, y.xy))*0.5f, alive = smoothstep(0.165f, 0.27f, own/(own + sleep + 1e-4f));
  float3 hot = (t < 1 ? mix(EMBER*0.35f, AMBER, t) : mix(AMBER, IVORY*2.4f, t - 1))*warm*1.7f, cold = COOL*(0.08f + 0.72f*sleep/(sleep + 9)); return mix(cold, hot + cold*0.12f, alive); }
constant uint CORNER[6] = {0, 1, 2, 2, 1, 3};
vertex Out line(uint id [[vertex_id]], const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], constant View& v [[buffer(3)]], const device uint2* W [[buffer(4)]], const device float4* P [[buffer(5)]], const device Spot* S [[buffer(6)]]) {
  uint job = id/24, seg = id/6 % 4, k = CORNER[id % 6], i = W[job].x, side = W[job].y & 255; int who = C[i].who[side]; float3 A = see(v, P[job*5 + seg].xyz), B = see(v, P[job*5 + seg + 1].xyz); const device Organ& o = O[i]; float u = v.look.z, size = S[i].at.w; if (who >= 0) size = min(size, S[who].at.w*1.5f); float z = max(min(A.z, B.z), v.lens.w), px = max(size, 0.0f)/z*v.lens.x;
  float room = mix(o.was.z, o.now.z, u), many = max(o.lean.z, 0.0f); int m = who >= 0 ? who : o.kin.x; float3 light = meet(o, O[m], u); float unit = v.look.y, big = px/unit;
  float width = unit*min(0.50f + 0.018f*big, 3.0f); light *= smoothstep(1.2f, 9.0f, big)*min(room*4, 1.0f)*(0.66f + 0.055f*many);
  return stroke(v, A, B, k, width, light*far(v, z), size*0.12f); }
vertex Out tie(uint id [[vertex_id]], const device Organ* O [[buffer(0)]], const device Cell* C [[buffer(1)]], constant View& v [[buffer(3)]], const device uint2* W [[buffer(4)]], const device float4* P [[buffer(5)]], const device Spot* S [[buffer(6)]]) {
  uint job = id/36, seg = id/6 % 6, k = CORNER[id % 6], i = W[job].x, side = W[job].y & 255; float4 a = P[job*7 + seg], b = P[job*7 + seg + 1]; if (a.w < 0 || b.w < 0) return stroke(v, 0, 0, k, 0, 0, 0); const device Organ& o = O[i]; int who = C[i].who[side], m = who >= 0 ? who : o.kin.x;
  float3 A = see(v, a.xyz), B = see(v, b.xyz); float u = v.look.z, size = S[i].at.w, z = max(min(A.z, B.z), v.lens.w), px = size/z*v.lens.x, unit = v.look.y, big = px/unit;
  float3 light = meet(o, O[m], u); float width = unit*min(0.36f + 0.007f*big, 2.0f); float show = smoothstep(5.0f, 24.0f, big)*min(mix(o.was.z, o.now.z, u)*4, 1.0f)*far(v, z); light *= show*0.36f;
  // the current: a pulse for each third of what the pair holds, going the way the substance goes
  float turn = 0, rate = 0; if (who < 0) { rate = o.flow.w; turn = o.packet.w - (1 - u)*rate; } else { for (int q = 0; q < 3; q++) if (o.net[q] == who) { rate = o.flow[q]; turn = o.packet[q] - (1 - u)*rate; } const device Organ& f = O[who]; for (int q = 0; q < 3; q++) if (f.net[q] == int(i)) { rate = -f.flow[q]; turn = -f.packet[q] + (1 - u)*f.flow[q]; } }
  bool on = W[job].y & 256; Out r = stroke(v, A, B, k, width, light, size*0.06f); if (rate == 0) return r; float l = 0.5f/6; float2 way = who < 0 ? (on ? float2(0.5f + seg*l, 0.5f + (seg + 1)*l) : float2(seg*l, (seg + 1)*l)) : float2(seg*l, (seg + 1)*l);
  r.way = way; r.pulse = fract(-turn); r.spark = mix(AMBER, IVORY, 0.55f)*show*4.0f*smoothstep(0.004f, 0.05f, abs(rate)); return r; }
fragment float4 ink(Out in [[stage_in]]) { float2 q = in.q; float x = clamp(q.x, 0.0f, in.len), d = length(q - float2(x, 0)); float a = clamp((in.half_ - d)/in.soft + 0.5f, 0.0f, 1.0f); if (a <= 0) discard_fragment(); if (in.soft > 1) a = mix(a, a*a*(3 - 2*a), min(in.soft - 1, 1.0f)); float3 c = in.light; if (in.spark.x > 0) { float s = mix(in.way.x, in.way.y, in.len > 0 ? x/in.len : 0.0f), g = abs(s - in.pulse); g = min(g, 1 - g); c += in.spark*exp(-g*g*500); } return float4(c*a, a); }

struct Fill { float4 at [[position]]; };
vertex Fill cover(uint id [[vertex_id]], constant View& v [[buffer(3)]], const device float4* P [[buffer(5)]], constant uint& kind [[buffer(7)]]) {
  uint a = id; if (kind == 0) { uint job = id/36, q = id/6 % 6, c = CORNER[id % 6]; a = job*12 + (q/2)*3 + q % 2 + (c & 1) + (c >> 1)*3; } float3 p = see(v, P[a].xyz); Fill o; o.at = float4(p.x*v.lens.x/(v.lens.y*0.5f), p.y*v.lens.x/(v.lens.z*0.5f), v.lens.w, p.z); return o; }
fragment float4 dark() { return float4(0, 0, 0, 1); }

kernel void develop(texture2d<float, access::sample> in [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant View& v [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
  uint k = in.get_width()/out.get_width(); float3 c = 0; for (uint y = 0; y < k; y++) for (uint x = 0; x < k; x++) c += in.read(id*k + uint2(x, y)).rgb; c *= v.look.x/float(k*k); c += float3(0.0016f, 0.0018f, 0.0022f);
  float l = dot(c, float3(0.25f, 0.6f, 0.15f)); float m = l*(1 + l/9)/(1 + l); c = mix(c*(m/max(l, 1e-6f)), c/(1 + c), min(l*0.35f, 1.0f)); c = clamp(c, 0.0f, 1.0f); c = select(1.055f*pow(c, 1/2.4f) - 0.055f, 12.92f*c, c < 0.0031308f);
  float g = fract(52.9829189f*fract(dot(float2(id), float2(0.06711056f, 0.00583715f)))); out.write(float4(c + (g - 0.5f)/255, 1), id); }
