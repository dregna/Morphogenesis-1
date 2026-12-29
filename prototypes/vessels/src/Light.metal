#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal; using namespace raytracing;
// A path tracer for living tissue. Light enters the skin, wanders inside it, and leaves it elsewhere. Nothing is faked but the end of a path after its last bounce.

struct Mesh { device const packed_float3 *place; device const packed_float3 *normal; device const float4 *flesh; device const float4 *glow; device const packed_uint3 *corner; device const packed_float3 *was; uint kind, pad; };   // kind 0 tissue, 1 source of light, 2 solid
struct Placed { float4x4 turn; float4 tint; uint mesh, first, unused1, unused2; };     // object to world; tint.rgb times the flesh, tint.w times the glow
struct Lamp { float4 place; float4 light; };                       // centre and radius; radiance, w: seen by the camera
struct Scene { float4 eye, right, up, ahead; float4 skyLow, skyHigh; uint width, height, first, count; uint lamps, bounces, seed, wander; float focal, lens, focus, reach; float film, coat, rough, haze; float4 hazeTint; };

static uint next(thread uint &s) { s = s * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
static float some(thread uint &s) { return float(next(s) >> 8) * (1.0f / 16777216.0f); }
static float2 some2(thread uint &s) { float a = some(s); return float2(a, some(s)); }
static void frame(float3 n, thread float3 &a, thread float3 &b) { float s = n.z >= 0 ? 1.0f : -1.0f, c = -1 / (s + n.z), d = n.x * n.y * c; a = float3(1 + s * n.x * n.x * c, s * d, -s * n.x); b = float3(d, s + n.y * n.y * c, -n.y); }
static float3 lobe(float3 n, float2 u) { float r = sqrt(u.x), p = 6.2831853f * u.y; float3 a, b; frame(n, a, b); return normalize(a * (r * cos(p)) + b * (r * sin(p)) + n * sqrt(max(1 - u.x, 0.0f))); }
static float3 ball(float2 u) { float z = 1 - 2 * u.x, r = sqrt(max(1 - z * z, 0.0f)), p = 6.2831853f * u.y; return float3(r * cos(p), r * sin(p), z); }
static float3 off(float3 p, float3 n) { float e = 6e-6f * max(abs(p.x), max(abs(p.y), abs(p.z))) + 1e-9f; return p + n * e; }
static float3 sky(constant Scene &s, float3 d) { return mix(s.skyLow.rgb, s.skyHigh.rgb, smoothstep(-0.6f, 1.0f, d.y)); }
/// Light thrown back by the wet film on the skin, for each of three colours. A film as thin as light's own waves gives it colour.
static float3 mirror(float c, float ior, float film) {
    float g = sqrt(max(ior * ior - 1 + c * c, 0.0f)), a = (g - c) / (g + c), b = (c * (g + c) - 1) / (c * (g - c) + 1); float plain = 0.5f * a * a * (1 + b * b);
    if (film <= 0) return plain;
    float inner = sqrt(1 - (1 - c * c) / (1.33f * 1.33f)); float3 phase = 4 * 3.14159265f * 1.33f * film * inner / float3(610, 545, 460);
    return saturate(plain * (1 - 0.85f * cos(phase)));
}
struct Hit { bool any; float t; float3 p, n, g; float4 flesh, glow; uint kind; };
static Hit find(float3 o, float3 d, float far, instance_acceleration_structure world, device const Mesh *meshes, device const Placed *placed) {
    ray r; r.origin = o; r.direction = d; r.min_distance = 0; r.max_distance = far; intersector<triangle_data, instancing> i; i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque);
    auto x = i.intersect(r, world); Hit h; h.any = x.type != intersection_type::none; if (!h.any) { h.t = far; return h; }
    device const Placed &q = placed[x.instance_id]; device const Mesh &m = meshes[q.mesh]; uint3 c = uint3(m.corner[q.first + x.primitive_id]); float2 b = x.triangle_barycentric_coord; float3 w = float3(1 - b.x - b.y, b.x, b.y);
    float3 A = float3(m.place[c.x]), B = float3(m.place[c.y]), C = float3(m.place[c.z]); float3x3 t = float3x3(q.turn[0].xyz, q.turn[1].xyz, q.turn[2].xyz);
    h.t = x.distance; h.p = (q.turn * float4(A * w.x + B * w.y + C * w.z, 1)).xyz; h.g = normalize(t * cross(B - A, C - A)); float3 n = t * (float3(m.normal[c.x]) * w.x + float3(m.normal[c.y]) * w.y + float3(m.normal[c.z]) * w.z); float l = length(n); h.n = l > 0 ? n / l : h.g; if (dot(h.n, h.g) < 0) h.g = -h.g;
    h.flesh = (m.flesh[c.x] * w.x + m.flesh[c.y] * w.y + m.flesh[c.z] * w.z) * float4(q.tint.rgb, 1); h.glow = (m.glow[c.x] * w.x + m.glow[c.y] * w.y + m.glow[c.z] * w.z) * float4(q.tint.www, 1); h.kind = m.kind; return h;
}
static bool open(float3 o, float3 d, float far, instance_acceleration_structure world) { ray r; r.origin = o; r.direction = d; r.min_distance = 0; r.max_distance = far; intersector<triangle_data, instancing> i; i.accept_any_intersection(true); i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque); return i.intersect(r, world).type == intersection_type::none; }
static float lampAt(float3 o, float3 d, Lamp l) { float3 v = l.place.xyz - o; float b = dot(v, d), q = b * b - dot(v, v) + l.place.w * l.place.w; if (q < 0) return -1; q = sqrt(q); return b - q > 0 ? b - q : -1; }
static float cone(float3 o, Lamp l) { float3 v = l.place.xyz - o; float s = l.place.w * l.place.w / max(dot(v, v), 1e-9f); return s >= 1 ? 6.2831853f : 6.2831853f * (1 - sqrt(1 - s)); }

