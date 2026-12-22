// How much of the light from all around neighbouring limbs keep out, from the depth of the picture.
// Everything is at half the size of the picture. The result carries its distance along.

struct OcclusionUniforms {
    /// From pixels of the full picture to tangents, and the middle of the picture.
    float2 middle;
    float perPixel;
    /// In pixels of the full picture: how far to look, at most.
    float reach;
    /// The same for limbs that touch.
    float contactReach;
    float strength;
    int taps;
};

/// The place seen in a pixel of the full picture, relative to the eye: right, down, forward.
float3 seenAt(uint2 pixel, depth2d<float> depth, constant OcclusionUniforms &how) {
    float distance = near / max(depth.read(pixel), 1e-12f);
    return float3((float2(pixel) + 0.5f - how.middle) * how.perPixel, 1) * distance;
}

kernel void occlude(uint2 id [[thread_position_in_grid]], constant OcclusionUniforms &how [[buffer(0)]],
                    depth2d<float> depth [[texture(0)]], texture2d<float, access::write> result [[texture(1)]]) {
    if (id.x >= result.get_width() || id.y >= result.get_height()) return;
    int2 last = int2(depth.get_width(), depth.get_height()) - 1;
    int2 pixel = min(int2(2 * id), last);
    if (depth.read(uint2(pixel)) <= 0) {
        result.write(float4(1, 6e4f, 0, 0), id);
        return;
    }
    float3 here = seenAt(uint2(pixel), depth, how);
    // Of the two neighbours on each axis the one that is more likely on the same surface.
    float3 left = here - seenAt(uint2(max(pixel - int2(1, 0), 0)), depth, how), right = seenAt(uint2(min(pixel + int2(1, 0), last)), depth, how) - here;
    float3 above = here - seenAt(uint2(max(pixel - int2(0, 1), 0)), depth, how), below = seenAt(uint2(min(pixel + int2(0, 1), last)), depth, how) - here;
    float3 dx = pixel.x > 0 && abs(left.z) < abs(right.z) ? left : right, dy = pixel.y > 0 && abs(above.z) < abs(below.z) ? above : below;
    float3 normal = normalize(cross(dy, dx));

    float turn = 2 * M_PI_F * float((id.x * 5 + id.y * 9 + (id.x ^ id.y) * 3) & 15) / 16, sum = 0;
    // Near and far alike count by their distance from the eye, so it works the same at all scales.
    for (int i = 0; i < how.taps; i++) {
        float part = (float(i) + 0.5f) / float(how.taps), angle = turn + 2.39996f * float(i);
        // Close by they are closer.
        int2 spot = pixel + int2(rint(how.reach * part * part * float2(cos(angle), sin(angle)) + sign(float2(cos(angle), sin(angle)))));
        if (any(spot < 0) || any(spot > last)) continue;
        float3 away = seenAt(uint2(spot), depth, how) - here;
        float size = length_squared(away) / (here.z * here.z), reach = how.reach * how.perPixel;
        float rise = dot(away, normal) / here.z - 0.0015f;
        // What stands far in front is another limb with air in between.
        float fades = saturate(1 - size / (reach * reach));
        sum += max(rise, 0.0f) / sqrt(size + 1e-9f) * fades;
    }
    float open = saturate(1 - how.strength * 2 * sum / float(how.taps));
    // What rises steeply right beside the place, with no gap in between, is another limb that this one
    // cuts into. The nearer the more.
    float2 bend = 0;
    for (int i = 0; i < 8; i++) {
        float part = 0.25f + 0.75f * float(i & 1), angle = turn + 0.25f * M_PI_F * float(i);
        float2 way = float2(cos(angle), sin(angle));
        int2 spot = pixel + int2(rint(how.contactReach * part * way));
        if (any(spot < 0) || any(spot > last)) continue;
        float3 away = seenAt(uint2(spot), depth, how) - here;
        float size = length(away), wide = how.contactReach * part * how.perPixel * here.z;
        bend -= way * smoothstep(0.05f, 0.4f, dot(away, normal) / size) * (1 - smoothstep(1.5f, 3.0f, size / wide));
    }
    result.write(float4(open, here.z, bend / max(length(bend), 2.5f)), id);
}

/// Averages over the pattern of 4 × 4 directions, but not across the outline of a limb.
kernel void smoothOcclusion(uint2 id [[thread_position_in_grid]], texture2d<float> rough [[texture(0)]],
                            texture2d<float, access::write> result [[texture(1)]]) {
    int2 last = int2(rough.get_width(), rough.get_height()) - 1;
    if (any(int2(id) > last)) return;
    float distance = rough.read(id).y, total = 0;
    // The bend on the two sides of a line is opposite. So its direction and its strength are averaged apart.
    float4 sum = 0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            float4 value = rough.read(uint2(clamp(int2(id) + int2(x, y), 0, last)));
            float weight = (abs(x) == 2 ? 0.5f : 1.0f) * (abs(y) == 2 ? 0.5f : 1.0f) * exp2(-40 * abs(value.y / distance - 1));
            sum += weight * float4(value.xzw, length(value.zw));
            total += weight;
        }
    }
    result.write(float4(sum.x / total, distance, sum.yz * (sum.w / (total * max(length(sum.yz), 1e-6f)))), id);
}
