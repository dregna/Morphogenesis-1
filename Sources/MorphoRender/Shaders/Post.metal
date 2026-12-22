// From the linear picture to what a display shows.

struct ScreenVertex {
    float4 position [[position]];
};

vertex ScreenVertex screenVertex(uint index [[vertex_id]]) {
    return { float4(index == 1 ? 3 : -1, index == 2 ? 3 : -1, 0, 1) };
}

/// The target is an sRGB format and encodes by itself.
fragment float4 screenFragment(ScreenVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]],
                               texture2d<float> picture [[texture(0)]]) {
    float3 color = picture.read(uint2(in.position.xy)).rgb * frame.exposure;
    // Straight up to a half, then a shoulder that never quite reaches white.
    return float4(select(color, 1 - 0.25f / max(color, 0.5f), color > 0.5f), 1);
}
