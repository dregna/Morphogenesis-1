// From a finished picture to a window of another size, and into the dark and out of it.

struct PresentUniforms {
    /// Share of the light that is let through.
    float shade;
    /// Changes with every frame, so that the noise does not stand still.
    uint chance;
};

/// Catmull and Rom's curve through the pixels, which keeps lines as fine as they are where a plain blend would soften them.
/// Five looks between pixels do for sixteen at them; the corners, which have next to no weight, are left out.
float3 enlarged(texture2d<float> picture, float2 spot) {
    float2 size = float2(picture.get_width(), picture.get_height()), place = spot * size, middle = floor(place - 0.5f) + 0.5f, f = place - middle;
    float2 w0 = f * (-0.5f + f * (1 - 0.5f * f)), w1 = 1 + f * f * (-2.5f + 1.5f * f), w2 = f * (0.5f + f * (2 - 1.5f * f)), w3 = f * f * (-0.5f + 0.5f * f);
    float2 inner = w1 + w2, near = (middle - 1) / size, between = (middle + w2 / inner) / size, far = (middle + 2) / size;
    float4 sum = float4(picture.sample(smoothly, between).rgb, 1) * inner.x * inner.y;
    sum += float4(picture.sample(smoothly, float2(near.x, between.y)).rgb, 1) * w0.x * inner.y;
    sum += float4(picture.sample(smoothly, float2(far.x, between.y)).rgb, 1) * w3.x * inner.y;
    sum += float4(picture.sample(smoothly, float2(between.x, near.y)).rgb, 1) * inner.x * w0.y;
    sum += float4(picture.sample(smoothly, float2(between.x, far.y)).rgb, 1) * inner.x * w3.y;
    // The curve overshoots beside bright lines. Nothing becomes darker or brighter than what is around it.
    float2 corner = (middle + 0.5f) / size;
    float4 red = picture.gather(smoothly, corner, int2(0), component::x), green = picture.gather(smoothly, corner, int2(0), component::y),
           blue = picture.gather(smoothly, corner, int2(0), component::z);
    float3 low = float3(min(min(red.x, red.y), min(red.z, red.w)), min(min(green.x, green.y), min(green.z, green.w)), min(min(blue.x, blue.y), min(blue.z, blue.w)));
    float3 high = float3(max(max(red.x, red.y), max(red.z, red.w)), max(max(green.x, green.y), max(green.z, green.w)), max(max(blue.x, blue.y), max(blue.z, blue.w)));
    return clamp(sum.rgb / sum.a, low, high);
}

/// The target takes encoded values as they are.
fragment float4 presentFragment(ScreenVertex in [[stage_in]], constant PresentUniforms &how [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    float3 color = enlarged(picture, in.spot) * how.shade;
    float3 encoded = select(1.055f * pow(max(color, 1e-6f), 1 / 2.4f) - 0.055f, 12.92f * color, color < 0.0031308f);
    // Between the pixels of the picture and in half darkness there would be steps again.
    uint2 pixel = uint2(in.position.xy);
    uint chance = scatter(scatter(pixel.x, pixel.y), how.chance);
    float4 a = fractions(chance), b = fractions(scatter(chance, 1));
    return float4(saturate(encoded + (a.xyz - b.xyz) / 255 * min(how.shade * 4, 1.0f)), 1);
}
