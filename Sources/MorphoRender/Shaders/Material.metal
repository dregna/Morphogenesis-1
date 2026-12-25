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
    /// How thick the film of moisture on it is, in thousandths of a millimetre; 0 where it is dry.
    float moisture;
};

Tissue mix(Tissue a, Tissue b, float t) {
    return { mix(a.albedo, b.albedo, t), mix(a.emission, b.emission, t), mix(a.openness, b.openness, t),
             mix(a.translucency, b.translucency, t), mix(a.sheen, b.sheen, t), mix(a.freshness, b.freshness, t), mix(a.moisture, b.moisture, t) };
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
    return color + look.shaft.rgb * look.shafts * 0.26f * cone * shaft * smoothstep(-0.7f, 0.7f, ray.y);
}

/// `color` as it looks from the eye, through the air in between. Distances count by that of the focus.
float3 throughAir(float3 color, float3 place, constant FrameUniforms &frame, constant LookUniforms &look) {
    float beyond = max(dot(place, frame.forward.xyz) / frame.focusDistance - look.hazeStart, 0.0f);
    float veil = look.hazeLimit * (1 - exp(-look.hazeDensity * beyond));
    return mix(color, airColor(normalize(place), look), veil);
}

// MARK: Light

/// Which part of white light a film throws back at most, by colour: light from its two faces meets again, and what is left of it depends on how thick
/// the film is, in thousandths of a millimetre, and on the angle. `facing` is 1 for who looks straight at it.
float3 interference(float layer, float facing) {
    float way = 2 * 1.38f * layer * sqrt(1 - (1 - facing * facing) / (1.38f * 1.38f));
    return 0.5f - 0.5f * cos(2 * M_PI_F * way / float3(0.61f, 0.54f, 0.46f));
}

/// The shimmer of the moisture on strands: most of it where one looks along them and where the lamp is mirrored, and a little everywhere.
float3 moistLight(Tissue tissue, float3 normal, float3 smooth, float3 view, float share, float3 around, constant FrameUniforms &frame, constant LookUniforms &look) {
    float3 bent = normalize(normal + smooth);
    float facing = saturate(dot(bent, view)), edge = 1 - facing;
    // It has drained from what is above.
    float3 colors = interference(tissue.moisture * (1 - 0.28f * smooth.y), facing);
    colors = mix(float3(dot(colors, 0.333f)), colors, look.iridescence);
    float mirrored = pow(saturate(dot(bent, normalize(frame.light.xyz + view))), 9.0f);
    return look.wet * colors * (dot(around, 0.333f) * (0.24f + 1.0f * edge * edge) + share * dot(look.key.rgb, 0.333f) * (0.05f + 0.14f * edge * edge * edge + 0.16f * mirrored));
}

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
    if (look.wet > 0 && tissue.moisture > 0) color += moistLight(tissue, normal, smooth, view, key.share, look.ambientHigh.rgb * ambient, frame, look) * tissue.openness;
    return color + tissue.emission;
}

// MARK: Living light

/// The colour of living light there.
float3 livingColor(float hue, constant LookUniforms &look) {
    float x = 3 * saturate(hue);
    return x < 1 ? mix(look.first.rgb, look.second.rgb, x) : x < 2 ? mix(look.second.rgb, look.third.rgb, x - 1) : mix(look.third.rgb, look.fourth.rgb, x - 2);
}

float3 faintEmber(float hue, constant LookUniforms &look) {
    return look.variety > 0 ? mix(look.ember.rgb, livingColor(hue, look), look.variety) : look.ember.rgb;
}

/// The colour of light from inside: the stronger the paler.
float3 emberColor(float strength, float hue, constant LookUniforms &look) {
    float3 faint = look.ember.rgb, strong = look.emberCore.rgb;
    if (look.variety > 0) {
        float3 own = livingColor(hue, look);
        faint = mix(faint, own, look.variety);
        strong = mix(strong, mix(own, float3(max3(own.r, own.g, own.b)), 0.22f), look.variety);
    }
    return strength * mix(faint, strong, saturate(0.35f * strength));
}

float3 beadColor(float hue, constant LookUniforms &look) {
    return look.variety > 0 ? mix(look.bead.rgb, livingColor(hue + 0.15f, look), 0.6f * look.variety) : look.bead.rgb;
}

/// Energy on its way out from the root at a place of a limb.
struct Flow {
    /// How far it has come: the way through the body, all along the skin that is seen.
    float path;
    /// How much of it there is, from 0 to 1.
    float power;
};