kernel void trace(texture2d<float, access::read_write> sum [[texture(0)]], texture2d<float, access::read_write> guide [[texture(1)]], texture2d<float, access::read_write> skin [[texture(2)]], texture2d<float, access::read_write> spread [[texture(3)]], constant Scene &s [[buffer(0)]], instance_acceleration_structure world [[buffer(1)]], device const Mesh *meshes [[buffer(2)]], device const Placed *placed [[buffer(3)]], device const Lamp *lamps [[buffer(4)]], constant uint2 &from_ [[buffer(5)]], uint2 id [[thread_position_in_grid]]) { id += from_;
    float3 total = 0; float4 where_ = 0, colour = 0, wide = 0;
    for (uint k = 0; k < s.count; k++) {
        uint q = id.x; next(q); q ^= id.y * 0x9E3779B9u; next(q); q ^= (s.first + k) * 0x85EBCA6Bu; next(q); q ^= s.seed * 0xC2B2AE35u; next(q); next(q);
        float2 j = some2(q), at = ((float2(id) + j) / float2(s.width, s.height) * 2 - 1) * float2(float(s.width) / s.height, -1), w = some2(q);
        float3 d = normalize(s.ahead.xyz * s.focal + s.right.xyz * at.x + s.up.xyz * at.y), o = s.eye.xyz; float lr = sqrt(w.x) * s.lens, la = 6.2831853f * w.y; float3 goal = o + d * (s.focus / dot(d, s.ahead.xyz)); o += s.right.xyz * lr * cos(la) + s.up.xyz * lr * sin(la); d = normalize(goal - o);
        float3 beta = 1, light = 0; float known = -1;     // `known`: how likely the last turn was, where lamps were also asked directly
        for (uint b = 0; b <= s.bounces; b++) {
            Hit h = find(o, d, s.reach, world, meshes, placed); float far = h.t; int lit = -1; for (uint i = 0; i < s.lamps; i++) { float t = lampAt(o, d, lamps[i]); if (t > 0 && t < far && (b > 0 || lamps[i].light.w > 0)) { far = t; lit = int(i); } }
            if (s.haze > 0) { float a = 1 - exp(-s.haze * min(far, 1e3f)); light += beta * a * s.hazeTint.rgb; beta *= 1 - a; }
            if (lit >= 0) { float m = 1; if (known > 0) { float p = 1 / (cone(o, lamps[lit]) * s.lamps); m = known * known / (known * known + p * p); } light += beta * lamps[lit].light.rgb * m; break; }
            if (!h.any) { light += beta * sky(s, d); break; }
            if (k + s.first < 64 && b == 0) { where_ += float4(h.n, h.t); colour += float4(h.flesh.rgb, 1); wide.y += dot(h.glow.rgb, float3(0.3f, 0.6f, 0.1f)); }
            if (h.kind == 1) { light += beta * h.glow.rgb; break; }
            bool outside = dot(h.g, d) < 0; float3 n = outside ? h.n : -h.n, g = outside ? h.g : -h.g; { float a = dot(n, d); if (a > -0.04f) n = normalize(n - d * (a + 0.04f)); }      // the smooth normal may not turn away from who looks
            float c = clamp(dot(n, -d), 0.02f, 1.0f);
            float3 F = mirror(c, s.coat, s.film * h.glow.w); float pr = clamp(max(F.x, max(F.y, F.z)), 0.04f, 0.9f);
            if (some(q) < pr) {
                float al = s.rough * s.rough; float2 u = some2(q); float ct = sqrt((1 - u.x) / (1 + (al * al - 1) * u.x)), st = sqrt(max(1 - ct * ct, 0.0f)), ph = 6.2831853f * u.y; float3 A, B; frame(n, A, B); float3 m = A * (st * cos(ph)) + B * (st * sin(ph)) + n * ct, r = reflect(d, m);
                float ci = dot(n, r), cm = max(dot(-d, m), 1e-4f); if (dot(r, g) < 0.002f) { r = normalize(r - g * (1.8f * dot(r, g) - 0.01f)); ci = dot(n, r); } ci = max(ci, 0.02f);      // a wet skin does not swallow light at a flat angle: what would go under is thrown back
                 (void)cm; (void)ct; beta *= F / pr;          // no loss between the fine bumps of the skin: what one throws back, the next throws on
                o = off(h.p, g); d = r; known = -1; continue;
            }
            beta *= (1 - F) / (1 - pr); float3 p = h.p, en = n, eg = g; bool out = true;
            if (h.kind == 0) {
                // Into the flesh. How far light goes between two turns, and how much is lost at each, follow from the colour the flesh is to have (Chiang et al. 2016).
                float3 A = clamp(h.flesh.rgb, 0.01f, 0.985f), albedo = 1 - exp(-5.09406f * A + 2.61188f * A * A - 4.31805f * A * A * A), sc = 1.9f - A + 3.5f * (A - 0.8f) * (A - 0.8f); float3 dense = 1 / max(h.flesh.w * float3(1.0f, 0.76f, 0.52f) * sc, 1e-6f);
                float3 x = off(h.p, -g), v = lobe(-n, some2(q)); out = false;
                for (uint step = 0; step < s.wander; step++) {
                    float3 wc = beta * albedo; float ws = wc.x + wc.y + wc.z; if (!(ws > 1e-7f)) break; wc /= ws; float r = some(q); uint ch = r < wc.x ? 0 : r < wc.x + wc.y ? 1 : 2; float t = -log(max(1 - some(q), 1e-7f)) / dense[ch];
                    Hit y = find(x, v, t, world, meshes, placed); float3 T = exp(-dense * min(y.t, t));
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
            d = lobe(en, some2(q)); if (dot(d, eg) <= 0) break; known = max(dot(d, en), 1e-4f) / 3.14159265f; o = from;
            if (b > 1) { float keep = clamp(max(beta.x, max(beta.y, beta.z)), 0.05f, 0.98f); if (some(q) > keep) break; beta /= keep; }
        }
        float m = max(light.x, max(light.y, light.z)); if (!(m < 1e6f)) light = 0; else if (m > 24) light *= 24 / m; total += light; float lum = dot(light, float3(0.3f, 0.6f, 0.1f)); wide.x += lum * lum;
    }
    if (s.first == 0) { sum.write(float4(total, s.count), id); guide.write(where_, id); skin.write(colour, id); spread.write(wide, id); } else { spread.write(spread.read(id) + wide, id); sum.write(sum.read(id) + float4(total, s.count), id); if (s.first < 64) { guide.write(guide.read(id) + where_, id); skin.write(skin.read(id) + colour, id); } }
}
/// What the eye meets first, without any grain: how deep, which way it faces, what it is made of, and where in the last picture it was. The denoiser needs it.
struct Then { float4 right, up, ahead; float near; float unused0, unused1, unused2; };
kernel void first(texture2d<float, access::write> deep [[texture(0)]], texture2d<float, access::write> moved [[texture(1)]], texture2d<float, access::write> facing [[texture(2)]], texture2d<float, access::write> matt [[texture(3)]], texture2d<float, access::write> shiny [[texture(4)]], texture2d<float, access::write> rough [[texture(5)]], constant Scene &s [[buffer(0)]], instance_acceleration_structure world [[buffer(1)]], device const Mesh *meshes [[buffer(2)]], device const Placed *placed [[buffer(3)]], constant Then &z [[buffer(4)]], uint2 id [[thread_position_in_grid]]) {
    float2 size = float2(s.width, s.height), at = ((float2(id) + 0.5f) / size * 2 - 1) * float2(size.x / size.y, -1); float3 d = normalize(s.ahead.xyz * s.focal + s.right.xyz * at.x + s.up.xyz * at.y); ray r; r.origin = s.eye.xyz; r.direction = d; r.min_distance = 0; r.max_distance = s.reach; intersector<triangle_data, instancing> i; i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque); auto x = i.intersect(r, world);
    if (x.type == intersection_type::none) { deep.write(0, id); moved.write(0, id); facing.write(float4(-d, 0), id); matt.write(0, id); shiny.write(0, id); rough.write(1, id); return; }
    device const Mesh &m = meshes[placed[x.instance_id].mesh]; uint3 c = uint3(m.corner[placed[x.instance_id].first + x.primitive_id]); float2 b = x.triangle_barycentric_coord; float3 w = float3(1 - b.x - b.y, b.x, b.y); float3 p = s.eye.xyz + d * x.distance, n = normalize(float3(m.normal[c.x]) * w.x + float3(m.normal[c.y]) * w.y + float3(m.normal[c.z]) * w.z + 1e-12f); if (dot(n, d) > 0) n = -n; float4 f = m.flesh[c.x] * w.x + m.flesh[c.y] * w.y + m.flesh[c.z] * w.z, g = m.glow[c.x] * w.x + m.glow[c.y] * w.y + m.glow[c.z] * w.z;
    float3 q = float3(m.was[c.x]) * w.x + float3(m.was[c.y]) * w.y + float3(m.was[c.z]) * w.z; float qz = max(dot(q, z.ahead.xyz), 1e-6f); float2 old = float2(dot(q, z.right.xyz), dot(q, z.up.xyz)) / qz * s.focal * float2(size.y / size.x, -1), now = at * float2(size.y / size.x, -1);
    deep.write(z.near / max(dot(p - s.eye.xyz, s.ahead.xyz), z.near), id); moved.write(float4((old - now) * 0.5f * size, 0, 0), id); facing.write(float4(n, 0), id); matt.write(float4(saturate(f.rgb), 1), id); shiny.write(float4(mirror(clamp(dot(n, -d), 0.05f, 1.0f), s.coat, s.film * g.w), 1), id); rough.write(s.rough, id);
}
kernel void share(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { float4 a = from.read(id); to.write(float4(a.rgb / max(a.w, 1.0f), 1), id); }
kernel void solid(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { to.write(float4(max(from.read(id).rgb, 0.0f), 1), id); }
/// Takes out what grain is left: neighbours lend their light where form and flesh are the same.
struct Calm { int stride; float bright, turn, flesh; };
kernel void settle(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float, access::read> guide [[texture(2)]], texture2d<float, access::read> skin [[texture(3)]], constant Calm &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float4 a = from.read(id); a /= max(a.w, 1.0f); float4 g = guide.read(id), k = skin.read(id); float n = max(k.w, 1.0f); g /= n; k /= n; 
    if (c.stride == 1) {      // a lone spark, brighter (or darker) than all but one of its eight neighbours, is brought back among them
        float3 hi = -1e9f, hi2 = -1e9f, lo = 1e9f, lo2 = 1e9f; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { if (!x && !y) continue; float4 b = from.read(uint2(clamp(int2(id) + int2(x, y), int2(0), int2(from.get_width() - 1, from.get_height() - 1)))); float3 v = b.rgb / max(b.w, 1.0f); hi2 = max(hi2, min(hi, v)); hi = max(hi, v); lo2 = min(lo2, max(lo, v)); lo = min(lo, v); }
        a.rgb = clamp(a.rgb, lo2, hi2); }
    float3 all = 0; float sum = 0; const float w[3] = { 0.375f, 0.25f, 0.0625f }; float la = log(1e-3f + dot(a.rgb, float3(0.3f, 0.6f, 0.1f)));
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { int2 q = clamp(int2(id) + int2(x, y) * c.stride, int2(0), int2(from.get_width() - 1, from.get_height() - 1)); float4 b = from.read(uint2(q)); b /= max(b.w, 1.0f); float4 h = guide.read(uint2(q)), m = skin.read(uint2(q)); float nn = max(m.w, 1.0f); h /= nn; m /= nn;
        float lb = log(1e-3f + dot(b.rgb, float3(0.3f, 0.6f, 0.1f))), e = w[abs(x)] * w[abs(y)] * exp(-(la - lb) * (la - lb) * c.bright - distance_squared(g.xyz, h.xyz) * c.turn - distance_squared(k.rgb, m.rgb) * c.flesh); all += b.rgb * e; sum += e; }
    to.write(float4(all / max(sum, 1e-6f), 1), id);
}
// ---- the grain. A picture remembers those before it: each point of the skin knows where it was one tick ago, so its light is averaged over the last few ticks. What grain is left is spread among neighbours of like form, flesh and glow, no further than the measured uncertainty of their light allows.
struct Memory { float most, wide, unused0, unused1; };
constant float3 LUM = float3(0.3f, 0.6f, 0.1f);
static float4 smooth4(texture2d<float, access::sample> t, float2 p) {     // Catmull-Rom, so that remembering does not blur
    constexpr sampler m(filter::linear, address::clamp_to_edge, coord::normalized); float2 n = float2(t.get_width(), t.get_height()), c = floor(p - 0.5f) + 0.5f, f = p - c, w0 = f * (-0.5f + f * (1 - 0.5f * f)), w1 = 1 + f * f * (-2.5f + 1.5f * f), w2 = f * (0.5f + f * (2 - 1.5f * f)), w3 = f * f * (-0.5f + 0.5f * f), w12 = w1 + w2, t0 = (c - 1) / n, t3 = (c + 2) / n, t12 = (c + w2 / w12) / n;
    float4 a = t.sample(m, float2(t12.x, t0.y)) * w12.x * w0.y + t.sample(m, float2(t0.x, t12.y)) * w0.x * w12.y + t.sample(m, t12) * w12.x * w12.y + t.sample(m, float2(t3.x, t12.y)) * w3.x * w12.y + t.sample(m, float2(t12.x, t3.y)) * w12.x * w3.y; return a / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y);
}
kernel void remember(texture2d<float, access::read> sum [[texture(0)]], texture2d<float, access::read> guide [[texture(1)]], texture2d<float, access::read> skin [[texture(2)]], texture2d<float, access::read> spread [[texture(3)]], texture2d<float, access::read> moved [[texture(4)]], texture2d<float, access::sample> old [[texture(5)]], texture2d<float, access::sample> oldForm [[texture(6)]], texture2d<float, access::write> now [[texture(7)]], texture2d<float, access::write> form [[texture(8)]], texture2d<float, access::write> doubt [[texture(9)]], constant Memory &m [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    int2 size = int2(sum.get_width(), sum.get_height()); float4 s = sum.read(id); float n = max(s.w, 1.0f); float3 c = s.rgb / n; float l = dot(c, LUM), v = max(spread.read(id).x / n - l * l, 0.0f) / n, k = max(skin.read(id).w, 1.0f); float4 g = guide.read(id) / k; form.write(g, id);
    float3 a = 0, b = 0; for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { float4 q = sum.read(uint2(clamp(int2(id) + int2(x, y), int2(0), size - 1))); float3 z = q.rgb / max(q.w, 1.0f); a += z; b += z * z; } a /= 25; b = sqrt(max(b / 25 - a * a, 0.0f));
    float2 p = float2(id) + 0.5f + moved.read(id).xy; float age = 1; if (m.most > 1 && all(p > 0.5f) && all(p < float2(size) - 0.5f)) { constexpr sampler near(filter::nearest, address::clamp_to_edge, coord::pixel); float4 f = oldForm.sample(near, p), h = smooth4(old, p); float was = old.sample(near, p).w;
        if (was > 0 && f.w > 0 && abs(log(f.w / max(g.w, 1e-6f))) < 0.06f && dot(f.xyz, g.xyz) > 0.75f * length(f.xyz) * length(g.xyz)) { age = min(was + 1, m.most); float3 z = clamp(h.rgb, a - b * m.wide, a + b * m.wide); c = mix(z, c, 1 / age); } }
    c = select(max(c, 0.0f), max(a, 0.0f), !(dot(c, LUM) < 1e8f)); now.write(float4(c, age), id); doubt.write(float4(v / age, 0, 0, 0), id);
}
struct Spread { int stride; float light, turn, flesh; };
kernel void soften(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float, access::read> guide [[texture(2)]], texture2d<float, access::read> skin [[texture(3)]], texture2d<float, access::read> spread [[texture(4)]], texture2d<float, access::read> doubt [[texture(5)]], texture2d<float, access::write> doubt2 [[texture(6)]], constant Spread &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    int2 size = int2(from.get_width(), from.get_height()); float3 a = from.read(id).rgb; float n = max(skin.read(id).w, 1.0f); float4 g = guide.read(id) / n; float3 k = skin.read(id).rgb / n; float e0 = log(1e-3f + spread.read(id).y / n), la = dot(a, LUM), dv = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) dv += doubt.read(uint2(clamp(int2(id) + int2(x, y), int2(0), size - 1))).x * (x ? 1 : 2) * (y ? 1 : 2) / 16.0f; float sd = c.light * sqrt(max(dv, 0.0f)) + 0.004f * max(la, 0.0f) + 1e-5f;
    float3 all = 0; float sum = 0, vs = 0; const float w[3] = { 0.375f, 0.25f, 0.0625f }; float slope = 0.03f + 0.012f * c.stride;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { uint2 q = uint2(clamp(int2(id) + int2(x, y) * c.stride, int2(0), size - 1)); float3 b = from.read(q).rgb; float nn = max(skin.read(q).w, 1.0f); float4 h = guide.read(q) / nn; float3 m = skin.read(q).rgb / nn; float e1 = log(1e-3f + spread.read(q).y / nn), dd = log(max(h.w, 1e-6f) / max(g.w, 1e-6f)) / slope;
        float e = w[abs(x)] * w[abs(y)] * exp(-abs(dot(b, LUM) - la) / sd - distance_squared(g.xyz, h.xyz) * c.turn - distance_squared(k, m) * c.flesh - dd * dd - (e1 - e0) * (e1 - e0) * 2.0f); all += b * e; sum += e; vs += e * e * doubt.read(q).x; }
    to.write(float4(all / max(sum, 1e-9f), 1), id); doubt2.write(float4(vs / max(sum * sum, 1e-12f), 0, 0, 0), id);
}
struct Print { float exposure, bloom, contrast, colour; float edge, unused0, unused1, unused2; };
kernel void shrink(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { constexpr sampler m(filter::linear, address::clamp_to_edge); float2 s = 1 / float2(to.get_width(), to.get_height()), u = (float2(id) + 0.5f) * s; float4 a = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) a += from.sample(m, u + float2(x, y) * s * 0.5f) * (x ? 1.0f : 2.0f) * (y ? 1.0f : 2.0f); a /= 16; to.write(float4(a.rgb / max(a.w, 1e-6f), 1), id); }
kernel void develop(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], array<texture2d<float, access::sample>, 6> soft [[texture(2)]], constant Print &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge); float2 u = (float2(id) + 0.5f) / float2(to.get_width(), to.get_height()); float4 a = from.sample(m, u); float3 c = a.rgb / max(a.w, 1e-6f), b = 0; for (int i = 0; i < 6; i++) b += soft[i].sample(m, u).rgb / 6; c = mix(c, b, p.bloom) * p.exposure; float2 v = u * 2 - 1; c *= 1 - p.edge * dot(v, v) * 0.5f;
    c = float3x3(float3(0.842479062f, 0.042328242f, 0.042375655f), float3(0.0784336f, 0.878468636f, 0.0784336f), float3(0.079223745f, 0.079166127f, 0.879142974f)) * c; c = saturate((log2(max(c, 1e-10f)) + 12.47393f) / 16.5f); float3 q = c * c, r = q * q; c = 15.5f * r * q - 40.14f * r * c + 31.96f * r - 6.868f * q * c + 0.4298f * q + 0.1191f * c - 0.00232f;
    float l = dot(c, float3(0.2126f, 0.7152f, 0.0722f)); c = pow(max(c, 0.0f), p.contrast); l = pow(max(l, 0.0f), p.contrast); c = l + (c - l) * p.colour; c = float3x3(float3(1.196879005f, -0.052896852f, -0.052971636f), float3(-0.098020881f, 1.15190313f, -0.09804345f), float3(-0.099029744f, -0.098961177f, 1.151073673f)) * c;
    uint n = id.x * 1973u + id.y * 9277u + 1u; c = saturate(c) + (some(n) - 0.5f) / 255; to.write(float4(saturate(c), 1), id);
}
