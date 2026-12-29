#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal; using namespace raytracing;
// A path tracer for living tissue. Light enters the skin, wanders inside it, and leaves it elsewhere. Nothing is faked but the end of a path after its last bounce.

struct Mesh { device const packed_float3 *place; device const packed_float3 *normal; device const float4 *flesh; device const float4 *glow; device const packed_uint3 *corner; device const float4 *was; uint kind, pad; };   // kind 0 tissue, 1 source of light, 2 solid
struct Placed { float4x4 turn; float4 tint; uint mesh, unused0, unused1, unused2; };     // object to world; tint.rgb times the flesh, tint.w times the glow
struct Lamp { float4 place; float4 light; };                       // centre and radius; radiance, w: seen by the camera
struct Scene { float4 eye, right, up, ahead; float4 skyLow, skyHigh; uint width, height, first, count; uint lamps, bounces, seed, wander; float focal, lens, focus, reach; float film, coat, rough, haze; float4 hazeTint; float4 oldRight, oldUp, oldAhead; };      // old...: the camera one picture ago; all places are measured from the eye; oldAhead.w 1 if there was one

static uint next(thread uint &s) { s = s * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
static float some(thread uint &s) { return float(next(s) >> 8) * (1.0f / 16777216.0f); }
static float2 some2(thread uint &s) { float a = some(s); return float2(a, some(s)); }
static void frame(float3 n, thread float3 &a, thread float3 &b) { float s = n.z >= 0 ? 1.0f : -1.0f, c = -1 / (s + n.z), d = n.x * n.y * c; a = float3(1 + s * n.x * n.x * c, s * d, -s * n.x); b = float3(d, s + n.y * n.y * c, -n.y); }
static float3 lobe(float3 n, float2 u) { float r = sqrt(u.x), p = 6.2831853f * u.y; float3 a, b; frame(n, a, b); return normalize(a * (r * cos(p)) + b * (r * sin(p)) + n * sqrt(max(1 - u.x, 0.0f))); }
static float3 ball(float2 u) { float z = 1 - 2 * u.x, r = sqrt(max(1 - z * z, 0.0f)), p = 6.2831853f * u.y; return float3(r * cos(p), r * sin(p), z); }
static float3 off(float3 p, float3 n) { float e = 2e-5f * max(1.0f, max(abs(p.x), max(abs(p.y), abs(p.z)))); return p + n * e; }
static float3 sky(constant Scene &s, float3 d) { return mix(s.skyLow.rgb, s.skyHigh.rgb, smoothstep(-0.6f, 1.0f, d.y)); }
/// Light thrown back by the wet film on the skin, for each of three colours. A film as thin as light's own waves gives it colour.
static float3 mirror(float c, float ior, float film) {
    float g = sqrt(max(ior * ior - 1 + c * c, 0.0f)), a = (g - c) / (g + c), b = (c * (g + c) - 1) / (c * (g - c) + 1); float plain = 0.5f * a * a * (1 + b * b);
    if (film <= 0) return plain;
    float inner = sqrt(1 - (1 - c * c) / (1.33f * 1.33f)); float3 phase = 4 * 3.14159265f * 1.33f * film * inner / float3(610, 545, 460);
    return saturate(plain * (1 - 0.85f * cos(phase)));
}
struct Hit { bool any; float t; float3 p, n, g; float4 flesh, glow; uint kind; uint3 corner; float3 share; uint mesh; };
static Hit find(float3 o, float3 d, float far, instance_acceleration_structure world, device const Mesh *meshes, device const Placed *placed, bool air) {
    ray r; r.origin = o; r.direction = d; r.min_distance = 0; r.max_distance = far; intersector<triangle_data, instancing> i; i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque); i.set_triangle_front_facing_winding(winding::clockwise); if (air) i.set_triangle_cull_mode(triangle_cull_mode::back);
    auto x = i.intersect(r, world); Hit h; h.any = x.type != intersection_type::none; if (!h.any) { h.t = far; return h; }
    device const Placed &q = placed[x.instance_id]; device const Mesh &m = meshes[q.mesh]; uint3 c = uint3(m.corner[x.primitive_id]); float2 b = x.triangle_barycentric_coord; float3 w = float3(1 - b.x - b.y, b.x, b.y);
    float3 A = float3(m.place[c.x]), B = float3(m.place[c.y]), C = float3(m.place[c.z]); float3x3 t = float3x3(q.turn[0].xyz, q.turn[1].xyz, q.turn[2].xyz);
    h.t = x.distance; h.p = (q.turn * float4(A * w.x + B * w.y + C * w.z, 1)).xyz; h.g = normalize(t * cross(B - A, C - A)); float3 n = t * (float3(m.normal[c.x]) * w.x + float3(m.normal[c.y]) * w.y + float3(m.normal[c.z]) * w.z); float l = length(n); h.n = l > 0 ? n / l : h.g; if (dot(h.n, h.g) < 0) h.g = -h.g;
    h.flesh = (m.flesh[c.x] * w.x + m.flesh[c.y] * w.y + m.flesh[c.z] * w.z) * float4(q.tint.rgb, 1); h.glow = (m.glow[c.x] * w.x + m.glow[c.y] * w.y + m.glow[c.z] * w.z) * float4(q.tint.www, 1); h.kind = m.kind; h.corner = c; h.share = w; h.mesh = q.mesh; return h;
}
static bool open(float3 o, float3 d, float far, instance_acceleration_structure world) { ray r; r.origin = o; r.direction = d; r.min_distance = 0; r.max_distance = far; intersector<triangle_data, instancing> i; i.accept_any_intersection(true); i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque); i.set_triangle_front_facing_winding(winding::clockwise); i.set_triangle_cull_mode(triangle_cull_mode::back); return i.intersect(r, world).type == intersection_type::none; }
static float lampAt(float3 o, float3 d, Lamp l) { float3 v = l.place.xyz - o; float b = dot(v, d), q = b * b - dot(v, v) + l.place.w * l.place.w; if (q < 0) return -1; q = sqrt(q); return b - q > 0 ? b - q : -1; }
static float cone(float3 o, Lamp l) { float3 v = l.place.xyz - o; float s = l.place.w * l.place.w / max(dot(v, v), 1e-9f); return s >= 1 ? 6.2831853f : 6.2831853f * (1 - sqrt(1 - s)); }

