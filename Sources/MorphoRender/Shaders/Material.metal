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
    /// Light so spread out beneath the skin that haze hides it as soon as what the skin throws back. A limb far off goes into the dark with it, and
    /// what shines in the open is left.
    float3 stray;
};

Tissue mix(Tissue a, Tissue b, float t) {
    return { mix(a.albedo, b.albedo, t), mix(a.emission, b.emission, t), mix(a.openness, b.openness, t),
             mix(a.translucency, b.translucency, t), mix(a.sheen, b.sheen, t), mix(a.freshness, b.freshness, t), mix(a.moisture, b.moisture, t), mix(a.stray, b.stray, t) };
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

/// The air between the eye and a place.
struct Air {
    /// What it looks like by itself in that direction.
    float3 color;
    /// How much it hides of what is lit there, and how much of what shines there.
    float veil, dimming;
};

/// Distances count by that of the focus. Light that the body makes itself comes much farther than that which it throws back: a lamp is still
/// seen where nothing is that it shines on.
Air airTo(float3 place, constant FrameUniforms &frame, constant LookUniforms &look) {
    float beyond = dot(place, frame.forward.xyz) / frame.focusDistance - look.hazeStart;
    if (beyond <= 0) return { float3(0), 0, 0 };
    return { airColor(normalize(place), look), look.hazeLimit * (1 - exp(-look.hazeDensity * beyond)), look.hazeLimit * (1 - exp(-look.hazeDensity * look.hazeGlow * beyond)) };
}

/// The same where it is dark by so much: then what is behind everything is seen in its stead.
Air darkened(Air air, float dark, float3 place, constant LookUniforms &look) {
    if (dark <= 0) return air;
    float3 behind = airColor(normalize(place), look);
    return { behind, mix(air.veil, 1.0f, dark), mix(air.dimming, 1.0f, dark) };
}

/// Tissue as it looks from the eye, through the air in between: `color` is light that it throws back, and `own` that which it makes itself,
/// or which shines through it from behind. That grows weaker on the way and keeps its hue: distance counts by the focus, and what lies far off
/// must not change colour because the eye looks at something else.
float3 throughAir(float3 color, float3 own, Air air) { return mix(color, air.color, air.veil) + own * (1 - air.dimming); }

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

/// The share of the light from all around that is left deep in the shadow of the key light. Known is only how far a place lies behind what the lamp
/// meets first, here from 1 to 9 units of the world: that can be a limb far above, or the lit side of the same limb if it is a stout one, whose
/// far side is darkened so as well. What touches the place or nearly so is known better by `ambient`.
float underRoof(KeyLight key, constant LookUniforms &look) {
    return key.depth < 1e5f ? 1 - look.shelter * (1 - key.share) * smoothstep(1.0f, 9.0f, key.depth) : 1;
}

/// Tissue in the light of the scene. `normal` includes the relief and `smooth` does not; `ambient`
/// is the share of the surroundings that neighbouring limbs leave open. Its own light is not in this.
float3 lightTissue(Tissue tissue, float3 place, float3 normal, float3 smooth, KeyLight key, float ambient,
                   constant FrameUniforms &frame, constant LookUniforms &look) {
    float3 view = -normalize(place), light = frame.light.xyz;
    // Soft tissue has no sharp line between light and shade.
    float facing = saturate((dot(normal, light) + look.wrap) / (1 + look.wrap));
    float broad = saturate((dot(smooth, light) + look.wrap) / (1 + look.wrap));
    float direct = mix(facing, broad, 0.25f) * key.share * mix(1.0f, tissue.openness, 0.6f);

    ambient *= underRoof(key, look);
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
    return color + tissue.stray;
}

/// Light that thin tissue throws back. In full light it never does all of it: the more there is, the more goes in, and that comes out again
/// warmer. So a bright fold keeps its form and its colour instead of burning out to white.
float3 mellowed(float3 color, constant LookUniforms &look) {
    float bright = max3(color.r, color.g, color.b), over = bright - 0.6f;
    if (over <= 0) return color;
    float share = (0.6f + over / (1 + 1.8f * over)) / bright;
    float3 warm = look.champagne.rgb / max(max3(look.champagne.r, look.champagne.g, look.champagne.b), 1e-3f);
    return color * share * mix(warm, float3(1), share);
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
    /// How far it has come: the way through the body, all along the skin that is seen. It counts from the scene's origin, see `SceneOrigin`.
    float path;
    /// How much of it there is, from 0 to 1.
    float power;
    /// `crestAt` there, and the light that wells up with a breath, see `wavesOn`.
    float crest, undertow;
};

/// How far crests have come at a place of a limb: by the way they go now, or by that which they went before it changed its host.
float wayBy(float ahead, LimbFlow limb, float along) { return limb.start + along - exp(-max(along - limb.exit, 0.0f) / (limb.settling + 1e-3f)) * ahead; }
float wayNow(LimbFlow limb, float along) { return wayBy(limb.ahead, limb, along); }
float wayBefore(LimbFlow limb, float along) { return wayBy(limb.aheadBefore, limb, along); }

/// Path and power go over from host to limb without a leap where the one comes out of the other. So
/// a limb begins with what its host has there, and comes into its own over its first stretch. See
/// `EnergyFlow.swift`, where this is done as well.
Flow flowAt(LimbFlow limb, float along) {
    float since = max(along - limb.exit, 0.0f), path = wayNow(limb, along);
    if (limb.past > 0) path = mix(path, wayBefore(limb, along), limb.past);
    return { path, mix(limb.own, limb.power, exp(-since / limb.reach)) * limb.fade, 0, 0 };
}

/// Where a place stands between the first and the last of the colours of living light, from 0 to 1. It follows from how far the light has come through the
/// body, `path`, from the family of the limb, since each takes after its host, and from how well the limb is. A limb begins with what its host has
/// there, and goes over into its own as with the power.
float hueAt(LimbFlow limb, float along, float path, constant LookUniforms &look) {
    if (look.variety <= 0) return 0;
    float share = exp(-max(along - limb.exit, 0.0f) / limb.reach);
    // From the first colour to the last, and from there on back and forth in a slow wave: however far light has come, its colour goes on changing.
    float course = 1 - look.hueFade * exp(-max(path, 0.0f) / look.hueWay) - 0.45f * (1 - cos(max(path - look.hueSettled, 0.0f) / look.hueWay));
    return course + look.hueLineage * mix(limb.ownKin, limb.kin, share) + look.hueVigor * (mix(limb.ownVigor, limb.vigor, share) - 0.5f);
}

/// How many crests have passed a place since the beat began, less how many have yet to get there.
float crestPhase(float path, float beatPart, constant LookUniforms &look) {
    // They hasten in some stretches of the body and linger in others. The slopes of these waves add up to
    // less than 0.5, so that crests never turn, however far apart they are.
    float way = path + 4.2f * sin(0.057f * path) + 1.68f * sin(0.131f * path + 2);
    return beatPart - way / look.crestSpacing;
}

/// `crestAt` where a crest is `part` of the way to the next one past, and `chance` is its own.
float crestOf(float part, float chance, constant LookUniforms &look) {
    float behind = part * look.crestSpacing, strength = 0.12f + 0.88f * chance * chance * chance;
    // A soft head, and a tail that dies away before the next one comes.
    return strength * 1.4f * smoothstep(0.0f, 0.8f * look.crestLength, behind) * exp(-behind / look.crestLength) * smoothstep(0.0f, 0.2f, 1 - part);
}

/// A crest of energy, where one passes. They set out from the root one after another, most of them
/// faint, and all limbs see the same ones, each when it gets there.
/// `beat` and `beatPart` are those of `FrameUniforms`.
float crestAt(float path, int beat, float beatPart, constant LookUniforms &look) {
    float phase = crestPhase(path, beatPart, look), whole = floor(phase);
    return crestOf(phase - whole, fractions(scatter(uint(beat) + uint(int(whole)), 31)).x, look);
}

/// Tissue takes in what a crest brings, and lets it go again: it swells for two fifths of the way to the next crest, and sinks back over the
/// rest. So all of it breathes, each place in its own time, one breath for a crest and deeper for a strong one: 0 to 1.
float breathAt(float path, int beat, float beatPart, constant LookUniforms &look) {
    float phase = crestPhase(path, beatPart, look), whole = floor(phase), part = phase - whole;
    float deep = 0.5f + 0.5f * fractions(scatter(uint(beat) + uint(int(whole)), 31)).x;
    float turn = sin(M_PI_F * (part < 0.4f ? 1.25f * part : 0.5f + (part - 0.4f) / 1.2f));
    return deep * turn * turn;
}

/// The light that wells up beneath the skin as a breath begins, wide and soft: a slow wave that goes the way of the crests. 0 to 1.
float undertowOf(float part, float chance) {
    return (0.4f + 0.6f * chance) * smoothstep(0.0f, 0.36f, part) * (1 - smoothstep(0.36f, 1.0f, part));
}

/// What a place of a limb has of one of these waves, by both ways while its way changes.
#define onBothWays(wave, limb, along, further) \
    ((limb).past > 0 ? mix(wave(wayNow(limb, along) + (further), frame.beat, frame.beatPart, look), wave(wayBefore(limb, along) + (further), frame.beat, frame.beatPart, look), (limb).past) \
                     : wave(wayNow(limb, along) + (further), frame.beat, frame.beatPart, look))

/// `crestOf` and `undertowOf` in one: both go by the same crest, and every pixel of skin asks for both.
float2 lightAt(float path, int beat, float beatPart, constant LookUniforms &look) {
    float phase = crestPhase(path, beatPart, look), whole = floor(phase), part = phase - whole;
    float chance = fractions(scatter(uint(beat) + uint(int(whole)), 31)).x;
    return { crestOf(part, chance, look), undertowOf(part, chance) };
}

/// `flow` with the light that passes there.
Flow wavesOn(Flow flow, LimbFlow limb, float along, constant FrameUniforms &frame, constant LookUniforms &look) {
    float2 light = onBothWays(lightAt, limb, along, 0);
    flow.crest = light.x;
    flow.undertow = light.y;
    return flow;
}

/// How much stouter a limb is as it breathes, 1 at rest. It holds still where it leaves its host and at its end, and
/// all along if it is dormant, for it has no energy of its own.
float swellAt(constant FrameUniforms &frame, const device LimbRecord &limb, const device LimbFlow &flow, float along, constant LookUniforms &look) {
    if (flow.stir <= 0) return 1;
    float tip = mix(limb.lengthBefore, limb.length, progress(frame, limb.lengthTick, limb.lengthTicks));
    float held = smoothstep(0.0f, 3 * limb.scale, along - flow.exit) * smoothstep(0.0f, 3 * limb.scale, tip - along);
    // What is dead does not breathe: not as far ahead of the front of withering as an end may be broken off, see `EndRoom.deepest`.
    float front = lifeOf(limb, frame).front;
    if (front > -witheringReach) held *= smoothstep(0.6f * witheringReach, witheringReach, along - front);
    Flow here = flowAt(flow, along);
    return 1 + flow.stir * held * min(here.power, flow.own * flow.fade) * onBothWays(breathAt, flow, along, 0);
}

/// By how much a radius really swells where an eye is `gap` away from the skin at rest: never by more than a quarter of that, so that a limb
/// that breathes does not close over an eye that has come very near.
float roomFor(float more, float gap) {
    float most = 0.25f * max(gap, 0.0f);
    if (more <= 0 || most <= 0) return 0;
    float share = more / most, square = share * share;
    return more / sqrt(sqrt(1 + square * square));
}

/// The radii of one limb as they are drawn.
kernel void swellGirths(uint id [[thread_position_in_grid]], constant FrameUniforms &frame [[buffer(0)]], const device LimbRecord *records [[buffer(1)]],
                        const device LimbFlow *flows [[buffer(2)]], constant LookUniforms &look [[buffer(3)]],
                        const device NodeGirth *girths [[buffer(4)]], device NodeGirth *swollen [[buffer(5)]], constant uint &index [[buffer(6)]],
                        const device NodeShape *shapes [[buffer(7)]], const device float4 *origins [[buffer(8)]]) {
    const device LimbRecord &limb = records[index];
    NodeGirth girth = girths[limb.firstNode + id];
    float swell = swellAt(frame, limb, flows[index], (float(id) - 1) * limb.spacing, look), stout = max(girth.before, girth.now);
    if (stout > 0 && swell > 1) {
        float away = length(placeOfSlot({ records, shapes, girths, origins, frame }, limb.firstNode + id));
        swell = 1 + roomFor((swell - 1) * stout, away - stout) / stout;
    }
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
    float crest = flow.crest * flow.power;
    return look.glow * (0.8f * atTip * (1 + 0.5f * crest) + atBase + look.pulseGlow * crest);
}

/// Turns the weave of a limb into tissue. `age` is that of the place, in seconds.
Tissue limbTissue(Weave weave, const device LimbRecord &limb, float tip, float along, float radius, float age, Flow flow, float hue, constant FrameUniforms &frame,
                  constant LookUniforms &look) {
    LimbLife life = lifeOf(limb, frame);
    float mature = 1 - exp(-age / look.matureAge), old = look.aging * (1 - exp(-age / look.oldAge)), dying = saturate(2 * life.decay + 0.3f * (1 - smoothstep(0.0f, 0.1f, life.vigor)));
    float crest = smoothstep(-0.25f, 0.5f, weave.height + weave.lift), fine = exp(-radius / look.fineRadius);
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
    // The wave beneath the skin shines through strands and gaps alike, most where tissue is thin.
    float below = look.undertow * flow.undertow * flow.power * (1 - dying);
    float3 faint = faintEmber(hue, look);
    tissue.stray = below * faint * (0.09f + 0.12f * (1 - crest) + 0.95f * weave.inside * (1 - 0.4f * down) + 0.9f * weave.glint);
    // Even where nothing glows, light that got in elsewhere comes back warm.
    float3 stray = mix(look.amber.rgb, look.gold.rgb, 0.3f * (1 - down));
    if (look.variety > 0) stray = mix(stray, livingColor(hue, look), 0.6f * look.variety);
    tissue.stray += look.innerWarmth * weave.inside * (1 - 0.6f * down) * stray;
    // From close by one sees the light itself between the finest fibres.
    if (weave.glint > 0) tissue.emission += weave.glint * (look.glimmer * (0.4f + 0.6f * life.vigor) * (1 - dying) * faint + 0.35f * emberColor(inside, hue, look));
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
    // Nor any that is spread out beneath the skin.
    tissue.stray *= 1 - dull;
    tissue.sheen *= 1 - 0.8f * dull;
    tissue.moisture *= 1 - dull;
    return tissue;
}
