// From the linear picture to what a display shows: the lens, the glow around real light, and film.

struct ScreenVertex {
    float4 position [[position]];
    /// From 0 to 1, right and down.
    float2 spot;
};

vertex ScreenVertex screenVertex(uint index [[vertex_id]]) {
    float2 corner = float2(index == 1 ? 3 : -1, index == 2 ? 3 : -1);
    return { float4(corner, 0, 1), float2(0.5f + 0.5f * corner.x, 0.5f - 0.5f * corner.y) };
}

constexpr sampler smoothly(coord::normalized, filter::linear, address::clamp_to_edge);

/// The radius of the disk that a point becomes, in pixels of the full picture; negative in front of
/// what is in focus.
float blurOf(float depth, constant FrameUniforms &frame, float widest) {
    // `depth` is the near distance over the distance.
    return clamp(frame.blur * (1 - depth * frame.focusDistance / near), -widest, widest);
}

struct LensUniforms {
    /// In pixels of the full picture.
    float widest;
    int taps;
};

/// Half the size: colour, and the blur in the fourth channel. Bright specks count less within
/// their group of four, so that they do not flicker.
fragment float4 lensPrepareFragment(ScreenVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LensUniforms &lens [[buffer(1)]],
                                    texture2d<float> picture [[texture(0)]], depth2d<float> depth [[texture(1)]]) {
    uint2 corner = 2 * uint2(in.position.xy), last = uint2(picture.get_width(), picture.get_height()) - 1;
    float4 sum = 0;
    float nearest = 0, total = 0, clear = 1;
    for (uint i = 0; i < 4; i++) {
        uint2 pixel = min(corner + uint2(i & 1, i >> 1), last);
        float4 found = picture.read(pixel);
        float3 color = found.rgb;
        clear = min(clear, found.a);
        float weight = 1 / (1 + max3(color.r, color.g, color.b));
        sum += weight * float4(color, 0);
        total += weight;
        nearest = max(nearest, depth.read(pixel));
    }
    // Loose hairs are as sharp as the limb they stand on, whatever is behind them.
    return float4(sum.rgb / total, saturate(clear) * blurOf(nearest, frame, lens.widest));
}

/// Gathers the disks of all points around that reach here. The fourth channel says how much of the
/// result is blurred.
fragment float4 lensFragment(ScreenVertex in [[stage_in]], constant LensUniforms &lens [[buffer(1)]], texture2d<float> picture [[texture(0)]]) {
    float2 pixel = 1 / float2(picture.get_width(), picture.get_height());
    float4 middle = picture.sample(smoothly, in.spot);
    float own = abs(middle.a), widest = 0.5f * lens.widest;
    float3 sum = middle.rgb;
    float total = 1, blurred = smoothstep(1.0f, 2.5f, own);
    float turn = 2 * M_PI_F * pixelFraction(in.position.xy);
    for (int i = 0; i < lens.taps; i++) {
        float radius = widest * sqrt((float(i) + 0.5f) / float(lens.taps)), angle = 2.39996f * float(i) + turn;
        float4 there = picture.sample(smoothly, in.spot + radius * float2(cos(angle), sin(angle)) * pixel);
        float reach = abs(there.a);
        // What lies behind does not spill over what is in front of it.
        if (there.a > middle.a) reach = min(reach, 2 * own);
        float share = smoothstep(radius - 0.7f, radius + 0.7f, 0.5f * reach);
        sum += mix(sum / total, there.rgb, share);
        blurred += mix(blurred / total, smoothstep(1.0f, 2.5f, reach), share);
        total += 1;
    }
    return float4(sum, blurred) / total;
}

/// What is bright enough to glow.
fragment float4 bloomPrepareFragment(ScreenVertex in [[stage_in]], constant LookUniforms &look [[buffer(2)]], texture2d<float> picture [[texture(0)]]) {
    float2 pixel = 1 / float2(picture.get_width(), picture.get_height());
    float3 sum = 0;
    float total = 0;
    for (int i = 0; i < 4; i++) {
        float3 color = picture.sample(smoothly, in.spot + pixel * (float2(i & 1, i >> 1) * 2 - 1)).rgb * look.exposure;
        float bright = max3(color.r, color.g, color.b), over = max(bright - look.bloomThreshold, 0.0f);
        color *= over * over / (over + 0.5f) / max(bright, 1e-4f);
        float weight = 1 / (1 + over);
        sum += weight * color;
        total += weight;
    }
    return float4(sum / total, 1);
}

fragment float4 bloomDownFragment(ScreenVertex in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
    float2 pixel = 1 / float2(picture.get_width(), picture.get_height());
    float3 sum = 4 * picture.sample(smoothly, in.spot).rgb;
    for (int i = 0; i < 4; i++) sum += picture.sample(smoothly, in.spot + pixel * (float2(i & 1, i >> 1) * 2 - 1)).rgb;
    return float4(sum / 8, 1);
}

/// Adds the next smaller picture, blurred, to this one, which blending does.
fragment float4 bloomUpFragment(ScreenVertex in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
    float2 pixel = 1 / float2(picture.get_width(), picture.get_height());
    float3 sum = 0;
    for (int i = 0; i < 4; i++) {
        sum += 2 * picture.sample(smoothly, in.spot + 0.5f * pixel * (float2(i & 1, i >> 1) * 2 - 1)).rgb;
        sum += picture.sample(smoothly, in.spot + pixel * (i < 2 ? float2(2 * i - 1, 0) : float2(0, 2 * i - 5))).rgb;
    }
    return float4(sum / 12, 1);
}