/// Path and power go over from host to limb without a leap where the one comes out of the other. So
/// a limb begins with what its host has there, and comes into its own over its first stretch. See
/// `EnergyFlow.swift`, where this is done as well.
Flow flowAt(LimbFlow limb, float along) {
    float since = max(along - limb.exit, 0.0f);
    return { limb.start + along - exp(-since / (4 * abs(limb.ahead) + 1e-3f)) * limb.ahead,
             mix(limb.own, limb.power, exp(-since / limb.reach)) * limb.fade };
}

/// Where a place stands between the first and the last of the colours of living light, from 0 to 1. It follows from how far the light has come through the
/// body, `path`, from the family of the limb, since each takes after its host, and from how well the limb is. A limb begins with what its host has
/// there, and goes over into its own as with the power.
float hueAt(LimbFlow limb, float along, float path, constant LookUniforms &look) {
    if (look.variety <= 0) return 0;
    float share = exp(-max(along - limb.exit, 0.0f) / limb.reach);
    return 1 - exp(-max(path, 0.0f) / look.hueWay) + look.hueLineage * mix(limb.ownKin, limb.kin, share) + look.hueVigor * (mix(limb.ownVigor, limb.vigor, share) - 0.5f);
}

/// How many crests have passed a place since the beat began, less how many have yet to get there.
float crestPhase(float path, float beatPart, constant LookUniforms &look) {
    // They hasten in some stretches of the body and linger in others. The slopes of these waves add up to
    // less than 0.5, so that crests never turn, however far apart they are.
    float way = path + 4.2f * sin(0.057f * path) + 1.68f * sin(0.131f * path + 2);
    return beatPart - way / look.crestSpacing;
}

/// A crest of energy, where one passes. They set out from the root one after another, most of them
/// faint, and all limbs see the same ones, each when it gets there.
/// `beat` and `beatPart` are those of `FrameUniforms`.
float crestAt(float path, int beat, float beatPart, constant LookUniforms &look) {
    float phase = crestPhase(path, beatPart, look);
    float whole = floor(phase), behind = (phase - whole) * look.crestSpacing;
    float chance = fractions(scatter(uint(beat) + uint(int(whole)), 31)).x, strength = 0.12f + 0.88f * chance * chance * chance;
    // A soft head, and a tail that dies away before the next one comes.
    return strength * 1.4f * smoothstep(0.0f, 0.8f * look.crestLength, behind) * exp(-behind / look.crestLength)
        * smoothstep(0.0f, 0.2f, 1 - phase + whole);
}

/// How much stouter a limb is while a crest of energy passes, 1 where none does. It holds still where it leaves its host and at its end, and
/// all along if it is dormant, for it has no energy of its own.
float swellAt(constant FrameUniforms &frame, const device LimbRecord &limb, const device LimbFlow &flow, float along, constant LookUniforms &look) {
    if (flow.stir <= 0) return 1;
    float tip = mix(limb.lengthBefore, limb.length, progress(frame, limb.lengthTick, limb.lengthTicks));
    float held = smoothstep(0.0f, 3 * limb.scale, along - flow.exit) * smoothstep(0.0f, 3 * limb.scale, tip - along);
    Flow here = flowAt(flow, along);
    return 1 + flow.stir * held * min(here.power, flow.own * flow.fade) * crestAt(here.path, frame.beat, frame.beatPart, look);
}

/// The radii of one limb as they are drawn.
kernel void swellGirths(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]], const device LimbRecord *records [[buffer(1)]],
                        const device LimbFlow *flows [[buffer(2)]], constant LookUniforms &look [[buffer(3)]],
                        const device NodeGirth *girths [[buffer(4)]], device NodeGirth *swollen [[buffer(5)]], constant uint &index [[buffer(6)]]) {
    const device LimbRecord &limb = records[index];
    NodeGirth girth = girths[limb.firstNode + id];
    float swell = swellAt(frame, limb, flows[index], (float(id) - 1) * limb.spacing, look);
    swollen[limb.firstNode + id] = { girth.before * swell, girth.now * swell };
}

/// What is left at a place of the light of a tip that is `tip` along its limb. `reach` is how far it goes at most.
float tipLight(float tip, float along, float reach, constant LookUniforms &look) {
    return exp(-max(tip - along, 0.0f) / min(reach, look.tipShare * tip + 1e-4f));
}

