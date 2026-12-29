// Worlds that are walked with rays. Comes after Infinity.metal, whose names it uses.
// flower: buds are born at the golden angle in a depth without end, and open as they come. cathedral: a gyroid, grown through by finer ones.
// threshold: spheres turned inside out without end. birth: a chemistry of two substances, in a volume.

struct Skin { float inner, trap, age, wave; };     // how deep in the wall, what it is, how long it has stood, how active it is
static float blendMax(float a, float b, float k) { float h = max(k - abs(a - b), 0.0f) / k; return max(a, b) + h * h * k * 0.25f; }
static float blendMin(float a, float b, float k) { return -blendMax(-a, -b, k); }
static float gyroid(float3 p) { return dot(sin(p), cos(p.yzx)); }
static float3 spectrum(float x) { return 0.5f + 0.5f * cos(6.28318f * (x + float3(0.0f, 0.33f, 0.62f))); }
static float2 rotated(float2 p, float a) { float c = cos(a), s = sin(a); return float2(c * p.x - s * p.y, s * p.x + c * p.y); }

// ---- flower: one, without a last petal. The young stand upright about the axis, lie over the older ones, and lean out as they are carried on.
constant float FLARE = 0.80f, STEP = 0.030f;
struct Flower {
    static float petal(float x, float y, float z, float seat, float n, float t, float eps, thread Skin &skin) {
        float age = saturate((seat + 3.6f) / 3.4f), open = age * age * (3 - 2 * age), own = chance(uint(int(n) & 4095), 7), reach = 0.98f + 0.22f * own, s = x / reach;
        float breath = 0.05f * sin(0.8f * t + 2.2f * seat), slope = mix(1.7f, 0.26f, open) + breath;
        float c = clamp(s, 0.0f, 1.0f), wide = 0.40f * pow(sin(3.14159f * pow(c, 0.72f)), 0.75f) * (0.72f + 0.28f * open);
        float height = slope * x * (1 - 0.30f * c * open) + 0.16f * open * c * c * c * c + 0.42f * y * y * (1.6f - open) + 0.030f * open * c * c * sin(26 * y / (0.2f + wide) + 5 * own) * smoothstep(0.4f, 1.0f, abs(y) / max(wide, 0.01f));
        float thick = 0.020f * (1.15f - c), d = abs(z - height) / sqrt(1 + slope * slope) - thick;
        // Veins leave the midrib at the golden angle's cosine and fork; the tissue between them opens as it ages.
        float across = abs(y) / max(wide, 0.02f), rib = min(abs(y) * 9, 1.0f), fan = c * 13 - across * 4.2f, side = abs(fract(fan) - 0.5f) * 2, fine = abs(fract(fan * 3.236f + across * 5) - 0.5f) * 2;
        float vein = max(1 - rib, max(smoothstep(0.72f, 1.0f, side), 0.6f * smoothstep(0.70f, 1.0f, fine) * falling(0.02f, 0.006f, eps)));
        d -= 0.008f * vein * (1.2f - c);
        float edge = max((abs(y) - wide) * 0.8f, max(-x, x - reach) * 0.8f); d = blendMax(d, edge, 0.02f);
        if (eps < 0.02f && d < 0.05f) {
            float g = gyroid(float3(x, y, 0.13f * n) * 34 + 0.8f * sin(float3(y, x, n) * 11)), limit = mix(1.6f, 0.30f, open * smoothstep(0.30f, 0.95f, c)) + 1.4f * vein;
            d = blendMax(d, (g - limit) / (1.75f * 34), 0.012f);
        }
        skin = { vein, c, open, across }; return d;
    }
    static float map(float3 p, constant Frame &f, float eps, thread Skin &skin) {
        float r = max(length(p), 1e-5f), rho = log(r), phi = atan2(p.y, p.x), psi = acos(clamp(p.z / r, -1.0f, 1.0f)), z = FLARE - psi, grown = f.base, result = z + 0.10f;
        skin = { 0, -1, 0, 0 }; float round_ = sin(clamp(psi, 0.10f, 1.4f)), first = floor(grown - rho / STEP);
        for (int k = -1; k <= 42; k++) {
            float n = first + 1 + k, seat = STEP * (grown - n), x = rho - seat, y = phi - n * GOLDEN - f.phase; y -= 6.28318f * round(y / 6.28318f); y *= round_;
            if (abs(y) > 0.62f) { result = min(result, max(abs(y) - 0.46f, 0.12f)); continue; }
            Skin own; float d = petal(x, y, z, seat, n + f.twistB, f.time, eps / r, own);
            if (d < result) { result = d; skin = own; }
        }
        skin.wave = pow(0.5f + 0.5f * sin(2.6f * rho - 1.0f * f.time + 0.5f * sin(phi * 5)), 8.0f);
        return result * r * 0.55f;
    }
    static float3 tint(Skin k, float facing, float3 n) {
        if (k.trap < 0) return BRONZE * 0.1f;
        float3 body = mix(mix(BRONZE * 0.8f, PEARL * float3(0.92f, 0.90f, 0.86f), smoothstep(0.02f, 0.50f, k.trap)), PEARL, k.inner * 0.5f);
        return mix(body, spectrum(0.50f + 0.75f * facing + 0.30f * k.trap), 0.50f * smoothstep(0.50f, 1.0f, k.trap) * (1 - 0.5f * k.inner));
    }
    static float3 light(Skin k) {
        if (k.trap < 0) return AMBER * 0.5f;
        return mix(AMBER, GOLD, 0.6f * k.inner) * (0.16f * falling(0.30f, 0.0f, k.trap) * (1 + 3 * k.wave) + k.inner * (0.03f + 1.3f * k.wave) * (1 - 0.6f * k.trap));
    }
};

// ---- cathedral
struct Cathedral {
    static float hall(float3 p, float t) {
        float3 q = p + 0.35f * sin(0.41f * p.yzx + float3(0, 1, 2)); float way = 0.5f + 0.5f * sin(0.11f * p.z + 0.07f * p.x);
        return mix(gyroid(q), 0.9f * (cos(q.x) + cos(q.y) + cos(q.z)), 0.45f * way);
    }
    static float map(float3 p, constant Frame &f, float eps, thread Skin &skin) {
        float m = hall(p, f.time);
        // Where the front of growth has been for long the wall has closed. Where it comes there are threads, that thicken and join.
        float front = (f.base - length(p - f.eye.xyz)) * 0.15f + 0.22f * gyroid(p * 0.63f + 3), age = saturate(front);
        float shell = (abs(m) - mix(0.05f, 0.30f, smoothstep(0.0f, 0.75f, age))) / 1.75f, d = blendMax(shell, (0.06f - front) / 0.42f, 0.2f), scale = 1, inner = -shell;
        float3 q = p; float seen = 0;
        for (int i = 0; i < 4; i++) {
            scale *= i ? 4.236f : 2.0f; if (0.5f / scale < eps) break;
            q = q.yzx + 1.7f; float3 w = q * scale; w += 1.5f * sin(w.yzx * 0.37f) + 0.8f * sin(w.zxy * 0.83f); if (i) w *= float3(1, 0.62f, 1); float h = gyroid(w) - (i ? 0.45f * gyroid(q * scale * 0.23f + 5) : 0.0f);
            float bore = (h - (i == 0 ? mix(-0.25f, 0.10f, age) : mix(1.5f, i == 1 ? 0.30f : 0.62f, smoothstep(0.35f, 1.0f, age)))) / (2.6f * scale);
            d = blendMax(d, bore, 0.14f / scale); if (i == 0) seen = h;
        }
        float beat = sin(0.55f * length(p * float3(1, 1, 0.7f)) - 0.9f * f.time + 1.2f * gyroid(p * 0.4f));
        skin = { inner / 0.17f, seen, age, pow(0.5f + 0.5f * beat, 8.0f) };
        return d * 0.8f;
    }
    static float3 tint(Skin k, float facing, float3 n) {
        float3 body = mix(IVORY, PEARL, k.age) * mix(1.0f, 0.55f, saturate(k.inner));
        return mix(body, spectrum(0.15f + 0.9f * facing + 0.1f * k.trap), 0.10f + 0.35f * k.wave);
    }
    static float3 light(Skin k) { return AMBER * smoothstep(0.25f, 1.0f, k.inner) * (0.10f + 1.5f * k.wave) + GOLD * 0.22f * pow(1 - k.age, 3.0f) * step(0.01f, k.age); }
};

