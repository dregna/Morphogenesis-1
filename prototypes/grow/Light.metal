#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal; using namespace raytracing;
// A path tracer for living tissue. Light enters the skin, wanders inside it, and leaves it elsewhere. Nothing is faked but the end of a path after its last bounce.

struct Mesh { device const packed_float3 *place; device const packed_float3 *normal; device const float4 *flesh; device const float4 *glow; device const packed_uint3 *corner; uint kind, pad; };   // kind 0 tissue, 1 source of light, 2 solid
struct Placed { float4x4 turn; float4 tint; uint mesh, unused0, unused1, unused2; };     // object to world; tint.rgb times the flesh, tint.w times the glow
struct Lamp { float4 place; float4 light; };                       // centre and radius; radiance, w: seen by the camera
struct Scene { float4 eye, right, up, ahead; float4 skyLow, skyHigh; uint width, height, first, count; uint lamps, bounces, seed, wander; float focal, lens, focus, reach; float film, coat, rough, haze; float4 hazeTint; };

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
struct Hit { bool any; float t; float3 p, n, g; float4 flesh, glow; uint kind; };
static Hit find(float3 o, float3 d, float far, instance_acceleration_structure world, device const Mesh *meshes, device const Placed *placed) {
    ray r; r.origin = o; r.direction = d; r.min_distance = 0; r.max_distance = far; intersector<triangle_data, instancing> i; i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque);
    auto x = i.intersect(r, world); Hit h; h.any = x.type != intersection_type::none; if (!h.any) { h.t = far; return h; }
    device const Placed &q = placed[x.instance_id]; device const Mesh &m = meshes[q.mesh]; uint3 c = uint3(m.corner[x.primitive_id]); float2 b = x.triangle_barycentric_coord; float3 w = float3(1 - b.x - b.y, b.x, b.y);
    float3 A = float3(m.place[c.x]), B = float3(m.place[c.y]), C = float3(m.place[c.z]); float3x3 t = float3x3(q.turn[0].xyz, q.turn[1].xyz, q.turn[2].xyz);
    h.t = x.distance; h.p = (q.turn * float4(A * w.x + B * w.y + C * w.z, 1)).xyz; h.g = normalize(t * cross(B - A, C - A)); float3 n = t * (float3(m.normal[c.x]) * w.x + float3(m.normal[c.y]) * w.y + float3(m.normal[c.z]) * w.z); float l = length(n); h.n = l > 0 ? n / l : h.g; if (dot(h.n, h.g) < 0) h.g = -h.g;
    h.flesh = (m.flesh[c.x] * w.x + m.flesh[c.y] * w.y + m.flesh[c.z] * w.z) * float4(q.tint.rgb, 1); h.glow = (m.glow[c.x] * w.x + m.glow[c.y] * w.y + m.glow[c.z] * w.z) * float4(q.tint.www, 1); h.kind = m.kind; return h;
}
static bool open(float3 o, float3 d, float far, instance_acceleration_structure world) { ray r; r.origin = o; r.direction = d; r.min_distance = 0; r.max_distance = far; intersector<triangle_data, instancing> i; i.accept_any_intersection(true); i.assume_geometry_type(geometry_type::triangle); i.force_opacity(forced_opacity::opaque); return i.intersect(r, world).type == intersection_type::none; }
static float lampAt(float3 o, float3 d, Lamp l) { float3 v = l.place.xyz - o; float b = dot(v, d), q = b * b - dot(v, v) + l.place.w * l.place.w; if (q < 0) return -1; q = sqrt(q); return b - q > 0 ? b - q : -1; }
static float cone(float3 o, Lamp l) { float3 v = l.place.xyz - o; float s = l.place.w * l.place.w / max(dot(v, v), 1e-9f); return s >= 1 ? 6.2831853f : 6.2831853f * (1 - sqrt(1 - s)); }