/// How strongly a limb glows inside at a place along it. It follows from what the limb does: it is
/// brightest at a tip that works and where a young limb has broken through, and
/// crests of energy run through what is awake.
float livingLight(const device LimbRecord &limb, LimbLife life, float tip, float along, Flow flow, constant FrameUniforms &frame, constant LookUniforms &look) {
    float reach = look.glowReach * limb.scale;
    float awake = smoothstep(0.12f, 0.7f, life.glow);
    // Only while it grows: what rests has ends that are no tips.
    float atTip = look.tipGlow * life.growing * tipLight(tip, along, reach, look) * (0.3f + 0.7f * awake);
    float young = exp(-ticksSince(frame, limb.bornTick) * frame.timeStep / look.birthGlowTime);
    float atBase = exp(-along / min(reach, 0.3f * tip + 1e-4f)) * young * look.birthGlow;
    float crest = crestAt(flow.path, frame.beat, frame.beatPart, look) * flow.power;
    return look.glow * (0.8f * atTip * (1 + 0.5f * crest) + atBase + look.pulseGlow * crest);
}

/// Turns the weave of a limb into tissue. `age` is that of the place, in seconds.
Tissue limbTissue(Weave weave, const device LimbRecord &limb, float tip, float along, float radius, float age, Flow flow, float hue, constant FrameUniforms &frame,
                  constant LookUniforms &look) {
    LimbLife life = lifeOf(limb, frame);
    float mature = 1 - exp(-age / look.matureAge), old = look.aging * (1 - exp(-age / look.oldAge)), dying = saturate(2 * life.decay + 0.3f * (1 - smoothstep(0.0f, 0.1f, life.vigor)));
    float crest = smoothstep(-0.25f, 0.5f, weave.height), fine = exp(-radius / look.fineRadius);
    float3 outer = mix(look.pearl.rgb, look.ivory.rgb, mature);
    outer = mix(outer, mix(look.champagne.rgb, look.bronze.rgb, 0.12f), old);
    outer = mix(outer, look.champagne.rgb * 0.45f, 0.6f * dying);
    float3 strand = mix(mix(look.champagne.rgb, look.gold.rgb, 0.12f), outer, crest) * (1 + look.strandContrast * weave.tone);
    float down = saturate(-0.6f * weave.floor);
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
    // Moisture gathers between strands, stands deeper on some than on others, and is thin on what is fine or new.
    tissue.moisture = look.wetLayer * (1.22f - 0.36f * crest + 0.27f * weave.tone) * (1 - 0.30f * fine) * mix(0.7f, 1.0f, mature) * (1 + 0.25f * old);

    float inside = livingLight(limb, life, tip, along, flow, frame, look);
    // Embers smoulder deep in what is alive, each limb at its own time.
    float breath = 0.7f + 0.3f * sin(2 * M_PI_F * (frame.beatPart + fractions(limb.seed).x) + 0.7f * along / limb.scale);
    float ember = look.emberGlow * weave.ember * breath * life.vigor * (1 - dying) * mature;
    // Wounds are known only for a limb as a whole. They are seen to heal deep in its pores.
    float healing = look.glow * look.healingGlow * life.damage * life.vigor * (0.12f + weave.deep);
    float strength = inside + ember + healing;
    // Mostly between the strands, and a little through them.
    float shown = weave.inside * (1 - 0.35f * down) + (1 - weave.inside) * mix(look.glowThrough, 0.8f, fine) * (1.4f - 0.4f * crest);
    // What comes from deep below has lost the most of what tissue swallows.
    hue -= look.hueDepth * down * weave.inside;
    tissue.emission = emberColor(strength, hue, look) * shown;
    // Even where nothing glows, light that got in elsewhere comes back warm.
    float3 stray = mix(look.amber.rgb, look.gold.rgb, 0.3f * (1 - down));
    if (look.variety > 0) stray = mix(stray, livingColor(hue, look), 0.6f * look.variety);
    tissue.emission += look.innerWarmth * weave.inside * (1 - 0.6f * down) * stray;
    return tissue;
}

/// What withers from behind is dull and dark, and no light is left in it. By itself, so that all other tissue is drawn to the last bit as if there were no such thing.
Tissue whereWithered(Tissue tissue, Weave weave, float withered, constant LookUniforms &look) {
    // Fully so for some lengths behind the rim, and gradually less up to where it lives.
    float dull = smoothstep(0.0f, 0.55f, withered), light = dot(look.champagne.rgb, float3(0.25f, 0.6f, 0.15f));
    tissue.albedo = mix(tissue.albedo, mix(look.champagne.rgb, float3(light), 0.75f) * mix(0.42f, 0.3f, withered), 0.88f * dull);
    // Its pores have fallen open, and there is nothing in them.
    float empty = dull * weave.inside * (0.45f + 0.5f * weave.deep);
    tissue.albedo *= 1 - empty;
    tissue.openness *= 1 - 0.7f * empty;
    tissue.emission *= 1 - 0.97f * dull;
    tissue.sheen *= 1 - 0.8f * dull;
    tissue.moisture *= 1 - dull;
    return tissue;
}