// ---- threshold
struct Threshold {
    static float map(float3 p, constant Frame &f, float eps, thread Skin &skin) {
        float scale = 1, s = f.twistA; float4 trap = 1e3f; float3 q = p;
        for (int i = 0; i < 9; i++) {
            q = -1 + 2 * fract(0.5f * q + 0.5f);
            float r2 = dot(q, q); trap = min(trap, float4(abs(q), r2));
            float k = s / max(r2, 0.02f); q *= k; scale *= k;
            if (0.4f / scale < eps) break;
        }
        float d = 0.25f * abs(q.y) / scale, tube = 0.25f * (length(q.xz) - 0.10f) / scale;
        d = min(d, max(tube, -d));
        d -= 0.0016f;
        // Where there would be bare wall there is lace, by the size of the place.
        float3 v = p * 61 + 1.3f * sin(p.yzx * 31) + 0.6f * sin(p.zxy * 77);
        // What would be floor is left open: one looks through, storey after storey, up and down.
        float bare = 1 - smoothstep(2.2f, 7.0f, scale); d = max(d, bare * 0.03f);
        if (eps < 0.003f) d = blendMax(d, (gyroid(v) - 0.75f) / (2.9f * 61), 0.004f);
        float beat = sin(3.0f * p.z - 1.1f * f.time + 4 * trap.w);
        skin = { saturate(1.4f * trap.w), trap.x, trap.y, pow(0.5f + 0.5f * beat, 10.0f) };
        return d;
    }
    static float3 tint(Skin k, float facing, float3 n) {
        float3 body = mix(BRONZE, PEARL, smoothstep(0.05f, 0.6f, k.inner));
        body = mix(body, IVORY, smoothstep(0.0f, 0.3f, k.age));
        return mix(body, spectrum(0.80f + 0.35f * facing + 0.5f * k.trap), 0.30f * falling(0.20f, 0.02f, k.trap));
    }
    static float3 light(Skin k) { return AMBER * pow(saturate(1 - k.inner), 5.0f) * (0.8f + 5 * k.wave) + float3(0.10f, 0.75f, 0.85f) * 0.9f * k.wave * falling(0.10f, 0.0f, k.trap); }
};

struct Look { float reach, haze, near; float3 air; float glow, key; };

template <typename W> static float3 seen(float3 eye, float3 way, constant Frame &f, Look look, float jitter) {
    float pixel = 1.1f / (f.focal * f.height * 0.5f), t = look.near * (0.6f + 0.6f * jitter), last = 0; float3 light = 0; Skin skin = { 0, 0, 0, 0 }; bool hit = false;
    for (int i = 0; i < 260 && t < look.reach; i++) {
        float eps = pixel * t, d = W::map(eye + way * t, f, eps, skin);
        if (d < eps) { hit = true; break; }
        // What shines lights the air about it.
        light += W::light(skin) * exp(-d * look.glow) * min(d, 0.1f * look.reach) * exp(-look.haze * t) * look.glow * 0.018f;
        last = d; t += max(d, eps * 0.7f);
    }
    float3 back = look.air * (0.5f + 0.8f * saturate(0.5f + 0.5f * dot(way, f.up.xyz)));
    if (!hit) return back + light;
    float3 p = eye + way * t; float e = max(pixel * t, 1e-5f) * 0.8f; Skin none;
    float2 h = float2(1, -1);
    float3 n = normalize(h.xyy * W::map(p + h.xyy * e, f, e, none) + h.yyx * W::map(p + h.yyx * e, f, e, none) + h.yxy * W::map(p + h.yxy * e, f, e, none) + h.xxx * W::map(p + h.xxx * e, f, e, none));
    if (dot(n, way) > 0) n = -n;
    W::map(p, f, e, skin);
    float unit = look.near * 3, open = 0, thin = 0, w = 1;
    for (int i = 1; i <= 5; i++) { float s = unit * 0.08f * pow(1.9f, float(i)); open += w * saturate(W::map(p + n * s, f, e * 2, none) / s * 1.5f); w *= 0.75f; }
    open /= 3.05f;
    float3 key = normalize(f.right.xyz * -0.45f + f.up.xyz * 0.8f - f.forward.xyz * 0.25f), rim = normalize(f.forward.xyz * 0.8f + f.up.xyz * 0.45f + f.right.xyz * 0.4f);
    for (int i = 1; i <= 4; i++) { float s = unit * 0.14f * i; thin += saturate(0.5f + 0.5f * W::map(p + key * s, f, e * 2, none) / s * 1.6f); } thin *= 0.25f;
    float shade = 1, s = unit * 0.05f;
    for (int i = 0; i < 28 && s < unit * 6; i++) { float d = W::map(p + n * e * 3 + key * s, f, max(e, s * 0.01f), none); shade = min(shade, 9 * d / s); if (shade < 0.01f) break; s += clamp(d, unit * 0.03f, unit * 0.8f); }
    shade = saturate(shade);
    float facing = saturate(dot(n, -way)), edge = pow(1 - facing, 3.0f); float3 body = W::tint(skin, facing, n);
    float lit = saturate(dot(n, key)) * shade; float3 half_ = normalize(key - way);
    float3 color = body * (look.key * lit * float3(1, 0.93f, 0.82f) + 0.16f * open * open * float3(0.55f, 0.75f, 0.85f));
    color += body * AMBER * 0.55f * thin * thin * (0.25f + 0.75f * open);                                   // light that has come through
    color += open * (pow(saturate(dot(n, half_)), 70.0f) * 0.9f * shade + 0.35f * edge * (0.3f + saturate(dot(n, rim)))) * PEARL; // wet
    color += W::light(skin) * (0.35f + 0.65f * facing);
    float fade = exp(-look.haze * t);
    return mix(back, color, fade) + light;
}

#define WORLD(name, W) kernel void name(texture2d<float, access::write> into [[texture(0)]], constant Frame &f [[buffer(0)]], constant Look &look [[buffer(1)]], uint2 id [[thread_position_in_grid]]) { \
    float2 at = ((float2(id) + 0.5f) / float2(f.size) * 2 - 1) * float2(f.aspect, -1); float3 way = normalize(f.forward.xyz * f.focal + f.right.xyz * at.x + f.up.xyz * at.y); \
    into.write(float4(min(seen<W>(f.eye.xyz, way, f, look, chance(id.x * 7919u + id.y, 5)), 20.0f), 1), id); }
WORLD(flower, Flower)
WORLD(cathedral, Cathedral)
WORLD(threshold, Threshold)