constant bool hasLens [[function_constant(3)]];
constant bool hasBloom [[function_constant(4)]];

/// Like film: a soft toe, a long shoulder, and bright colours that go toward white. After Narkowicz's
/// and Hill's fits to the ACES curves.
float3 film(float3 color) {
    const float3x3 into = float3x3(float3(0.59719f, 0.07600f, 0.02840f), float3(0.35458f, 0.90834f, 0.13383f), float3(0.04823f, 0.01566f, 0.83777f));
    const float3x3 out = float3x3(float3(1.60475f, -0.10208f, -0.00327f), float3(-0.53108f, 1.10813f, -0.07276f), float3(-0.07367f, -0.00605f, 1.07602f));
    color = into * color;
    color = (color * (color + 0.0245786f) - 0.000090537f) / (color * (0.983729f * color + 0.4329510f) + 0.238081f);
    return saturate(out * color);
}

/// One pixel of the picture. Strands are often only two pixels wide, and seen once in each. Where
/// there is a line, this blends along it, which takes off the steps but leaves it as fine as it was.
float4 smoothed(uint2 pixel, float2 spot, texture2d<float> picture) {
    uint2 last = uint2(picture.get_width(), picture.get_height()) - 1;
    float bright[9];
    for (int i = 0; i < 9; i++) {
        uint2 there = uint2(clamp(int2(pixel) + int2(i % 3 - 1, i / 3 - 1), int2(0), int2(last)));
        float value = dot(picture.read(there).rgb, float3(0.3f, 0.6f, 0.1f));
        bright[i] = value / (0.3f + value);
    }
    float4 middle = picture.read(pixel);
    // The mean product of the slopes finds the way of a line also on its crest, where the slope is nothing.
    float xx = 0, yy = 0, xy = 0;
    for (int i = 0; i < 2; i++) {
        for (int j = 0; j < 2; j++) {
            int k = 3 * j + i;
            float x = 0.5f * (bright[k + 1] + bright[k + 4] - bright[k] - bright[k + 3]);
            float y = 0.5f * (bright[k + 3] + bright[k + 4] - bright[k] - bright[k + 1]);
            xx += x * x;
            yy += y * y;
            xy += x * y;
        }
    }
    float gap = length(float2(xx - yy, 2 * xy)), lined = gap / (xx + yy + 4e-4f);
    // Where nothing says which way it runs, a little on all sides does it.
    float2 one = 0.5f / float2(last + 1);
    float4 around = 0.25f * (picture.sample(smoothly, spot + one) + picture.sample(smoothly, spot - one)
                             + picture.sample(smoothly, spot + float2(one.x, -one.y)) + picture.sample(smoothly, spot + float2(-one.x, one.y)));
    float turn = 0.5f * atan2(2 * xy, xx - yy);
    float2 way = float2(-sin(turn), cos(turn)) / float2(last + 1);
    float4 near = picture.sample(smoothly, spot + 0.75f * way) + picture.sample(smoothly, spot - 0.75f * way);
    float4 far = picture.sample(smoothly, spot + 1.9f * way) + picture.sample(smoothly, spot - 1.9f * way);
    return mix(around, 0.2f * middle + 0.25f * near + 0.15f * far, min(1.3f * lined, 1.0f));
}

/// The target is an sRGB format and encodes by itself.
fragment float4 screenFragment(ScreenVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LensUniforms &lens [[buffer(1)]],
                               constant LookUniforms &look [[buffer(2)]], texture2d<float> picture [[texture(0)]],
                               depth2d<float> depth [[texture(1)]], texture2d<float> soft [[texture(2)]], texture2d<float> glow [[texture(3)]]) {
    uint2 pixel = uint2(in.position.xy);
    float4 sharp = smoothed(pixel, in.spot, picture);
    float3 color = sharp.rgb;
    if (hasLens) {
        // A little more smoothing takes the last grain out of it.
        float2 step = 0.75f / float2(soft.get_width(), soft.get_height());
        float4 blurred = 0.25f * (soft.sample(smoothly, in.spot + step * float2(1, 0.4f)) + soft.sample(smoothly, in.spot + step * float2(-0.4f, 1))
                                  + soft.sample(smoothly, in.spot - step * float2(1, 0.4f)) + soft.sample(smoothly, in.spot - step * float2(-0.4f, 1)));
        float own = smoothstep(1.0f, 2.5f, abs(blurOf(depth.read(pixel), frame, lens.widest)));
        color = mix(color, blurred.rgb, saturate(sharp.a) * max(own, blurred.a));
    }
    color *= look.exposure;
    if (hasBloom) color += look.bloom * glow.sample(smoothly, in.spot).rgb;
    float2 off = (in.spot - 0.5f) * float2(float(picture.get_width()) / float(picture.get_height()), 1);
    color *= 1 - look.vignette * smoothstep(0.15f, 1.1f, length_squared(off));
    color = film(color);

    // Noise of the size of a step of the display hides the steps in the dark. It is added to the encoded value.
    float3 encoded = select(1.055f * pow(max(color, 1e-6f), 1 / 2.4f) - 0.055f, 12.92f * color, color < 0.0031308f);
    uint chance = scatter(scatter(pixel.x, pixel.y), 3);
    float4 a = fractions(chance), b = fractions(scatter(chance, 1));
    encoded = saturate(encoded + look.grain * (a.xyz - b.xyz) / 255);
    return float4(select(pow((encoded + 0.055f) / 1.055f, 2.4f), encoded / 12.92f, encoded < 0.04045f), 1);
}