kernel void trace(texture2d<float, access::read_write> sum [[texture(0)]], texture2d<float, access::read_write> guide [[texture(1)]], texture2d<float, access::read_write> skin [[texture(2)]], constant Scene &s [[buffer(0)]], instance_acceleration_structure world [[buffer(1)]], device const Mesh *meshes [[buffer(2)]], device const Placed *placed [[buffer(3)]], device const Lamp *lamps [[buffer(4)]], uint2 id [[thread_position_in_grid]]) {
    float3 total = 0; float4 where_ = 0, colour = 0;
    for (uint k = 0; k < s.count; k++) {
        uint q = (id.x * 1973u + id.y * 9277u + (s.first + k) * 26699u + s.seed * 104729u) | 1u; next(q); q ^= id.x * 0x9E3779B9u ^ (id.y << 16); next(q);
        float2 j = some2(q), at = ((float2(id) + j) / float2(s.width, s.height) * 2 - 1) * float2(float(s.width) / s.height, -1), w = some2(q);
        float3 d = normalize(s.ahead.xyz * s.focal + s.right.xyz * at.x + s.up.xyz * at.y), o = s.eye.xyz; float lr = sqrt(w.x) * s.lens, la = 6.2831853f * w.y; float3 goal = o + d * (s.focus / dot(d, s.ahead.xyz)); o += s.right.xyz * lr * cos(la) + s.up.xyz * lr * sin(la); d = normalize(goal - o);
        float3 beta = 1, light = 0; float known = -1;     // `known`: how likely the last turn was, where lamps were also asked directly
        for (uint b = 0; b <= s.bounces; b++) {
            Hit h = find(o, d, s.reach, world, meshes, placed); float far = h.t; int lit = -1; for (uint i = 0; i < s.lamps; i++) { float t = lampAt(o, d, lamps[i]); if (t > 0 && t < far && (b > 0 || lamps[i].light.w > 0)) { far = t; lit = int(i); } }
            if (s.haze > 0) { float a = 1 - exp(-s.haze * min(far, 1e3f)); light += beta * a * s.hazeTint.rgb; beta *= 1 - a; }
            if (lit >= 0) { float m = 1; if (known > 0) { float p = 1 / (cone(o, lamps[lit]) * s.lamps); m = known * known / (known * known + p * p); } light += beta * lamps[lit].light.rgb * m; break; }
            if (!h.any) { light += beta * sky(s, d); break; }
            if (k + s.first < 64 && b == 0) { where_ += float4(h.n, h.t); colour += float4(h.flesh.rgb, 1); }
            if (h.kind == 1) { light += beta * h.glow.rgb; break; }
            bool outside = dot(h.g, d) < 0; float3 n = outside ? h.n : -h.n, g = outside ? h.g : -h.g; float c = clamp(dot(n, -d), 0.02f, 1.0f);
            float3 F = mirror(0.26f + 0.74f * c, s.coat, s.film * h.glow.w); float pr = clamp(max(F.x, max(F.y, F.z)), 0.04f, 0.9f);
            if (some(q) < pr) {
                float al = s.rough * s.rough; float2 u = some2(q); float ct = sqrt((1 - u.x) / (1 + (al * al - 1) * u.x)), st = sqrt(max(1 - ct * ct, 0.0f)), ph = 6.2831853f * u.y; float3 A, B; frame(n, A, B); float3 m = A * (st * cos(ph)) + B * (st * sin(ph)) + n * ct, r = reflect(d, m);
                float ci = dot(n, r), cm = max(dot(-d, m), 1e-4f); if (ci <= 0 || dot(r, g) <= 0) break; float kk = al * 0.5f, G = (c / (c * (1 - kk) + kk)) * (ci / (ci * (1 - kk) + kk)); beta *= F / pr * min(G * cm / (c * max(ct, 1e-3f)), 4.0f); o = off(h.p, g); d = r; known = -1; continue;
            }
            beta *= (1 - F) / (1 - pr); float3 p = h.p, en = n, eg = g; bool out = true;
            if (h.kind == 0) {
                // Into the flesh. How far light goes between two turns, and how much is lost at each, follow from the colour the flesh is to have (Chiang et al. 2016).
                float3 A = clamp(h.flesh.rgb, 0.01f, 0.985f), albedo = 1 - exp(-5.09406f * A + 2.61188f * A * A - 4.31805f * A * A * A), sc = 1.9f - A + 3.5f * (A - 0.8f) * (A - 0.8f); float3 dense = 1 / max(h.flesh.w * float3(1.0f, 0.55f, 0.30f) * sc, 1e-6f);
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
        float m = max(light.x, max(light.y, light.z)); if (!(m < 1e6f)) light = 0; else if (m > 24) light *= 24 / m; total += light;
    }
    if (s.first == 0) { sum.write(float4(total, s.count), id); guide.write(where_, id); skin.write(colour, id); } else { sum.write(sum.read(id) + float4(total, s.count), id); if (s.first < 64) { guide.write(guide.read(id) + where_, id); skin.write(skin.read(id) + colour, id); } }
}
/// Takes out what grain is left: neighbours lend their light where form and flesh are the same.
struct Calm { int stride; float bright, turn, flesh; };
kernel void settle(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], texture2d<float, access::read> guide [[texture(2)]], texture2d<float, access::read> skin [[texture(3)]], constant Calm &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float4 a = from.read(id); a /= max(a.w, 1.0f); float4 g = guide.read(id), k = skin.read(id); float n = max(k.w, 1.0f); g /= n; k /= n; float3 all = 0; float sum = 0; const float w[3] = { 0.375f, 0.25f, 0.0625f }; float la = log(1e-3f + dot(a.rgb, float3(0.3f, 0.6f, 0.1f)));
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { int2 q = clamp(int2(id) + int2(x, y) * c.stride, int2(0), int2(from.get_width() - 1, from.get_height() - 1)); float4 b = from.read(uint2(q)); b /= max(b.w, 1.0f); float4 h = guide.read(uint2(q)), m = skin.read(uint2(q)); float nn = max(m.w, 1.0f); h /= nn; m /= nn;
        float lb = log(1e-3f + dot(b.rgb, float3(0.3f, 0.6f, 0.1f))), e = w[abs(x)] * w[abs(y)] * exp(-(la - lb) * (la - lb) * c.bright - distance_squared(g.xyz, h.xyz) * c.turn - distance_squared(k.rgb, m.rgb) * c.flesh); all += b.rgb * e; sum += e; }
    to.write(float4(all / max(sum, 1e-6f), 1), id);
}
struct Print { float exposure, bloom, contrast, colour; float edge, unused0, unused1, unused2; };
kernel void shrink(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { constexpr sampler m(filter::linear, address::clamp_to_edge); float2 s = 1 / float2(to.get_width(), to.get_height()), u = (float2(id) + 0.5f) * s; float4 a = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) a += from.sample(m, u + float2(x, y) * s * 0.5f) * (x ? 1.0f : 2.0f) * (y ? 1.0f : 2.0f); a /= 16; to.write(float4(a.rgb / max(a.w, 1e-6f), 1), id); }
kernel void develop(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], array<texture2d<float, access::sample>, 6> soft [[texture(2)]], constant Print &p [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge); float2 u = (float2(id) + 0.5f) / float2(to.get_width(), to.get_height()); float4 a = from.sample(m, u); float3 c = a.rgb / max(a.w, 1e-6f), b = 0; for (int i = 0; i < 6; i++) b += soft[i].sample(m, u).rgb / 6; c = mix(c, b, p.bloom) * p.exposure; float2 v = u * 2 - 1; c *= 1 - p.edge * dot(v, v) * 0.5f;
    c = float3x3(float3(0.842479062f, 0.042328242f, 0.042375655f), float3(0.0784336f, 0.878468636f, 0.0784336f), float3(0.079223745f, 0.079166127f, 0.879142974f)) * c; c = saturate((log2(max(c, 1e-10f)) + 12.47393f) / 16.5f); float3 q = c * c, r = q * q; c = 15.5f * r * q - 40.14f * r * c + 31.96f * r - 6.868f * q * c + 0.4298f * q + 0.1191f * c - 0.00232f;
    float l = dot(c, float3(0.2126f, 0.7152f, 0.0722f)); c = pow(max(c, 0.0f), p.contrast); l = pow(max(l, 0.0f), p.contrast); c = l + (c - l) * p.colour; c = float3x3(float3(1.196879005f, -0.052896852f, -0.052971636f), float3(-0.098020881f, 1.15190313f, -0.09804345f), float3(-0.099029744f, -0.098961177f, 1.151073673f)) * c;
    uint n = id.x * 1973u + id.y * 9277u + 1u; c = saturate(c) + (some(n) - 0.5f) / 255; to.write(float4(saturate(c), 1), id);
}