// ---- the one law of life. Every body, large or small, has a field of it: x food, y what lives, z what is dead, w what the place remembers of those that have died there.
// What lives grows on food, decay spreads through what lives, and fertile ground spreads through the dead and makes food of them. Each step only moves matter from one
// state to the next: none is made and none is lost, and there is no food but from the dead. Food runs freely, the dead hardly move, so matter gathers and thins out. Turning waves come of this. That holds for as long as a body lasts. Bodies that lie one within the other trade.
struct Vital { float step, spread, uneven, circulation, seed, trade, share; uint side;  float past; };
struct Stage { float prime, dying, young, energy, past, accord; };
static float3 turnover(float4 v) { return float3(v.x * v.y * (1 + 4 * v.y), v.y * v.z * (1 + 4 * v.z), v.z * v.x * (1 + 4 * v.x)); }        // growth, death, rebirth
/// In what stage of life a place is. It goes by the parts that food, life and death have there, however much there is of them all.
static Stage stage(float4 v) { v.xyz /= max(v.x + v.y + v.z, 0.05f); float3 go = turnover(v); return { smoothstep(0.10f, 0.62f, v.y), smoothstep(0.20f, 0.54f, v.z), smoothstep(0.10f, 0.50f, go.x), smoothstep(0.22f, 0.70f, go.x + 0.55f * go.z), v.w, 0 }; }
/// A body begins with more matter in one place than in another, in states that differ from place to place.
kernel void conceive(texture3d<float, access::write> into [[texture(0)]], constant Vital &s [[buffer(0)]], device const float4 *from [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = float3(id) / (float(s.side) / 7.0f), c = floor(p), t = p - c; t = t * t * (3 - 2 * t); float2 a = 0; float much = 0; uint own = as_type<uint>(s.seed);
    for (int i = 0; i < 8; i++) { float3 o = float3(i & 1, (i >> 1) & 1, (i >> 2) & 1), w = mix(1 - t, t, o); uint n = mixed(uint(c.x + o.x) + 57u * uint(c.y + o.y) + 3251u * uint(c.z + o.z) + own); a += w.x * w.y * w.z * float2(swing(n, 1), swing(n, 2)); much += w.x * w.y * w.z * swing(n, 3); }
    a *= min(1.0f, 0.55f / max(length(a), 0.01f)); float2 q = float2(-0.5f, 0.8660254f);
    // It takes after the place in its parent where it lies, in how much there is there and of what.
    float3 there = from->xyz / max(from->w, 1.0f); float all = dot(there, float3(1)); float3 mix_ = max(there / max(all, 0.01f) + float3(a.x, dot(a, q), dot(a, float2(q.x, -q.y))) * 0.47f, 0.02f);
    into.write(float4(mix_ / dot(mix_, float3(1)) * all * (1 + 0.45f * much), 0.2f), id);
}
kernel void quicken(texture3d<float, access::read> from [[texture(0)]], texture3d<float, access::write> into [[texture(1)]], constant Vital &s [[buffer(0)]], device const float4 *sums [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    float4 c = from.read(id), near = 0; uint last = s.side - 1;
    for (int i = 0; i < 3; i++) { uint3 a = id, b = id; a[i] = min(id[i] + 1, last); b[i] = id[i] > 0 ? id[i] - 1 : 0; near += from.read(a) + from.read(b); } near -= 6 * c;
    float3 p = (float3(id) + 0.5f) / s.side * 2 - 1, mean = sums[0].xyz / max(sums[0].w, 1.0f);
    // No two places keep quite the same time, and where much has died all goes faster.
    float pace = 1 + s.uneven * sin(5.1f * p.x + s.seed + 1.7f * sin(4.3f * p.y)) * sin(4.7f * p.z + 2 * s.seed) + 1.2f * clamp(c.w - s.past, -0.25f, 0.25f), e = 0.02f;
    float3 go = pace * (turnover(c) * float3(1.10f, 0.62f, 0.50f) + e * float3(c.x * 0.28f, c.y * 0.62f, c.z * 0.50f));
    float3 next = c.xyz + s.step * (float3(go.z - go.x, go.x - go.y, go.y - go.z) + s.spread * float3(1.5f, 0.8f, 0.35f) * near.xyz + s.circulation * (mean - c.xyz));
    into.write(float4(next, saturate(c.w + s.step * (0.30f * go.y * (1 - c.w) - c.w / 60))), id);
}
/// Counts all matter in a field, or in the part of it by which it trades: 0 all, 1 the rim of a body, 2 the place in its parent where a body lies. In three passes, exactly.
static float part(uint3 id, uint side, uint which, float reach) {
    float3 p = abs((float3(id) + 0.5f) / side * 2 - 1); float r = max(p.x, max(p.y, p.z)); return which == 0 ? 1.0f : which == 1 ? smoothstep(0.62f, 1.0f, r) : step(r, reach);
}
struct Count { uint side, which; float reach; uint slot; };
kernel void columns(texture3d<float, access::read> from [[texture(0)]], constant Count &s [[buffer(0)]], device float4 *into [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
    float4 sum = 0; for (uint z = 0; z < s.side; z++) { float w = part(uint3(id, z), s.side, s.which, s.reach); if (w > 0) sum += w * float4(from.read(uint3(id, z)).xyz, 1); } into[id.y * s.side + id.x] = sum;
}
kernel void rows(device const float4 *from [[buffer(1)]], constant Count &s [[buffer(0)]], device float4 *into [[buffer(2)]], uint id [[thread_position_in_grid]]) { float4 sum = 0; for (uint x = 0; x < s.side; x++) sum += from[id * s.side + x]; into[id] = sum; }
kernel void whole(device const float4 *from [[buffer(1)]], constant Count &s [[buffer(0)]], device float4 *into [[buffer(2)]], uint id [[thread_position_in_grid]]) { float4 sum = 0; for (uint y = 0; y < s.side; y++) sum += from[y]; into[s.slot] = sum; }
/// Each gives of its own and takes of the other's, so that what one loses the other gains.
kernel void trade(texture3d<float, access::read> from [[texture(0)]], texture3d<float, access::write> into [[texture(1)]], constant Vital &s [[buffer(0)]], constant Count &k [[buffer(1)]], device const float4 *other [[buffer(2)]], uint3 id [[thread_position_in_grid]]) {
    float4 c = from.read(id); float w = part(id, s.side, k.which, k.reach) * s.trade * s.share; into.write(float4(mix(c.xyz, other->xyz / max(other->w, 1.0f), w), c.w), id);
}
kernel void census(texture3d<float, access::sample> from [[texture(0)]], device float4 *into [[buffer(0)]], uint id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge); into[id] = from.sample(m, (float3(id & 15, (id >> 4) & 15, id >> 8) + 0.5f) / 16);
}

// ---- birth: one substance feeds, the other eats it and makes more of itself. All forms come of that alone.
// `gate`: the way by which one will come in, and whether there is a hollow at all. `kin`: what sets this life apart from the last.
struct Soup { float time, step; uint side, seeds; float4 gate, kin; uint born, unused; };
/// Where the i-th bud stands: each by the golden angle on from the last. Its height goes by another number, which has no part in the first, so that they clothe the
/// whole body however many there will be. Each body has a pole of its own.
static float3 seat(uint i, float4 kin) {
    float z = 1 - 2 * fract((i + 0.5f) * 0.7548776662f), a = GOLDEN * i + 6.2831853f * kin.x, r = sqrt(1 - z * z); float3 p = float3(r * cos(a), r * sin(a), z);
    p.yz = rotated(p.yz, 3.1415927f * kin.y); p.zx = rotated(p.zx, 6.2831853f * kin.z); return p;
}
kernel void sow(texture3d<float, access::write> into [[texture(0)]], constant Soup &s [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = (float3(id) + 0.5f) / float(s.side) * 2 - 1; float v = 0;
    if (s.gate.w > 0) { for (uint i = 0; i < s.seeds; i++) v = max(v, falling(0.035f, 0.02f, length(p - 0.43f * seat(i, s.kin)))); }
    else for (uint i = 0; i < s.seeds; i++) { float z = 1 - 2 * (float(i) + 0.5f) / float(s.seeds), a = GOLDEN * i, r = sqrt(1 - z * z); v = max(v, falling(0.035f, 0.02f, length(p - (s.gate.w > 0 ? 0.43f : 0.20f) * float3(r * cos(a + s.kin.x), r * sin(a + s.kin.x), z)))); }
    into.write(float4(1 - 0.5f * v, 0.35f * v, 0, 0), id);
}
/// New buds, on a body that has grown enough to bear them.
kernel void bear(texture3d<float, access::read_write> body [[texture(0)]], constant Soup &s [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    uint i = s.born + id.z / 32; if (i >= s.seeds) return; float3 at = (0.43f + 0.10f * chance(i + as_type<uint>(s.kin.w), 3)) * seat(i, s.kin); int3 q = int3((at * 0.5f + 0.5f) * s.side) + int3(uint3(id.xy, id.z % 32)) - 16;
    float3 p = (float3(q) + 0.5f) / s.side * 2 - 1; float v = falling(0.040f, 0.022f, length(p - at)); if (v <= 0) return; float4 c = body.read(uint3(q));
    body.write(float4(mix(c.x, 0.5f, v), max(c.y, 0.35f * v), c.z * (1 - v), c.w), uint3(q));
}
kernel void weigh(texture3d<float, access::read> from [[texture(0)]], constant Count &s [[buffer(0)]], device float4 *into [[buffer(1)]], uint2 id [[thread_position_in_grid]]) { float sum = 0; for (uint z = 0; z < s.side; z++) sum += from.read(uint3(id, z)).y; into[id.y * s.side + id.x] = sum; }
kernel void react(texture3d<float, access::sample> from [[texture(0)]], texture3d<float, access::write> into [[texture(1)]], texture3d<float, access::sample> vital [[texture(2)]], constant Soup &s [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge); float side = s.side; float3 at = (float3(id) + 0.5f) / side; float h = 1 / side;
    float4 c = from.read(id); float2 near = 0, corner = 0;
    for (int i = 0; i < 3; i++) { float3 a = 0; a[i] = h; near += from.sample(m, at + a).xy + from.sample(m, at - a).xy; }
    for (int i = 0; i < 8; i++) { float3 a = h * (float3(i & 1, (i >> 1) & 1, (i >> 2) & 1) * 2 - 1); corner += from.sample(m, at + a).xy; }
    float2 spread = (near * 0.111111f + corner * 0.041667f) - c.xy;                                  // to one: 6/9 + 8/24
    float3 p = at * 2 - 1; float r = length(p);
    // The climate changes from place to place and with time, so that what grows in one place is not what grows in another.
    float place = 0.5f + 0.5f * sin(3.1f * p.x + 1.3f * sin(2.3f * p.y + 0.00012f * s.time) + 2.1f * p.z), feed = mix(0.022f, 0.040f, place), kill = mix(0.0570f, 0.0615f, place);
    // It can live only along a hidden order that shifts, so that it reaches out in arms, joins, dies back and comes again.
    float turn = (s.gate.w > 0 ? 3.2639f * 0.618f : 1.2f) * log(max(r, 0.05f)) + 0.00005f * s.time; float3 o = float3(rotated(p.xy, turn), p.z); float order = abs(gyroid(o * 6.5f + 0.5f * sin(o.yzx * 5))) ; 
    if (s.gate.w > 0) {
        // A skin about a hollow, with a mouth. Close to the hollow it closes, farther out it reaches along the hidden order only.
        float3 k = o * (5.0f + 2.0f * s.kin.y) + s.kin.xyz * 9; order = abs(gyroid(k + 0.6f * sin(k.yzx * 0.8f)));
        kill += 0.014f * smoothstep(0.20f, 0.50f, order) * smoothstep(0.44f, 0.56f, r) + 0.03f * falling(0.385f, 0.350f, r);
        float mouth = dot(p / max(r, 0.01f), s.gate.xyz) + 0.035f * gyroid(p * 17 + s.kin.xyz * 5); kill += 0.03f * smoothstep(0.885f, 0.915f, mouth) * smoothstep(0.30f, 0.35f, r);
        // Where the field of life has died back old tissue dissolves, and tissue is fed as much as there is food in that field. Nothing goes back from here into the field yet.
        float4 life = vital.sample(m, at); Stage l = stage(life); float ripe = smoothstep(2500.0f, 6000.0f, s.time) * smoothstep(0.45f, 0.6f, r);
        kill += 0.0065f * ripe * l.dying * c.z; feed += 0.012f * (life.x - 0.333f) + 0.004f * l.young;
    } else kill += 0.012f * smoothstep(0.16f, 0.42f, order) * smoothstep(0.12f, 0.26f, r);
    float eat = c.x * c.y * c.y; float2 next = c.xy + s.step * (float2(0.52f, 0.26f) * spread + float2(-eat + feed * (1 - c.x), eat - (feed + kill) * c.y));
    next.y *= 1 - 0.03f * smoothstep(0.92f, 1.0f, r);
    float old = c.y > 0.12f ? min(c.z + 0.0004f * s.step, 1.0f) : max(c.z - 0.002f * s.step, 0.0f);
    into.write(float4(saturate(next), old, (next.y - c.y) * 60), id);
}
kernel void birth(texture2d<float, access::write> into [[texture(0)]], texture3d<float, access::sample> soup [[texture(1)]], constant Frame &f [[buffer(0)]], constant Look &look [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge);
    float2 at = ((float2(id) + 0.5f) / float2(f.size) * 2 - 1) * float2(f.aspect, -1); float3 way = normalize(f.forward.xyz * f.focal + f.right.xyz * at.x + f.up.xyz * at.y), eye = f.eye.xyz;
    float b = dot(eye, way), c = dot(eye, eye) - 0.98f, q = b * b - c; float3 sum = 0; float clear = 1, h = 1.0f / soup.get_width();
    if (q > 0) {
        float t = max(-b - sqrt(q), 0.02f), end = -b + sqrt(q), step = 1.1f * h; t += step * chance(id.x * 7919u + id.y, 5);
        float3 key = normalize(f.right.xyz * -0.5f + f.up.xyz * 0.8f - f.forward.xyz * 0.2f);
        for (int i = 0; i < 1100 && t < end && clear > 0.01f; i++, t += step) {
            float3 p = eye + way * t, u = p * 0.5f + 0.5f; float4 s = soup.sample(m, u); float dense = smoothstep(0.14f, 0.24f, s.y) * smoothstep(0.05f, 0.30f, t);
            if (dense < 0.004f) { sum += clear * AMBER * 0.035f * s.y * step * 60 * look.glow; continue; }
            float2 e = float2(1.5f * h, 0); float3 g = float3(soup.sample(m, u + e.xyy).y - soup.sample(m, u - e.xyy).y, soup.sample(m, u + e.yxy).y - soup.sample(m, u - e.yxy).y, soup.sample(m, u + e.yyx).y - soup.sample(m, u - e.yyx).y);
            float3 n = -g / max(length(g), 1e-4f); float shade = 0;
            for (int k = 1; k <= 7; k++) shade += smoothstep(0.10f, 0.26f, soup.sample(m, u + key * h * 2.2f * k * (1 + 0.35f * k)).y) * 1.0f;
            shade = exp(-0.62f * shade);
            float facing = saturate(dot(n, -way)), edge = pow(1 - facing, 2.5f), young = 1 - s.z, act = saturate(abs(s.w) * 2.5f);
            float3 body = mix(PEARL, IVORY * 0.8f, s.z); float skin = falling(0.34f, 0.20f, s.y);
            float3 lit = body * (look.key * saturate(0.15f + 0.85f * dot(n, key)) * shade + 0.02f) + mix(GOLD, spectrum(0.40f + 0.8f * facing + 0.6f * s.z), 0.65f) * edge * (0.35f + 0.5f * young) * skin
                       + AMBER * smoothstep(0.20f, 0.36f, s.y) * (0.35f + 0.9f * young) * (0.4f + 0.6f * (1 - shade)) + pow(saturate(dot(n, normalize(key - way))), 50.0f) * shade * 0.8f + act * young * float3(0.10f, 0.70f, 0.85f) * 1.3f + AMBER * 0.9f * pow(0.5f + 0.5f * sin(9 * length(p) - 0.9f * f.time), 8.0f) * smoothstep(0.18f, 0.34f, s.y);
            float a = 1 - exp(-dense * step / h * 0.11f), fade = exp(-look.haze * t);
            sum += clear * a * mix(look.air, lit, fade); clear *= 1 - a;
        }
    }
    into.write(float4(sum + clear * look.air * (0.5f + 0.8f * saturate(0.5f + 0.5f * way.y)), 1), id);
}

// ---- journey: a birth, in whose hollow there is a threshold, at whose heart there is a birth. Each is finer than the last by the golden ratio to the seventh, 29 times.
// Lengths are those of the birth that one is coming to, which fills a ball of radius 1 about the origin.
constexpr sampler flesh(filter::linear, address::clamp_to_edge);
struct Passage { float foldOut, foldIn, clearOut, clearIn, haze, small, hueOut, hueIn, seedOut, seedIn, order, near; float4 axisOut, axisIn, past; };       // w: how wild it is, 0 where all is in order
constant float HOLLOW = 0.335f, FINER = 29.03444f, RINGS = 3.73052f, SPAN = 5.8f;     // each level is finer by the golden ratio to the seventh; two whole rings to a level

static float3 drift(float3 q, float seed, float t) {
    float3 a = sin(q.yzx * 0.56f + seed * float3(1.0f, 2.3f, 3.1f) + 0.05f * t); return a + 0.38f * sin(q.zxy * 1.17f + 0.9f * a.zxy + seed * 1.7f - 0.04f * t);
}
static float3 gyroidSlope(float3 p) { float3 s = sin(p), c = cos(p); return c * c.yzx - s.zxy * s; }
/// How far it is to the line in which two labyrinths cross, by how steeply they rise and at what angle they meet.
static float crossing(float3 p) {
    float3 q = p.zxy * 1.13f + 2.4f, a = gyroidSlope(p), b = (gyroidSlope(q) * 1.13f).yzx; float la = max(length(a), 0.25f), lb = max(length(b), 0.25f);
    float x = gyroid(p) / la, y = gyroid(q) / lb, c = clamp(dot(a, b) / (la * lb), -0.97f, 0.97f); return length(float2(x, (y - c * x) / sqrt(1 - c * c)));
}
/// Life upon life: colonies on the skin, that open and close, wander in and out of being, and bear finer ones, each step by the golden ratio cubed.
static float colony(float3 o, float d, float t, Stage l, float e, thread float &bud) {
    float F = 17.94427f; bud = 0;
    // They settle in patches, with bare skin between.
    float ground = smoothstep(-0.25f, 0.65f, sin(2.7f * o.x + 1.9f * sin(2.1f * o.z)) * sin(3.1f * o.y + 1.3f * sin(2.6f * o.x)) + 0.45f * sin(5.3f * o.z + 2.2f * o.y));
    for (int k = 0; k < 3; k++, F *= 4.23607f) {
        if (e > 0.13f / F) break; if (d > 0.7f / F) { d -= 0.24f / F; break; }
        float3 q = o * F + 0.35f * sin(o.yzx * F * 0.37f), b = floor(q - 0.5f); float rise = 0, own = 0;
        for (int i = 0; i < 8; i++) {
            float3 c = b + float3(i & 1, (i >> 1) & 1, (i >> 2) & 1); uint n = mixed(uint(int(c.x)) * 73856093u ^ uint(int(c.y)) * 19349663u ^ uint(int(c.z)) * 83492791u); float x = chance(n, 1), mine = chance(n, 5);
            float here = smoothstep(x * 0.9f, x * 0.9f + 0.25f, ground * (0.35f + 0.65f * l.prime + 0.4f * l.young)); if (here <= 0) continue;
            float breath = sin(t * (0.35f + 0.9f * mine) + 6.28f * mine + 2.5f * l.energy), size = (0.30f + 0.26f * mine) * (1 + 0.10f * breath);
            float3 at = c + 0.5f + 0.22f * float3(swing(n, 2), swing(n, 3), swing(n, 4)) + 0.04f * sin(t * float3(0.7f, 0.9f, 0.6f) + 6 * mine); float r = length(q - at) / size; if (r >= 1) continue;
            // A swelling of the skin itself; the riper ones open at the top, and close again.
            float swell = 1 - r * r; swell *= swell; float open = smoothstep(0.35f, 0.8f, mine) * (0.55f + 0.45f * breath) * falling(0.62f, 0.10f, r);
            float mineRise = here * (0.10f + 0.12f * mine) * (swell - 0.85f * open); if (abs(mineRise) > abs(rise)) own = here * open; rise += mineRise;
        }
        d -= clamp(rise, -0.14f, 0.22f) / F; bud = max(bud, own); if (d < 0.3f / F) d *= 0.72f;
    }
    return d;
}
static float vault(float3 p, float size, float fold, float clear, float4 axis, float2 past, float seed, constant Frame &f, float eps, thread Skin &skin, thread Stage &l, texture3d<float, access::sample> vital) {
    // `size`: how many of its lengths there are to one of ours.
    float r = length(p), rim = HOLLOW * 16 / size; if (r > rim * 1.25f) { skin = { 1, 1, 0, 0 }; l = { 1, 0, 0, 0 }; return r - rim * 1.1f; }
    float3 o = p * size; l = stage(vital.sample(flesh, o / (2 * SPAN) + 0.5f)); l.accord = 4 * (1 - axis.w); float wild = axis.w, ahead = max(dot(o, axis.xyz), 0.0f); float3 off = o - axis.xyz * ahead; float aside = length(off);
    // Left to itself no chamber is like the next: the whole is bent, wound about the way in, and wide in one place and narrow in another.
    float loose = wild * (0.30f + 0.70f * smoothstep(0.2f, 1.8f, aside)); float3 bend = drift(o, seed, f.time);
    float a = wild * 0.62f * smoothstep(0.3f, 3.2f, aside) * sin(seed * 5 + 0.4f * ahead); float3 across = cross(axis.xyz, o);
    float3 q = axis.xyz * dot(o, axis.xyz) + (o - axis.xyz * dot(o, axis.xyz)) * cos(a) + across * sin(a) + 0.78f * loose * bend + 1;
    fold += wild * 0.085f * sin(1.1f * bend.x + 0.9f * bend.y + o.z * 0.4f); fold = clamp(fold + 0.022f * (l.prime - 0.5f), 1.08f, 1.35f);
    float scale = 1, e = eps * size, within = 1; float4 trap = 1e3f; float3 u = q; uint kin = as_type<uint>(seed);
    for (int i = 0; i < 9; i++) {
        float3 cell = floor(0.5f * u + 0.5f); u -= 2 * cell;
        // Folded space is all mirrors. So each chamber turns and leans in a way of its own, the less the nearer to its bounds, where it has to meet the next one.
        if (i < 4 && within > 0.01f) {
            float3 b = 1 - u * u; within *= b.x * b.y * b.z; kin = mixed(kin ^ uint(int(cell.x)) * 73856093u ^ uint(int(cell.y)) * 19349663u ^ uint(int(cell.z)) * 83492791u);
            float3 about = normalize(float3(swing(kin, 1), swing(kin, 2), swing(kin, 3)) + 0.01f), lean = float3(swing(kin, 4), swing(kin, 5), swing(kin, 6)); float turn = within * (0.45f + 0.75f * chance(kin, 7)) * (chance(kin, 8) < 0.5f ? -1.0f : 1.0f), c = cos(turn), n = sin(turn);
            u += within * 0.50f * lean * (1 + 0.12f * sin(f.time * 0.21f + 6 * chance(kin, 9))); u = u * c + cross(about, u) * n + about * dot(about, u) * (1 - c);
        }
        float r2 = dot(u, u); trap = min(trap, float4(abs(u), r2));
        float k = fold / max(r2, 0.02f); u *= k; scale *= k; if (0.4f / scale < e) break;
    }
    float d = 0.21f * abs(u.y) / scale, tube = 0.25f * (length(u.xz) - 0.10f) / scale; d = min(d, max(tube, -d)) - 0.0016f;
    float bare = 1 - smoothstep(1.5f, 3.6f, scale); d = max(d, bare * 0.03f);
    // Vines: where two labyrinths cross there is one long thread, that forks and joins and is never the same twice. They swell and starve from place to place.
    float vine = 0;
    if (wild > 0.01f) {
        float3 v = o * 0.92f + 0.5f * bend + seed + 0.16f * l.energy * float3(1, -0.7f, 0.8f); float food = sin(1.3f * bend.y + 0.8f * o.x);
        float thread_ = 0.55f * min(crossing(v), 0.6f) / 0.92f - wild * (0.0035f + 0.0075f * smoothstep(-0.6f, 1.0f, food)) * (1 + 0.55f * pow(0.5f + 0.5f * sin(7 * (o.x + o.y + o.z) - 2.6f * f.time), 3.0f) + 0.8f * l.energy);
        vine = falling(0.03f, -0.01f, thread_ - d); float held = smoothstep(0.0f, 0.35f, wild); thread_ += 0.12f * (1 - held) + 0.06f * falling(0.62f, 0.36f, aside) * step(0.0f, dot(o, axis.xyz)); d = blendMin(d, thread_, 0.10f);
    }
    // There is a way through the middle, by which one comes in.
    float room = 0.34f + 0.05f * gyroid(o * 5 + seed) - aside; d = blendMax(d, (ahead > 0 ? room : -1.0f) * 0.7f, 0.06f);
    // It swells in its prime, draws together where life takes hold, is stout where many have died, and opens to lace where the dead lie.
    d += 0.0065f * smoothstep(1.5f, 5.0f, scale) + 0.0055f * l.energy - (0.010f * (l.prime - 0.45f) + 0.008f * clamp((l.past - past.x) / past.y, -1.5f, 1.5f)) * smoothstep(1.5f, 5.0f, scale);
    if (e < 0.006f && vine < 0.9f) { float3 v = q * 46.97871f + 1.3f * sin(q.yzx * 31) + 0.6f * sin(q.zxy * 77 + 0.3f * f.time); d = blendMax(d, (gyroid(v) - mix(0.95f + 0.8f * vine, -0.42f, (1 - vine) * l.dying * smoothstep(-0.8f, 0.6f, sin(3.1f * o.x + 2.3f * o.y) + sin(2.9f * o.z)))) / (2.9f * 46.97871f), 0.005f); }
    // It closes in, by the timetable of the journey: in fingers, that shut the hollow more and more, and leave a chamber at the heart.
    float front = r * size - clear + 0.42f * gyroid(q * 2.1f + 1) * smoothstep(1.0f, 2.2f, clear) + 0.10f * gyroid(q * 9);
    d = blendMax(d, -front * 0.45f, 0.05f); d = max(d, (r - rim) * size * 0.8f);
    float bud; d = colony(o, d, f.time, l, e, bud);
    // All of it wakes in rings from the heart, and the rings are the same at every size.
    float ring = RINGS * log(max(r, 1e-6f)) + 1.0f * f.time;
    skin = { saturate(1.4f * trap.w), trap.x, trap.y, 1.25f * l.energy + 0.35f * pow(0.5f + 0.5f * sin(ring + 1.5f * trap.w), 8.0f) + 0.5f * bud * l.young + 0.8f * falling(0.30f, 0.0f, abs(front)) };
    skin.trap = mix(skin.trap, 0.02f, vine); skin.inner = mix(skin.inner, 0.5f, vine); skin.wave += vine * wild * (0.10f + 1.3f * pow(0.5f + 0.5f * sin(5 * (o.x + o.y + o.z) - 2.0f * f.time), 12.0f));
    return d / (size * (1 + 0.5f * wild));
}
static float place(float3 p, constant Passage &g, constant Frame &f, float eps, thread Skin &skin, thread float &hue, thread Stage &l, texture3d<float, access::sample> outer, texture3d<float, access::sample> inner) {
    float a = vault(p, 16 / FINER, g.foldOut, g.clearOut, g.axisOut, g.past.xy, g.seedOut, f, eps, skin, l, outer); hue = g.hueOut; Skin other; Stage k;
    float b = vault(p, 16, g.foldIn, g.clearIn, g.axisIn, g.past.zw, g.seedIn, f, eps, other, k, inner);
    // Far from the inner one its measure only says how far a ray may go: it neither shines nor takes light away.
    if (b < a) { if (length(p) < HOLLOW * 1.25f) { skin = other; hue = g.hueIn; l = k; } return b; } return a;
}
/// What lies beneath the skin: vessels, in which something travels, and cells with a kernel of light.
static float3 organs(float3 o, float t, Stage l, float hue) {
    float3 v = o * 11.09017f + 0.7f * sin(o.yzx * 5.1f); float a = gyroid(v), b = gyroid(v.zxy * 1.13f + 2.4f), vessel = exp(-7 * (a * a + b * b)), run = dot(v, float3(0.9f, 0.7f, 0.8f)) + 2 * sin(v.x * 0.5f);
    float flow = pow(0.5f + 0.5f * sin(2.4f * run - 2.2f * t), 5.0f) + 0.6f * pow(0.5f + 0.5f * sin(5.3f * run - 5.1f * t + 1.7f), 9.0f);
    float3 q = o * 29.03444f, c = floor(q); uint n = mixed(uint(int(c.x)) * 73856093u ^ uint(int(c.y)) * 19349663u ^ uint(int(c.z)) * 83492791u); float3 at = q - c - 0.5f - 0.2f * float3(swing(n, 1), swing(n, 2), swing(n, 3)) - 0.06f * sin(t * (0.6f + chance(n, 4)) + 6 * float3(chance(n, 5), chance(n, 6), chance(n, 7)));
    float r = length(at), kernel_ = exp(-90 * r * r) * (0.5f + 0.5f * sin(t * (0.4f + 1.3f * chance(n, 8)) + 6.28f * chance(n, 9))), wall = falling(0.04f, 0.0f, abs(r - 0.27f)) * 0.25f;
    float3 cold = mix(float3(0.10f, 0.72f, 0.85f), float3(0.60f, 0.22f, 0.95f), 0.5f + 0.5f * sin(6.28f * hue));
    return AMBER * vessel * (0.35f + 3.0f * flow) * (0.20f + 0.8f * l.prime + 2.2f * l.energy) + mix(GOLD, cold, chance(n, 10)) * (kernel_ * (1.1f + 3 * l.energy) + wall * 0.5f) * (0.25f + l.prime) + AMBER * 0.5f * l.dying * wall;
}
static float3 vaultTint(Skin k, Stage l, float facing, float hue) {
    float3 body = mix(BRONZE, PEARL, smoothstep(0.0f, 0.42f, k.inner)); body = mix(body, IVORY, smoothstep(0.0f, 0.3f, k.age));
    body = mix(body, body * float3(0.62f, 0.42f, 0.30f), 0.75f * l.dying); body = mix(body, PEARL * float3(0.90f, 1.0f, 1.02f), 0.45f * l.young);
    return mix(body, spectrum(hue + 0.45f * facing + 0.5f * k.trap + 0.12f * l.prime), 0.12f + 0.26f * falling(0.22f, 0.02f, k.trap) + 0.16f * l.young);
}
static float3 vaultLight(Skin k, Stage l, float hue, float order) {
    float3 cold = mix(float3(0.06f, 0.70f, 0.85f), float3(0.55f, 0.16f, 0.95f), 0.5f + 0.5f * sin(6.28f * hue));
    return AMBER * pow(saturate(1 - k.inner), 6.0f) * (0.20f + 0.25f * l.prime + 0.9f * l.dying + 3.6f * k.wave + 0.9f * order) + cold * (1.1f * k.wave + 0.9f * order) * falling(0.12f, 0.0f, k.trap) + mix(cold, GOLD, 0.35f) * 0.10f * l.energy;
}

kernel void journey(texture2d<float, access::write> into [[texture(0)]], texture3d<float, access::sample> soup [[texture(1)]], texture3d<float, access::sample> outer [[texture(2)]], texture3d<float, access::sample> inner [[texture(3)]], texture3d<float, access::sample> spirit [[texture(4)]], constant Frame &f [[buffer(0)]], constant Look &look [[buffer(1)]], constant Passage &g [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
    constexpr sampler m(filter::linear, address::clamp_to_edge);
    float2 at = ((float2(id) + 0.5f) / float2(f.size) * 2 - 1) * float2(f.aspect, -1); float3 way = normalize(f.forward.xyz * f.focal + f.right.xyz * at.x + f.up.xyz * at.y), eye = f.eye.xyz;
    float pixel = 1.1f / (f.focal * f.height * 0.5f), jitter = chance(id.x * 7919u + id.y, 5), reach = 6.5f / g.haze, t = 0.05f * g.small * (0.6f + 0.6f * jitter), hue = 0, none_ = 0;
    float3 light = 0; Skin skin = { 0, 0, 0, 0 }, none; Stage l = { 0, 0, 0, 0 }, nil; bool hit = false;
    for (int i = 0; i < 420 && t < reach; i++) {
        float eps = pixel * t, d = place(eye + way * t, g, f, eps, skin, hue, l, outer, inner); if (d < eps) { hit = true; break; }
        float unit = (length(eye + way * t) < 0.5f ? 1.0f : FINER) / FINER;
        light += vaultLight(skin, l, hue, l.accord) * exp(-d * 22 / unit) * min(d, 0.25f * unit) * exp(-g.haze * t) * 0.40f / unit * 0.55f;
        t += max(d, eps * 0.7f);
    }
    float3 back = look.air * (0.5f + 0.8f * saturate(0.5f + 0.5f * way.y)), color = back;
    float3 key = normalize(f.right.xyz * -0.45f + f.up.xyz * 0.8f - f.forward.xyz * 0.25f), rim = normalize(f.forward.xyz * 0.8f + f.up.xyz * 0.45f + f.right.xyz * 0.4f);
    if (hit) {
        float3 p = eye + way * t; float e = max(pixel * t, 1e-6f) * 0.8f; float2 h = float2(1, -1);
        float3 n = h.xyy * place(p + h.xyy * e, g, f, e, none, none_, nil, outer, inner) + h.yyx * place(p + h.yyx * e, g, f, e, none, none_, nil, outer, inner) + h.yxy * place(p + h.yxy * e, g, f, e, none, none_, nil, outer, inner) + h.xxx * place(p + h.xxx * e, g, f, e, none, none_, nil, outer, inner); float steep = length(n); n = steep > 0 ? n / steep : -way;
        if (dot(n, way) > 0) n = -n; place(p, g, f, e, skin, hue, l, outer, inner);
        float unit = 0.075f * (length(p) < 0.5f ? 1.0f / FINER : 1.0f), open = 0, thin = 0, w = 1, shade = 1, s = unit * 0.05f;
        for (int i = 1; i <= 5; i++) { float a = unit * 0.08f * pow(1.9f, float(i)); open += w * saturate(place(p + n * a, g, f, e * 2, none, none_, nil, outer, inner) / a * 1.5f); w *= 0.75f; } open /= 3.05f;
        for (int i = 1; i <= 4; i++) { float a = unit * 0.14f * i; thin += saturate(0.5f + 0.8f * place(p + key * a, g, f, e * 2, none, none_, nil, outer, inner) / a); } thin *= 0.25f;
        for (int i = 0; i < 28 && s < unit * 6; i++) { float d = place(p + n * e * 3 + key * s, g, f, max(e, s * 0.01f), none, none_, nil, outer, inner); shade = min(shade, 9 * d / s); if (shade < 0.01f) break; s += clamp(d, unit * 0.03f, unit * 0.8f); } shade = saturate(shade);
        float facing = saturate(dot(n, -way)), edge = pow(1 - facing, 3.0f); float3 body = vaultTint(skin, l, facing, hue);
        // The heart gives light to all that stands about it.
        float heart = saturate(0.3f + 0.7f * dot(n, -normalize(p)));
        color = body * (look.key * saturate(dot(n, key)) * shade * float3(1, 0.93f, 0.82f) + 0.16f * open * open * float3(0.55f, 0.75f, 0.85f) + 0.35f * heart * open * GOLD) + body * AMBER * 0.34f * thin * thin * (0.25f + 0.75f * open);
        color += open * (pow(saturate(dot(n, normalize(key - way))), 70.0f) * 0.9f * shade + 0.35f * edge * (0.3f + saturate(dot(n, rim)))) * mix(PEARL, spectrum(hue + facing * 1.4f), 0.5f) + vaultLight(skin, l, hue, l.accord) * (0.35f + 0.65f * facing);
        // The nearer one is, the farther one sees in.
        bool small = length(p) < 0.5f; float size = small ? 16.0f : 16 / FINER, clear_ = falling(4.2f, 0.7f, t * size);
        if (clear_ > 0.01f) {
            float3 o = p * size, in = normalize(refract(way, n, 0.75f)); float3 sum = 0; float left = 1, step = 0.013f;
            for (int i = 0; i < 16; i++) { float3 at = o + in * step * (i + jitter); sum += left * organs(at, f.time, l, hue); left *= 0.84f; }
            float veil = 0.30f + 0.70f * facing; color = mix(color, color * 0.50f, 0.7f * clear_ * veil) + sum * 0.23f * clear_ * veil * (1 - 0.55f * smoothstep(0.0f, 1.0f, skin.age));
        }
        color = mix(back, color, exp(-g.haze * t));
    }
    color += light;
    // Motes: they shine where matter changes hands. Only drawn, they carry nothing.
    for (int k = 0; k < 2; k++) {
        float size = k ? 16.0f : 16 / FINER, weight = k ? g.near : 1 - g.near; if (weight < 0.01f) continue;
        float3 o = eye * size * 2.61803f, c = floor(o), turn = sign(way), rate = 1 / max(abs(way), 1e-4f), next = (c + max(turn, 0.0f) - o) * turn * rate;
        for (int i = 0; i < 26; i++) {
            uint n = mixed(uint(int(c.x)) * 73856093u ^ uint(int(c.y)) * 19349663u ^ uint(int(c.z)) * 83492791u); 
            if (chance(n, 1) < 0.55f) {
                float w = 0.12f + 0.3f * chance(n, 2); float3 at = c + 0.5f + 0.36f * sin(f.time * w * float3(1, 1.27f, 0.83f) + 6.28f * float3(chance(n, 3), chance(n, 4), chance(n, 5)));
                float along = dot(at - o, way), away = length(at - o - along * way), far = along / (size * 2.61803f);
                if (along > 0.12f && far < (hit ? t : 1e6f)) {
                    float wide = max(0.0055f + 0.009f * chance(n, 6), 1.4f * pixel * along); float4 v = (k ? inner : outer).sample(flesh, at / (2.61803f * 2 * SPAN) + 0.5f); Stage m = stage(v);
                    float dim = pow(0.0100f / wide, 2.0f); color += weight * min(dim, 1.0f) * exp(-away * away / (wide * wide)) * exp(-g.haze * far * 0.8f) * smoothstep(0.12f, 0.5f, along) * mix(GOLD, AMBER, m.dying) * (0.5f + 5 * m.energy + 2.0f * m.dying);
                }
            }
            if (next.x < next.y && next.x < next.z) { c.x += turn.x; next.x += rate.x; } else if (next.y < next.z) { c.y += turn.y; next.y += rate.y; } else { c.z += turn.z; next.z += rate.z; }
        }
    }
    // The living skin, in front of that or about it.
    float b = dot(eye, way), c = dot(eye, eye) - 0.98f, q = b * b - c, clear = 1; float3 sum = 0; float voxel = 1.0f / soup.get_width();
    // Once one is within, what one came through dissolves behind, so that nothing is left of it when the next world begins.
    float passed = smoothstep(0.302f, 0.370f, length(eye)); if (q > 0 && passed > 0) {
        float step = 1.1f * voxel, u0 = max(-b - sqrt(q), 0.01f) + step * jitter, end = min(-b + sqrt(q), hit ? t : 1e3f), fog = g.haze;
        for (int i = 0; i < 1100 && u0 < end && clear > 0.01f; i++, u0 += step) {
            float3 p = eye + way * u0, u = p * 0.5f + 0.5f; float4 life = spirit.sample(m, u);
            // It draws together where energy runs, and breathes.
            u = 0.5f + 0.5f * p * (1 + 0.016f * stage(life).energy - 0.012f * stage(life).prime + 0.006f * sin(0.7f * f.time + 5 * p.y)); float4 s = soup.sample(m, u); float near = smoothstep(0.02f, 0.14f, u0), dense = smoothstep(0.14f, 0.24f, s.y) * near * look.glow * passed;
            if (dense < 0.004f) { if (s.y > 0.01f) sum += clear * AMBER * s.y * step * near * passed * 0.5f * exp(-fog * u0); continue; }
            float2 e = float2(1.5f * voxel, 0); float3 grad = float3(soup.sample(m, u + e.xyy).y - soup.sample(m, u - e.xyy).y, soup.sample(m, u + e.yxy).y - soup.sample(m, u - e.yxy).y, soup.sample(m, u + e.yyx).y - soup.sample(m, u - e.yyx).y);
            float3 n = -grad / max(length(grad), 1e-4f); float shade = 0, lamp = 0, r = length(p); float3 inward = -p / r;
            for (int k = 1; k <= 7; k++) shade += smoothstep(0.10f, 0.26f, soup.sample(m, u + key * voxel * 2.2f * k * (1 + 0.35f * k)).y); shade = exp(-0.62f * shade);
            for (int k = 1; k <= 4; k++) lamp += smoothstep(0.10f, 0.26f, soup.sample(m, u + inward * voxel * 3.0f * k * (1 + 0.4f * k)).y); lamp = exp(-0.55f * lamp) * (0.35f + 0.65f * saturate(dot(n, inward))) * exp(-3.2f * max(r - 0.34f, 0.0f));
            float facing = saturate(dot(n, -way)), edge = pow(1 - facing, 2.5f), young = 1 - s.z, act = saturate(abs(s.w) * 2.5f), skin = falling(0.34f, 0.20f, s.y);
            float ring = pow(0.5f + 0.5f * sin(RINGS * log(r) + 1.0f * f.time), 8.0f);
            float film = facing * 1.1f + 0.5f * s.z + 2.2f * r; Stage v = stage(life); float3 body = mix(PEARL, IVORY * 0.7f, s.z); body = mix(body, body * float3(0.60f, 0.38f, 0.26f), 0.7f * v.dying * s.z); body = mix(body, body * (0.35f + 1.3f * spectrum(g.hueOut + film)) * float3(1.08f, 0.86f, 1.12f), 0.40f);
            float3 lit = body * (look.key * 0.55f * saturate(0.05f + 0.95f * dot(n, key)) * shade + 0.012f) + mix(GOLD, spectrum(g.hueOut + 0.8f * facing + 0.6f * s.z), 0.65f) * edge * (0.28f + 0.45f * young) * skin
                       + mix(AMBER, GOLD, 0.15f) * lamp * 0.34f + AMBER * smoothstep(0.20f, 0.36f, s.y) * (0.04f + 0.25f * young + 0.18f * ring + 0.35f * v.dying + 1.5f * v.energy)
                       + pow(saturate(dot(n, normalize(key - way))), 50.0f) * shade * 0.8f + act * young * float3(0.10f, 0.70f, 0.85f) * 1.3f + mix(float3(0.10f, 0.65f, 0.85f), float3(0.65f, 0.25f, 0.95f), v.prime) * v.energy * (0.10f + 0.7f * edge);
            // Vessels run in it too.
            float3 y = p * 38 + 0.8f * sin(p.yzx * 17); float ya = gyroid(y), yb = gyroid(y.zxy * 1.13f + 2.4f); lit += AMBER * exp(-9 * (ya * ya + yb * yb)) * (0.06f + 1.5f * pow(0.5f + 0.5f * sin(1.6f * (y.x + y.y + y.z) - 2.4f * f.time), 6.0f)) * smoothstep(0.17f, 0.28f, s.y);
            float a = 1 - exp(-dense * step / voxel * 0.14f); sum += clear * a * mix(back, lit, exp(-fog * u0)); clear *= 1 - a;
        }
    }
    into.write(float4(min(sum + clear * color, 20.0f), 1), id);
}
