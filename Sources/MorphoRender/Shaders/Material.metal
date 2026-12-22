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
    /// 1 for tissue so new that it shimmers like pearl, 0 for grown tissue, down to -1 for old.
    float freshness;
};

Tissue mix(Tissue a, Tissue b, float t) {
    return { mix(a.albedo, b.albedo, t), mix(a.emission, b.emission, t), mix(a.openness, b.openness, t),
             mix(a.translucency, b.translucency, t), mix(a.sheen, b.sheen, t), mix(a.freshness, b.freshness, t) };
}

// MARK: Air

/// What is behind everything, in the direction `ray` of the world: deep darkness with slow clouds in
/// it, brighter above, and a little light that falls in from there.
float3 airColor(float3 ray, constant LookUniforms &look) {
    float3 q = ray * 4.3f + float3(1.7f, 0.3f, 4.1f);
    float cloud = sin(q.x + 1.3f * sin(q.y * 1.7f)) * sin(q.y * 1.3f + 1.1f * sin(q.z * 1.9f)) * sin(q.z * 1.1f + sin(q.x * 2.3f));
    float3 color = mix(look.deep.rgb, look.haze.rgb, saturate(0.36f + 0.42f * ray.y + 0.42f * cloud));
    // Shafts all around, some brighter than others. They come down from so high that they are upright.
    float around = atan2(ray.x, ray.z), level = length(ray.xz);
    float shaft = 0.5f + 0.3f * sin(19 * around + 3 * sin(3 * around)) + 0.2f * sin(43 * around + 2.4f + 4 * ray.y);
    float cone = saturate(0.35f + 0.4f * sin(2 * around + 0.6f) + 0.35f * sin(5 * around + 2)) * smoothstep(0.25f, 0.8f, level);
    return color + look.haze.rgb * look.shafts * 0.26f * cone * shaft * smoothstep(-0.7f, 0.7f, ray.y);
}

/// `color` as it looks from the eye, through the air in between. Distances count by that of the focus.
float3 throughAir(float3 color, float3 place, constant FrameUniforms &frame, constant LookUniforms &look) {
    float beyond = max(dot(place, frame.forward.xyz) / frame.focusDistance - look.hazeStart, 0.0f);
    float veil = look.hazeLimit * (1 - exp(-look.hazeDensity * beyond));
    return mix(color, airColor(normalize(place), look), veil);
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
    float3 around = mix(look.ambientLow.rgb, look.ambientHigh.rgb, 0.5f + 0.5f * normal.y) * open;
    // Light that bounces about in warm crevices comes out warmer.
    around *= mix(tissue.albedo / max(max3(tissue.albedo.r, tissue.albedo.g, tissue.albedo.b), 1e-3f), float3(1), 0.4f + 0.6f * open);
    float3 color = tissue.albedo * (direct * look.key.rgb + around);

    // Through the tissue: the less of it there was on the way, the more.
    float through = exp(-key.depth / look.scatterDepth) * saturate(0.35f - 0.65f * dot(smooth, light));
    color += tissue.translucency * look.scatter.rgb * look.key.rgb * tissue.albedo * through * (0.4f + 0.6f * ambient);

    float edge = 1 - saturate(dot(smooth, view)), rim = edge * edge * edge * edge;
    color += look.rim.rgb * rim * (0.75f + 0.6f * tissue.freshness) * saturate(0.35f + 0.65f * dot(smooth, frame.rim.xyz)) * ambient * (0.4f + 0.6f * tissue.openness);

    // Fine fibres stand on the skin and catch light all along the outline.
    float down = edge * edge * saturate(0.5f + 0.5f * dot(smooth, light));
    color += look.velvet * down * tissue.albedo * (0.5f * key.share * look.key.rgb + look.ambientHigh.rgb * ambient) * (0.4f + 0.6f * tissue.openness);

    float3 between = normalize(light + view);
    float shine = pow(saturate(dot(normal, between)), look.shineWidth * exp2(1.3f * tissue.freshness));
    color += tissue.sheen * shine * key.share * tissue.openness * look.key.rgb;
    return color + tissue.emission;
}

// MARK: Living light

/// The colour of light from inside: the stronger the paler.
float3 emberColor(float strength, constant LookUniforms &look) {
    return strength * mix(look.ember.rgb, look.emberCore.rgb, saturate(0.35f * strength));
}

/// Energy on its way out from the root at a place of a limb.
struct Flow {
    /// How far it has come: the way through the body, all along the skin that is seen.
    float path;
    /// How much of it there is, from 0 to 1.
    float power;
};