// ---- live: light found in earlier pictures is carried along with the skin it was found on
struct Carry { float4 eye, right, up, ahead, eye0, right0, up0, ahead0; float focal, focal0, most, again; };
kernel void carry(texture2d<float, access::read> now [[texture(0)]], texture2d<float, access::read> guide [[texture(1)]], texture2d<float, access::read> skin [[texture(2)]], texture2d<float, access::sample> old [[texture(3)]], texture2d<float, access::read> oldGuide [[texture(4)]], texture2d<float, access::write> to [[texture(5)]], texture2d<float, access::write> toGuide [[texture(6)]], constant Carry &c [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 size = float2(now.get_width(), now.get_height()); float wide = size.x / size.y; float4 a = now.read(id); float3 light = a.rgb / max(a.w, 1.0f); float hits = skin.read(id).w; bool body = hits > 0, edge = body && hits < a.w - 0.5f;          // the empty dark needs no memory: it is found exactly each time
    float4 g = guide.read(id) / max(hits, 1.0f); if (!body) g = float4(0, 0, 0, 1e4f); float2 at = ((float2(id) + 0.5f) / size * 2 - 1) * float2(wide, -1); float3 d = normalize(c.ahead.xyz * c.focal + c.right.xyz * at.x + c.up.xyz * at.y), p = c.eye.xyz + d * g.w - c.eye0.xyz; float z = dot(p, c.ahead0.xyz), n = 0; float3 was = 0;
    if (body && z > 0 && c.again > 0) { float2 q = (float2(dot(p, c.right0.xyz) / wide, -dot(p, c.up0.xyz)) * c.focal0 / z * 0.5f + 0.5f) * size - 0.5f; float2 f = floor(q); float sum = 0, far = length(p);
        for (int k = 0; k < 4; k++) { float2 o = float2(k & 1, k >> 1), w2 = mix(1 - (q - f), q - f, o); int2 r = int2(f + o); if (any(r < 0) || r.x >= int(size.x) || r.y >= int(size.y)) continue; float4 h = oldGuide.read(uint2(r)); if (h.w > 9e3f || abs(h.w - far) > 0.03f * far || dot(normalize(h.xyz + 1e-6f), normalize(g.xyz + 1e-6f)) < 0.7f) continue; float4 e = old.read(uint2(r)); float w = w2.x * w2.y; was += e.rgb * w; n += e.w * w; sum += w; }
        if (sum > 0.01f) { was /= sum; n /= sum; } else n = 0; if (edge) n = min(n, 8.0f); }
    float k = min(n, c.most); if (body && k > 3) { float top = max(max(was.r, was.g), was.b) * 5 + 0.3f, b = max(max(light.r, light.g), light.b); if (b > top) light *= top / b; } else light = min(light, 6.0f);
    to.write(float4((was * k + light) / (k + 1), k + 1), id); toGuide.write(g, id);
}
kernel void even(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { to.write(float4(from.read(id).rgb, 1), id); }
kernel void show(texture2d<float, access::sample> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]], uint2 id [[thread_position_in_grid]]) { constexpr sampler m(filter::linear, address::clamp_to_edge); to.write(from.sample(m, (float2(id) + 0.5f) / float2(to.get_width(), to.get_height())), id); }
