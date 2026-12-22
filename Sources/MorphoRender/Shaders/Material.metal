// What tissue is like and how it answers to light. Nothing here knows of limbs but `limbTissue` and
// `livingLight`, so sheets and filaments can use the rest.

/// A piece of living matter as light finds it. Colours are linear.
struct Tissue {
    float3 albedo;
    /// Light of its own.
    float3 emission;
    /// How much of the light from all around gets here past the relief: 0 to 1.
    float openness;
    /// How readily light passes through: 0 for old dense tissue, 1 for a thin film.
    float translucency;
    /// How strongly its surface shines: little, for it is matt.
    float sheen;
};

Tissue mix(Tissue a, Tissue b, float t) {
    return { mix(a.albedo, b.albedo, t), mix(a.emission, b.emission, t), mix(a.openness, b.openness, t),
             mix(a.translucency, b.translucency, t), mix(a.sheen, b.sheen, t) };
}

// MARK: Air

/// What is behind everything, in the direction `ray`: deep darkness with slow clouds in it, and a
/// little light that falls in from above.
float3 airColor(float3 ray, constant FrameUniforms &frame, constant LookUniforms &look) {
    float high = dot(ray, frame.up.xyz), side = dot(ray, frame.right.xyz);
    float3 q = ray * 3.1f + float3(1.7f, 0.3f, 4.1f);
    float cloud = sin(q.x + 1.3f * sin(q.y * 1.7f)) * sin(q.y * 1.3f + 1.1f * sin(q.z * 1.9f)) * sin(q.z * 1.1f + sin(q.x * 2.3f));
    float3 color = mix(look.deep.rgb, look.haze.rgb, saturate(0.3f + 0.9f * high + 0.35f * cloud));
    // Shafts that fan out from a point above the picture.
    float2 from = float2(side + 0.25f, 1.1f - high);
    float fan = atan2(from.x, from.y), far = length(from);
    float shaft = 0.5f + 0.25f * sin(fan * 23 + 1) + 0.25f * sin(fan * 41 + 2.4f);
    float cone = exp(-8 * (fan - 0.1f) * (fan - 0.1f)) * exp(-2.2f * far * far);
    return color + look.haze.rgb * look.shafts * cone * shaft;
}

/// `color` as it looks from the eye, through the air in between. Distances count by that of the focus.
float3 throughAir(float3 color, float3 place, constant FrameUniforms &frame, constant LookUniforms &look) {
    float beyond = max(dot(place, frame.forward.xyz) / frame.focusDistance - look.hazeStart, 0.0f);
    float veil = look.hazeLimit * (1 - exp(-look.hazeDensity * beyond));
    return mix(color, airColor(normalize(place), frame, look), veil);
}

// MARK: Light

/// Tissue in the light of the scene. `normal` includes the relief and `smooth` does not; `ambient`
/// is the share of the surroundings that neighbouring limbs leave open.
float3 lightTissue(Tissue tissue, float3 place, float3 normal, float3 smooth, KeyLight key, float ambient,
                   constant FrameUniforms &frame, constant LookUniforms &look) {
    float3 view = -normalize(place), light = frame.light.xyz;
    // Soft tissue has no sharp line between light and shade.
    float facing = saturate((dot(normal, light) + look.wrap) / (1 + look.wrap));
    float broad = saturate((dot(smooth, light) + look.wrap) / (1 + look.wrap));
    float direct = mix(facing, broad, 0.25f) * key.share * mix(1.0f, tissue.openness, 0.6f);

    float open = ambient * tissue.openness;
    float3 around = mix(look.ambientLow.rgb, look.ambientHigh.rgb, 0.5f + 0.5f * dot(normal, frame.up.xyz)) * open;
    // Light that bounces about in warm crevices comes out warmer.
    around *= mix(tissue.albedo / max(max3(tissue.albedo.r, tissue.albedo.g, tissue.albedo.b), 1e-3f), float3(1), 0.4f + 0.6f * open);
    float3 color = tissue.albedo * (direct * look.key.rgb + around);

    // Through the tissue: the less of it there was on the way, the more.
    float through = exp(-key.depth / look.scatterDepth) * saturate(0.35f - 0.65f * dot(smooth, light));
    color += tissue.translucency * look.scatter.rgb * look.key.rgb * tissue.albedo * through * (0.4f + 0.6f * ambient);

    float edge = 1 - saturate(dot(smooth, view)), rim = edge * edge * edge * edge;
    color += look.rim.rgb * rim * saturate(0.35f + 0.65f * dot(smooth, frame.rim.xyz)) * ambient * (0.4f + 0.6f * tissue.openness);

    // Fine fibres stand on the skin and catch light all along the outline.
    float down = edge * edge * saturate(0.5f + 0.5f * dot(smooth, light));
    color += look.velvet * down * tissue.albedo * (0.5f * key.share * look.key.rgb + look.ambientHigh.rgb * ambient) * (0.4f + 0.6f * tissue.openness);

    float3 between = normalize(light + view);
    float shine = pow(saturate(dot(normal, between)), look.shineWidth);
    color += tissue.sheen * shine * key.share * tissue.openness * look.key.rgb;
    return color + tissue.emission;
}

