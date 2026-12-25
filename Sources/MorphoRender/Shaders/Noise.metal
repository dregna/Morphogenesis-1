// Chance that is the same every time: numbers that follow from whole numbers alone.

uint scatter(uint a, uint b) {
    uint h = (a ^ (b * 0x9e3779b9u + 0x7f4a7c15u)) * 0x85ebca6bu;
    h = (h ^ (h >> 15)) * 0xc2b2ae35u;
    return h ^ (h >> 13);
}

/// Four independent fractions from the bits of one number.
float4 fractions(uint h) {
    return float4(uint4(h, h >> 8, h >> 16, h >> 24) & 255) / 255.0f;
}

/// `value` in the range from 0 to `period`, also if it is negative.
/// For numbers of a few millions at most. Shaders divide whole numbers very slowly, and this is asked many times for a pixel.
uint wrapped(int value, int period) {
    int rest = value - period * int(floor(float(value) / float(period)));
    return uint(rest < 0 ? rest + period : rest >= period ? rest - period : rest);
}

/// Smooth random values from 0 to 1 over a plane that repeats after `period` along x.
float valueNoise(float2 p, uint period, uint seed) {
    float2 cell = floor(p), t = p - cell;
    t = t * t * (3 - 2 * t);
    int2 c = int2(cell);
    uint x0 = wrapped(c.x, int(period)), x1 = (x0 + 1) % period;
    uint row0 = scatter(seed, uint(c.y)), row1 = scatter(seed, uint(c.y + 1));
    float4 v = float4(uint4(scatter(row0, x0), scatter(row0, x1), scatter(row1, x0), scatter(row1, x1)) & 0xffff) / 65535.0f;
    return mix(mix(v.x, v.y, t.x), mix(v.z, v.w, t.x), t.y);
}

/// A different fraction for each pixel, spread evenly among neighbours.
float pixelFraction(float2 pixel) {
    return fract(52.9829189f * fract(dot(floor(pixel), float2(0.06711056f, 0.00583715f))));
}
