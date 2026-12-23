// The key light: a warm lamp of some breadth, far off. What it sees is drawn from its own place into
// two maps, a fine one of what the eye looks at and a wide one of all around that.

/// How the key light reaches a place.
struct KeyLight {
    /// From 0 in full shadow to 1.
    float share;
    /// How far it had to go through tissue to get there; large where nothing is known.
    float depth;
};

/// `pixel` tells neighbouring pixels to look in different places, which makes noise of the steps. `softest` is how
/// far they look around at least, in texels: where nothing hides that noise it takes more than the usual.
KeyLight keyLight(float3 place, float3 normal, float2 pixel, constant FrameUniforms &frame, constant ShadowUniforms &shadows,
                  depth2d<float> fine, depth2d<float> wide, int taps, float softest = 1.5f) {
    constexpr sampler point(coord::normalized, filter::nearest, address::clamp_to_edge);
    // Tells for four texels whether something is in front of a place, and mixes the answers.
    constexpr sampler clear(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::greater_equal);
    float turn = 2 * M_PI_F * pixelFraction(pixel);
    float2x2 spin = float2x2(cos(turn), sin(turn), -sin(turn), cos(turn));
    KeyLight result = { 0.6f, 1e6f };
    float left = 1;
    for (int map = 0; map < 2; map++) {
        // From a little above the skin, so that no place shades itself.
        float texel = shadows.texel[map];
        float4 clip = shadows.clipFromEye[map] * float4(place + normal * 2.5f * texel, 1);
        float2 middle = clip.xy / clip.w;
        // Toward its edge the fine map gives way to the wide one. Beyond that nothing is known and
        // half the light has to do.
        float known = 1 - smoothstep(0.8f, 0.96f, max(abs(middle.x), abs(middle.y)));
        if (known <= 0) continue;
        middle = middle * float2(0.5f, -0.5f) + 0.5f;
        float distance = clip.w;
        // The lamp is a disk of this size as seen on the map.
        float widest = shadows.lamp * shadows.uvPerUnit[map];

        float blockers = 0, sum = 0;
        for (int i = 0; i < taps; i++) {
            float2 spot = spin * (sqrt((float(i) + 0.5f) / float(taps)) * float2(cos(2.39996f * i), sin(2.39996f * i)));
            float z = map == 0 ? fine.sample(point, middle + spot * widest * shadows.search[map]) : wide.sample(point, middle + spot * widest * shadows.search[map]);
            if (z > near / (distance - texel)) {
                blockers += 1;
                sum += near / z;
            }
        }
        KeyLight found = { 1, 0 };
        if (blockers > 0) {
            found.depth = max(distance - sum / blockers, 0.0f);
            float spread = clamp(found.depth * widest, softest / shadows.size[map], max(widest * shadows.search[map], softest / shadows.size[map]));
            // Only what stands clear of the place counts: the wider the look around, the more its own slope rises.
            float lit = 0, edge = near / (distance - 2 * texel - spread / shadows.uvPerUnit[map]);
            for (int i = 0; i < taps; i++) {
                float2 spot = spin * (sqrt((float(i) + 0.5f) / float(taps)) * float2(cos(2.39996f * i), sin(2.39996f * i)));
                lit += map == 0 ? fine.sample_compare(clear, middle + spot * spread, edge) : wide.sample_compare(clear, middle + spot * spread, edge);
            }
            found.share = lit / float(taps);
        }
        result.share += left * known * (found.share - 0.6f);
        // How deep it lies counts by what is known best.
        if (result.depth > 1e5f) result.depth = found.depth;
        left *= 1 - known;
        if (left <= 0) break;
    }
    return result;
}