// MARK: Living light

/// The colour of light from inside: the stronger the paler.
float3 emberColor(float strength, constant LookUniforms &look) {
    return strength * mix(look.ember.rgb, look.emberCore.rgb, saturate(0.35f * strength));
}

/// How strongly a limb glows inside at a place along it. It follows from what the limb does: it is
/// brightest at a tip that works, where a young limb has broken through, and where wounds heal, and
/// pulses run through what is awake.
float livingLight(const device LimbRecord &limb, LimbLife life, float tip, float along, constant FrameUniforms &frame, constant LookUniforms &look) {
    float reach = look.glowReach * limb.scale;
    float awake = smoothstep(0.12f, 0.7f, life.glow);
    // Only while it grows: what rests has ends that are no tips.
    float atTip = look.tipGlow * life.growing * exp(-max(tip - along, 0.0f) / reach) * (0.3f + 0.7f * awake);
    float young = exp(-ticksSince(frame, limb.bornTick) * frame.timeStep / look.birthGlowTime);
    float atBase = exp(-along / reach) * young * look.birthGlow;
    float healing = look.healingGlow * life.damage * life.vigor;

    float phase = pulseOf(limb, frame) - 2 * M_PI_F * fract((limb.pathDistance + along) / (look.pulseLength * limb.scale));
    float crest = 0.5f + 0.5f * cos(phase);
    crest *= crest;
    crest *= crest * crest;
    float pulse = look.pulseGlow * crest * awake;
    return look.glow * (atTip * (0.65f + 0.35f * crest) + atBase + healing + pulse);
}

/// Turns the weave of a limb into tissue. `age` is that of the place, in seconds.
Tissue limbTissue(Weave weave, const device LimbRecord &limb, float tip, float along, float radius, float age, constant FrameUniforms &frame,
                  constant LookUniforms &look) {
    LimbLife life = lifeOf(limb, frame);
    float mature = 1 - exp(-age / look.matureAge), dying = saturate(2 * life.decay + 0.3f * (1 - smoothstep(0.0f, 0.1f, life.vigor)));
    float crest = smoothstep(-0.25f, 0.5f, weave.height), fine = exp(-radius / look.fineRadius);
    float3 outer = mix(look.pearl.rgb, mix(look.ivory.rgb, look.champagne.rgb, look.aging * mature), smoothstep(0.0f, 0.5f, mature));
    outer = mix(outer, look.champagne.rgb * 0.45f, 0.6f * dying);
    float3 strand = mix(mix(look.champagne.rgb, look.gold.rgb, 0.12f), outer, crest) * (1 + look.strandContrast * weave.tone);
    float down = saturate(-0.6f * weave.height);
    float3 inner = mix(mix(look.gold.rgb, look.amber.rgb, saturate(2.5f * down)), look.bronze.rgb, saturate(1.6f * down - 0.8f));
    // Fine limbs are closed: what lies between their strands is only a little deeper.
    inner = mix(inner, look.champagne.rgb * 0.7f, fine);

    Tissue tissue;
    tissue.albedo = mix(strand, inner, weave.inside);
    tissue.openness = mix(look.gapOpenness, 1.0f, crest) * mix(0.55f, 1.0f, weave.round);
    tissue.openness = mix(tissue.openness, look.poreOpenness, weave.inside * weave.deep);
    tissue.translucency = mix(mix(1.0f, 0.45f, mature), 1.3f, fine) * (1 + weave.inside);
    tissue.sheen = look.sheen * mix(1.3f, 0.7f, mature) * crest * (1 + 0.5f * weave.tone);

    float inside = livingLight(limb, life, tip, along, frame, look);
    // Embers smoulder deep in what is alive, each limb at its own time.
    float breath = 0.7f + 0.3f * sin(pulseOf(limb, frame) + 0.7f * along / limb.scale);
    float ember = look.emberGlow * weave.ember * breath * life.vigor * (1 - dying) * mature;
    float strength = inside + ember;
    // Mostly between the strands, and a little through them.
    float shown = weave.inside * (1 - 0.35f * down) + (1 - weave.inside) * mix(look.glowThrough, 0.8f, fine) * (1.4f - 0.4f * crest);
    tissue.emission = emberColor(strength, look) * shown;
    // Even where nothing glows, light that got in elsewhere comes back warm.
    tissue.emission += look.innerWarmth * weave.inside * (1 - 0.6f * down) * mix(look.amber.rgb, look.gold.rgb, 0.3f * (1 - down));
    return tissue;
}