/// Is every part of the body really there for the rays? Shoots at 256 triangles of each part from close by and counts those that are missed. (Added for the meristem.)
kernel void proof(instance_acceleration_structure world [[buffer(0)]], device const Mesh *meshes [[buffer(1)]], device const uint *corners [[buffer(2)]], device atomic_uint *missed [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
    device const Mesh &m = meshes[id.y]; uint n = corners[id.y] / 3; if (!n) return; uint k = uint((ulong(id.x) * n) / 256); uint3 c = uint3(m.corner[k]); float3 A = float3(m.place[c.x]), B = float3(m.place[c.y]), C = float3(m.place[c.z]), g = cross(B - A, C - A); float a = length(g), e = sqrt(a), far = max(max(abs(A.x), abs(A.y)), abs(A.z)); if (!(a > 0) || e < far * 1e-4f) return;       // too thin to be hit for certain
    g /= a; float3 p = (A + B + C) / 3; float h = max(e * 0.05f, far * 2e-5f); ray r(p + g * h, -g, 0, h * 2); intersector<triangle_data, instancing> x; x.assume_geometry_type(geometry_type::triangle); auto hit = x.intersect(r, world); atomic_fetch_add_explicit(&missed[id.y * 2 + 1], 1, memory_order_relaxed); if (hit.type == intersection_type::none) atomic_fetch_add_explicit(&missed[id.y * 2], 1, memory_order_relaxed);
}
kernel void trace(texture2d<float, access::read_write> sum [[texture(0)]], texture2d<float, access::read_write> guide [[texture(1)]], texture2d<float, access::read_write> skin [[texture(2)]], texture2d<float, access::read_write> moved [[texture(3)]], constant Scene &s [[buffer(0)]], instance_acceleration_structure world [[buffer(1)]], device const Mesh *meshes [[buffer(2)]], device const Placed *placed [[buffer(3)]], device const Lamp *lamps [[buffer(4)]], constant uint &below [[buffer(5)]], uint2 at_ [[thread_position_in_grid]]) {
    uint2 id = at_ + uint2(0, below);
    float3 total = 0; float4 where_ = 0, colour = 0, way = 0; float2 half_ = float2(s.width, s.height) * 0.5f;
    for (uint k = 0; k < s.count; k++) {
        uint q = (id.x * 1973u + id.y * 9277u + (s.first + k) * 26699u + s.seed * 104729u) | 1u; next(q); q ^= id.x * 0x9E3779B9u ^ (id.y << 16); next(q);
        float2 j = some2(q), at = ((float2(id) + j) / float2(s.width, s.height) * 2 - 1) * float2(float(s.width) / s.height, -1), w = some2(q);
        float3 d = normalize(s.ahead.xyz * s.focal + s.right.xyz * at.x + s.up.xyz * at.y), o = s.eye.xyz; float lr = sqrt(w.x) * s.lens, la = 6.2831853f * w.y; float3 goal = o + d * (s.focus / dot(d, s.ahead.xyz)); o += s.right.xyz * lr * cos(la) + s.up.xyz * lr * sin(la); d = normalize(goal - o);
        float3 beta = 1, light = 0; float known = -1;     // `known`: how likely the last turn was, where lamps were also asked directly
        for (uint b = 0; b <= s.bounces; b++) {
            Hit h = find(o, d, s.reach, world, meshes, placed, true); float far = h.t; int lit = -1; for (uint i = 0; i < s.lamps; i++) { float t = lampAt(o, d, lamps[i]); if (t > 0 && t < far && (b > 0 || lamps[i].light.w > 0)) { far = t; lit = int(i); } }
            if (s.haze > 0) { float a = 1 - exp(-s.haze * min(far, 1e3f)); light += beta * a * s.hazeTint.rgb; beta *= 1 - a; }
            if (lit >= 0) { float m = 1; if (known > 0) { float p = 1 / (cone(o, lamps[lit]) * s.lamps); m = known * known / (known * known + p * p); } light += beta * lamps[lit].light.rgb * m; break; }
            if (!h.any) { light += beta * sky(s, d); break; }
            if (k + s.first < 128 && b == 0) { where_ += float4(dot(h.n, s.right.xyz), dot(h.n, s.up.xyz), dot(h.n, s.ahead.xyz), h.t);           // as seen by the eye: the frame of the body changes when a tip hands over
                colour += float4(h.flesh.rgb + h.glow.rgb * 14, 1);
                if (s.oldAhead.w > 0 && meshes[h.mesh].was) { device const float4 *w = meshes[h.mesh].was; float4 a = w[h.corner.x] * h.share.x + w[h.corner.y] * h.share.y + w[h.corner.z] * h.share.z; float3 v = h.p - s.eye.xyz; float z0 = dot(v, s.ahead.xyz), z1 = dot(a.xyz, s.oldAhead.xyz);
                    if (a.w > 0.999f && z0 > 0 && z1 > 0) { float2 now = float2(dot(v, s.right.xyz), dot(v, s.up.xyz)) / z0, old = float2(dot(a.xyz, s.oldRight.xyz), dot(a.xyz, s.oldUp.xyz)) / z1; way += float4((old - now) * s.focal * half_.y * float2(1, -1), length(a.xyz), 1); } } }
            if (h.kind == 1) { light += beta * h.glow.rgb; break; }
            bool outside = dot(h.g, d) < 0; float3 n = outside ? h.n : -h.n, g = outside ? h.g : -h.g; { float t = dot(n, -d); if (t < 0.06f) n = normalize(n - d * (0.06f - t)); }        // the smooth normal may not look away from the eye
                float c = clamp(dot(n, -d), 0.02f, 1.0f);
            float3 F = mirror(c, s.coat, s.film * h.glow.w); float pr = clamp(max(F.x, max(F.y, F.z)), 0.04f, 0.9f);
            if (some(q) < pr) {
                float al = s.rough * s.rough; float2 u = some2(q); float ct = sqrt((1 - u.x) / (1 + (al * al - 1) * u.x)), st = sqrt(max(1 - ct * ct, 0.0f)), ph = 6.2831853f * u.y; float3 A, B; frame(n, A, B); float3 m = A * (st * cos(ph)) + B * (st * sin(ph)) + n * ct, r = reflect(d, m);
                if (dot(r, g) <= 0) r = normalize(r - g * (2 * dot(r, g) - 1e-3f)); float ci = max(dot(n, r), 0.02f), cm = max(dot(-d, m), 1e-4f); float kk = al * 0.5f, G = (c / (c * (1 - kk) + kk)) * (ci / (ci * (1 - kk) + kk)); beta *= F / pr * min(G * cm / (c * max(ct, 1e-3f)), 4.0f); o = off(h.p, g); d = r; known = -1; continue;
            }
            beta *= (1 - F) / (1 - pr); float3 p = h.p, en = n, eg = g; bool out = true;
            if (h.kind == 0) {
                // Into the flesh. How far light goes between two turns, and how much is lost at each, follow from the colour the flesh is to have (Chiang et al. 2016).
                float3 A = clamp(h.flesh.rgb, 0.01f, 0.985f), albedo = 1 - exp(-5.09406f * A + 2.61188f * A * A - 4.31805f * A * A * A), sc = 1.9f - A + 3.5f * (A - 0.8f) * (A - 0.8f); float3 dense = 1 / max(h.flesh.w * float3(1.0f, 0.68f, 0.45f) * sc, 1e-6f);
                float3 x = off(h.p, -g), v = lobe(-n, some2(q)); out = false;
                for (uint step = 0; step < s.wander; step++) {
                    float3 wc = beta * albedo; float ws = wc.x + wc.y + wc.z; if (!(ws > 1e-7f)) break; wc /= ws; float r = some(q); uint ch = r < wc.x ? 0 : r < wc.x + wc.y ? 1 : 2; float t = -log(max(1 - some(q), 1e-7f)) / dense[ch];
                    Hit y = find(x, v, t, world, meshes, placed, false); float3 T = exp(-dense * min(y.t, t));
                    if (y.any) {
                        beta *= T / max(dot(wc, T), 1e-9f);
                        if (y.kind == 1) { light += beta * y.glow.rgb; break; }
                        if (dot(y.g, v) > 0) { p = y.p; en = y.n; eg = y.g; out = true; break; }
                        x = off(y.p, -y.g); continue;                      // into another part of the same body: it goes on
                    }
                    float3 pd = dense * T; beta *= albedo * pd / max(dot(wc, pd), 1e-9f); light += beta * h.glow.rgb; x += v * t; v = ball(some2(q));
                    if (step > 6) { float keep = min(max(beta.x, max(beta.y, beta.z)), 0.98f); if (some(q) > keep) break; beta /= keep; }
                }
            } else beta *= h.flesh.rgb;
            if (!out) break;
            float3 from = off(p, eg);
            if (s.lamps > 0) { uint i = min(uint(some(q) * s.lamps), s.lamps - 1); Lamp l = lamps[i]; float3 v = l.place.xyz - from; float dd = length(v); if (dd > l.place.w * 1.001f) { float cm = sqrt(max(1 - l.place.w * l.place.w / (dd * dd), 0.0f)); float2 u = some2(q); float ct = 1 - u.x * (1 - cm), st = sqrt(max(1 - ct * ct, 0.0f)); float3 A, B; frame(v / dd, A, B); float3 r = A * (st * cos(6.2831853f * u.y)) + B * (st * sin(6.2831853f * u.y)) + v / dd * ct; float cs = dot(r, en); if (cs > 0 && dot(r, eg) > 0) { float t = lampAt(from, r, l); if (t > 0 && open(from, r, t * 0.9999f, world)) { float pl = 1 / (6.2831853f * max(1 - cm, 1e-7f) * s.lamps), pb = cs / 3.14159265f, m = pl * pl / (pl * pl + pb * pb); light += beta * l.light.rgb * (cs / 3.14159265f) * m / pl * exp(-s.haze * t); } } } }
            d = lobe(en, some2(q)); if (dot(d, eg) <= 0) d = normalize(d - eg * (2 * dot(d, eg) - 1e-3f)); known = max(dot(d, en), 1e-4f) / 3.14159265f; o = from;
            if (b > 1) { float keep = clamp(max(beta.x, max(beta.y, beta.z)), 0.05f, 0.98f); if (some(q) > keep) break; beta /= keep; }
        }
        float m = max(light.x, max(light.y, light.z)); if (!(m < 1e6f)) light = 0; else if (m > 2.8f) light *= 2.8f / m; total += light;
    }
    if (s.first == 0) { sum.write(float4(total, s.count), id); guide.write(where_, id); skin.write(colour, id); moved.write(way, id); } else { sum.write(sum.read(id) + float4(total, s.count), id); if (s.first < 128) { guide.write(guide.read(id) + where_, id); skin.write(skin.read(id) + colour, id); moved.write(moved.read(id) + way, id); } }
}
/// Light found in the pictures before is carried along with the skin as it grows and with the eye as it moves, and the new is mixed in. (Added for the meristem.)
struct Keep { uint most, u0, u1, u2; };
kernel void carry(texture2d<float, access::read> sum [[texture(0)]], texture2d<float, access::read> guide [[texture(1)]], texture2d<float, access::read> skin [[texture(2)]], texture2d<float, access::read> moved [[texture(3)]], texture2d<float, access::read> past [[texture(4)]], texture2d<float, access::read> pastGuide [[texture(5)]], texture2d<float, access::write> to [[texture(6)]], texture2d<float, access::write> toGuide [[texture(7)]], constant Keep &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float4 a = sum.read(id), g = guide.read(id); float n = max(skin.read(id).w, 1.0f); a.rgb /= max(a.w, 1.0f); g /= n; float3 out = a.rgb; float count = 1; int2 top = int2(sum.get_width() - 1, sum.get_height() - 1);
    // At an edge a pixel shows two things that move differently: it goes with the nearer. How colours and distances vary around it says which of the old light still holds.
    float4 m = 0; float front = 1e30f, lo = 1e30f, hi = 0; float3 mean = 0, square = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { uint2 q = uint2(clamp(int2(id) + int2(x, y), int2(0), top)); float4 v = moved.read(q), b = sum.read(q); b.rgb /= max(b.w, 1.0f); mean += b.rgb / 9; square += b.rgb * b.rgb / 9; float s = skin.read(q).w; if (v.w > 0.5f * s && s > 0) { v.xyz /= v.w; float d = guide.read(q).w / s; lo = min(lo, v.z); hi = max(hi, v.z); if (d < front) { front = d; m = float4(v.xyz, 1); } } }
    if (m.w > 0) { float2 at = float2(id) + m.xy, f0 = floor(at), f = at - f0; float4 all = 0; float weight = 0; float3 sd = sqrt(max(square - mean * mean, 0.0f)) * 1.5f + mean * 0.02f;
        float4 wx = float4(((-0.5f * f.x + 1) * f.x - 0.5f) * f.x, (1.5f * f.x - 2.5f) * f.x * f.x + 1, ((-1.5f * f.x + 2) * f.x + 0.5f) * f.x, (0.5f * f.x - 0.5f) * f.x * f.x), wy = float4(((-0.5f * f.y + 1) * f.y - 0.5f) * f.y, (1.5f * f.y - 2.5f) * f.y * f.y + 1, ((-1.5f * f.y + 2) * f.y + 0.5f) * f.y, (0.5f * f.y - 0.5f) * f.y * f.y); float old = 0;
        if (int(f0.x) >= 0 && int(f0.y) >= 0 && int(f0.x) < top.x && int(f0.y) < top.y) for (int y = -1; y <= 2; y++) for (int x = -1; x <= 2; x++) { uint2 q = uint2(clamp(int2(f0) + int2(x, y), int2(0), top)); float4 h = past.read(q); if (x >= 0 && x < 2 && y >= 0 && y < 2) { float d = pastGuide.read(q).w, w = (x ? f.x : 1 - f.x) * (y ? f.y : 1 - f.y); weight += w * (d > lo * 0.96f && d < hi * 1.04f ? 1.0f : 0.0f); old += h.w * w; } all += h * wx[x + 1] * wy[y + 1]; }
        if (weight > 0.25f) { float3 kept = clamp(all.rgb, mean - sd, mean + sd); float strange = length(all.rgb - kept) / (length(mean) + 1e-4f); count = min(old * smoothstep(0.2f, 0.7f, weight) * (1 - 0.7f * smoothstep(0.05f, 0.5f, strange)), float(c.most)) + 1; count = max(count, 1.0f); out = mix(kept, a.rgb, 1 / count); } }
    to.write(float4(out, count), id); toGuide.write(g, id);
}
/// Takes out what grain is left. `gauge` finds how strong the grain is around each point; `settle` lets neighbours lend their light where form, flesh and glow
/// are the same and where the light differs by no more than grain would explain. Alpha carries the variance. (Rewritten for the meristem.)
struct Calm { int stride; float bright, turn, flesh; uint last, u0, u1, u2; };
static float luma(float3 c) { return dot(c, float3(0.3f, 0.6f, 0.1f)); }
static float alike(float4 g, float4 h, float4 k, float4 m, constant Calm &c, float far) { float firm = dot(g.xyz, g.xyz); return exp(-distance_squared(g.xyz, h.xyz) * c.turn * (0.15f + firm * firm) - distance_squared(k.rgb, m.rgb) * c.flesh - abs(g.w - h.w) / (0.02f * g.w * (1 + far) + 1e-6f)); }
kernel void gauge(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float, access::read> guide [[texture(2)]], texture2d<float, access::read> skin [[texture(3)]], constant Calm &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float4 a = from.read(id), g = guide.read(id), k = skin.read(id); float n = max(k.w, 1.0f); g /= n; k /= n; float m1 = 0, m2 = 0, sum = 0; float3 mean = 0; int2 top = int2(from.get_width() - 1, from.get_height() - 1);
    for (int y = -3; y <= 3; y++) for (int x = -3; x <= 3; x++) { if (!x && !y) continue; uint2 q = uint2(clamp(int2(id) + int2(x, y), int2(0), top)); float4 b = from.read(q), h = guide.read(q), m = skin.read(q); float nn = max(m.w, 1.0f); h /= nn; m /= nn; float l = luma(b.rgb), w = alike(g, h, k, m, c, length(float2(x, y))) + 1e-4f; m1 += l * w; m2 += l * l * w; mean += b.rgb * w; sum += w; }
    m1 /= sum; m2 /= sum; mean /= sum; float v = max(m2 - m1 * m1, 0.0f), l = luma(a.rgb), top3 = m1 + 2.5f * sqrt(v); if (l > top3) a.rgb *= top3 / l; to.write(float4(a.rgb, v), id);
}
kernel void settle(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float, access::read> guide [[texture(2)]], texture2d<float, access::read> skin [[texture(3)]], constant Calm &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float4 a = from.read(id), g = guide.read(id), k = skin.read(id); float n = max(k.w, 1.0f); g /= n; k /= n; int2 top = int2(from.get_width() - 1, from.get_height() - 1); float v = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) v += from.read(uint2(clamp(int2(id) + int2(x, y), int2(0), top))).w * (x ? 1.0f : 2.0f) * (y ? 1.0f : 2.0f) / 16;
    float la = luma(a.rgb), soft = c.bright * sqrt(v) + 1e-4f, sum = 0, var = 0; float3 all = 0; const float w[3] = { 0.375f, 0.25f, 0.0625f };
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { uint2 q = uint2(clamp(int2(id) + int2(x, y) * c.stride, int2(0), top)); float4 b = from.read(q), h = guide.read(q), m = skin.read(q); float nn = max(m.w, 1.0f); h /= nn; m /= nn;
        float e = w[abs(x)] * w[abs(y)] * ((x || y) ? alike(g, h, k, m, c, length(float2(x, y)) * c.stride) * exp(-abs(la - luma(b.rgb)) / soft) : 1.0f); all += b.rgb * e; var += b.w * e * e; sum += e; }
    to.write(float4(all / sum, c.last ? 1.0f : var / (sum * sum)), id);
}
struct Print { float exposure, bloom, contrast, colour; float edge, unused0, unused1, unused2; };
kernel void shrink(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { constexpr sampler m(filter::linear, address::clamp_to_edge); float2 s = 1 / float2(to.get_width(), to.get_height()), u = (float2(id) + 0.5f) * s; float4 a = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) a += from.sample(m, u + float2(x, y) * s * 0.5f) * (x ? 1.0f : 2.0f) * (y ? 1.0f : 2.0f); a /= 16; to.write(float4(a.rgb / max(a.w, 1e-6f), 1), id); }
kernel void develop(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], array<texture2d<float, access::sample>, 6> soft [[texture(2)]], constant Print &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge); float2 u = (float2(id) + 0.5f) / float2(to.get_width(), to.get_height()); float4 a = from.sample(m, u); float3 c = a.rgb / max(a.w, 1e-6f), b = 0; for (int i = 0; i < 6; i++) b += soft[i].sample(m, u).rgb / 6; c = mix(c, b, p.bloom) * p.exposure; float2 v = u * 2 - 1; c *= 1 - p.edge * dot(v, v) * 0.5f;
    // Film: a soft shoulder in each colour, so that strong amber turns to gold and ivory; a firm toe; a little of each colour bleeds into the others.
    c = max(c, 0.0f); c = c * 0.90f + dot(c, float3(0.40f, 0.45f, 0.15f)) * 0.10f; c = pow(c / 0.18f, p.contrast) * 0.18f; c = c * (2.51f * c + 0.03f) / (c * (2.43f * c + 0.59f) + 0.14f); float l = dot(c, float3(0.2126f, 0.7152f, 0.0722f)); c = max(l + (c - l) * p.colour, 0.0f); c *= mix(float3(1.10f, 0.94f, 0.96f), float3(1.0f, 0.985f, 1.04f), smoothstep(0.02f, 0.55f, l)); c = select(1.055f * pow(c, 1 / 2.4f) - 0.055f, c * 12.92f, c < 0.0031308f);
    uint n = id.x * 1973u + id.y * 9277u + 1u; c = saturate(c) + (some(n) - 0.5f) / 255; to.write(float4(saturate(c), 1), id);
}