/// Path and power go over from host to limb without a leap where the one comes out of the other. So
/// a limb begins with what its host has there, and comes into its own over its first stretch.
Flow flowAt(const device LimbRecord *records, uint index, float along, constant FrameUniforms &frame) {
    Flow flow = { records[index].pathDistance + along, 0 };
    float pathShare = 1, powerShare = 1;
    for (int i = 0; i < 10; i++) {
        const device LimbRecord &limb = records[index];
        LimbLife life = lifeOf(limb, frame);
        float own = smoothstep(0.15f, 0.8f, life.glow) * saturate(1.5f * life.vigor) * smoothstep(0.12f, 0.7f, limb.scale);
        float t = progress(frame, limb.rootTick, limb.rootTicks);
        float exit = mix(limb.rootBefore.exit, limb.root.exit, t) * limb.spacing, since = max(along - exit, 0.0f);
        float share = limb.host == noLimb || i == 9 ? 0 : powerShare * exp(-since / (6 * limb.scale));
        flow.power += (powerShare - share) * own;
        powerShare = share;
        if (limb.host == noLimb) break;
        const device LimbRecord &host = records[limb.host];
        along = mix(limb.rootBefore.seat, limb.root.seat, t) * host.spacing;
        // Its axis has come this much further than the skin of the host from which it rises.
        float ahead = limb.pathDistance + exit - host.pathDistance - along;
        pathShare *= exp(-since / (4 * abs(ahead) + 1e-3f));
        flow.path -= pathShare * ahead;
        if (powerShare < 0.004f && pathShare < 0.004f) break;
        index = limb.host;
    }
    return flow;
}

/// A crest of energy, where one passes. They set out from the root one after another, most of them
/// faint, and all limbs see the same ones, each when it gets there.
/// `beat` and `beatPart` are those of `FrameUniforms`.
float crestAt(float path, int beat, float beatPart, constant LookUniforms &look) {
    // They hasten in some stretches of the body and linger in others, but never turn.
    float way = path / look.crestSpacing, phase = beatPart - way - 0.1f * sin(0.057f * path) - 0.04f * sin(0.131f * path + 2);
    float whole = floor(phase), behind = (phase - whole) * look.crestSpacing;
    float chance = fractions(scatter(uint(beat) + uint(int(whole)), 31)).x, strength = 0.12f + 0.88f * chance * chance * chance;
    // A soft head, and a tail that dies away before the next one comes.
    return strength * 1.4f * smoothstep(0.0f, 0.8f * look.crestLength, behind) * exp(-behind / look.crestLength)
        * smoothstep(0.0f, 0.2f, 1 - phase + whole);
}

/// How strongly a limb glows inside at a place along it. It follows from what the limb does: it is
/// brightest at a tip that works and where a young limb has broken through, and
/// crests of energy run through what is awake.
float livingLight(const device LimbRecord &limb, LimbLife life, float tip, float along, Flow flow, constant FrameUniforms &frame, constant LookUniforms &look) {
    float reach = look.glowReach * limb.scale;
    float awake = smoothstep(0.12f, 0.7f, life.glow);
    // Only while it grows: what rests has ends that are no tips.
    float atTip = look.tipGlow * life.growing * exp(-max(tip - along, 0.0f) / reach) * (0.3f + 0.7f * awake);
    float young = exp(-ticksSince(frame, limb.bornTick) * frame.timeStep / look.birthGlowTime);
    float atBase = exp(-along / reach) * young * look.birthGlow;
    float crest = crestAt(flow.path, frame.beat, frame.beatPart, look) * flow.power;
    return look.glow * (0.8f * atTip * (1 + 0.5f * crest) + atBase + look.pulseGlow * crest);
}

/// Turns the weave of a limb into tissue. `age` is that of the place, in seconds.
Tissue limbTissue(Weave weave, const device LimbRecord &limb, float tip, float along, float radius, float age, Flow flow, constant FrameUniforms &frame,
                  constant LookUniforms &look) {
    LimbLife life = lifeOf(limb, frame);
    float mature = 1 - exp(-age / look.matureAge), old = look.aging * (1 - exp(-age / look.oldAge)), dying = saturate(2 * life.decay + 0.3f * (1 - smoothstep(0.0f, 0.1f, life.vigor)));
    float crest = smoothstep(-0.25f, 0.5f, weave.height), fine = exp(-radius / look.fineRadius);
    float3 outer = mix(look.pearl.rgb, look.ivory.rgb, mature);
    outer = mix(outer, mix(look.champagne.rgb, look.bronze.rgb, 0.12f), old);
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
    tissue.translucency = mix(mix(1.0f, 0.5f, mature) * (1 - 0.5f * old), 1.3f, fine) * (1 + weave.inside);
    tissue.sheen = look.sheen * mix(2.0f, 0.9f, mature) * (1 - 0.4f * old) * crest * (1 + 0.5f * weave.tone);
    tissue.freshness = 1 - mature - old;

    float inside = livingLight(limb, life, tip, along, flow, frame, look);
    // Embers smoulder deep in what is alive, each limb at its own time.
    float breath = 0.7f + 0.3f * sin(2 * M_PI_F * (frame.beatPart + fractions(limb.seed).x) + 0.7f * along / limb.scale);
    float ember = look.emberGlow * weave.ember * breath * life.vigor * (1 - dying) * mature;
    // Wounds are known only for a limb as a whole. They are seen to heal deep in its pores.
    float healing = look.glow * look.healingGlow * life.damage * life.vigor * (0.12f + weave.deep);
    float strength = inside + ember + healing;
    // Mostly between the strands, and a little through them.
    float shown = weave.inside * (1 - 0.35f * down) + (1 - weave.inside) * mix(look.glowThrough, 0.8f, fine) * (1.4f - 0.4f * crest);
    tissue.emission = emberColor(strength, look) * shown;
    // Even where nothing glows, light that got in elsewhere comes back warm.
    tissue.emission += look.innerWarmth * weave.inside * (1 - 0.6f * down) * mix(look.amber.rgb, look.gold.rgb, 0.3f * (1 - down));
    return tissue;
}
