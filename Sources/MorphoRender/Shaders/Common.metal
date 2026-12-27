#include <metal_stdlib>
using namespace metal;

// Types shared with Swift. `GPUTypes.swift` explains them, `GPUTypesTests` compares them.
// `u` is a place along a limb in units of its node spacing.

constant uint noLimb = 0xffffffff;
/// Of the nearest thing that is drawn. Depth is this over the distance.
constant float near = nearDistance;

/// `v` as a unit vector, or `otherwise` if it is nothing.
float3 unit(float3 v, float3 otherwise) {
    float size = length_squared(v);
    return size > 1e-20f ? v / sqrt(size) : otherwise;
}

/// What is no number would spread over the whole picture by way of the lens. The compiler takes for
/// granted that there is no such thing, so this looks at the bits.
float3 sound(float3 color) {
    bool3 isBad = (as_type<uint3>(color) & 0x7f800000) == 0x7f800000;
    return any(isBad) ? float3(0) : clamp(color, 0.0f, 200.0f);
}

/// Whether something in it is no number, or endless. By the bits, as in `sound`.
bool isUnsound(float3 v) { return any((as_type<uint3>(v) & 0x7f800000) == 0x7f800000); }

struct NodeShape {
    packed_float3 place;
    uint normal;
    int birthTick;
};

struct NodeGirth {
    float before, now;
};

struct LimbRoot {
    float exit, end, seat, width;
};

struct LimbLife {
    float glow, vigor, damage, porosity, decay, growing, ending, front, foot, fork, dusk;
    float4 roomA, roomB;
};

struct LimbRecord {
    uint firstNode, nodeCount, host;
    float spacing;
    float lengthBefore, length;
    int lengthTick;
    float lengthTicks;
    int girthTick;
    float girthTicks;
    int rootTick;
    float rootTicks;
    LimbRoot rootBefore, root;
    float endLength;
    int bornTick;
    float pathDistance;
    float scale;
    uint state, generation;
    int lifeTick;
    float lifeTicks;
    LimbLife lifeBefore, life;
    uint seed;
};

struct LimbFlow {
    float start, exit, ahead, power, own, reach, fade, kin, ownKin, vigor, ownVigor, stir, past, aheadBefore, settling;
};

struct CollarColumn {
    packed_float3 top, topHandle, rimHandle, rim, topAcross, rimAcross;
    float width, rimPlace;
};

struct CollarPlace {
    packed_float3 place;
    packed_float2 bearing;
    float along, radius, lift;
    packed_float2 hostBearing;
    float hostPlace, hostRadius, hostAge;
};

struct SurfacePiece {
    uint limb, kind;
    float from, to;
};
constant uint pieceTube = 0, pieceCap = 1, pieceCollar = 2;

struct PieceGrid {
    uint level, rows;
};

struct FrameUniforms {
    float4x4 clipFromEye;
    float4 eyeCell, eyeOffset;
    float4 light, rim;
    float4 right, up, forward;
    float focalPixels, tolerance, minimumRadius, focusDistance;
    int tick;
    float tickFraction, timeStep, blur;
    float2 corner;
    int beat;
    float beatPart, start;
};

/// The radius of the disk that a point at this distance becomes through the lens, in pixels; negative in
/// front of what is in focus.
float blurAt(float distance, constant FrameUniforms &frame) {
    return frame.blur * (1 - frame.focusDistance / distance);
}

/// The largest distance in pixels between the outline of what is drawn at this distance and the true
/// one: nobody sees it where the lens blurs more than that. `Culling` does the same sum.
float toleranceAt(float distance, constant FrameUniforms &frame) {
    return max(frame.tolerance, 0.1f * abs(blurAt(max(distance, near), frame)));
}

struct ShadowUniforms {
    float4x4 clipFromEye[2];
    float2 texel, uvPerUnit, size, search;
    float lamp;
};

struct LookUniforms {
    float4 pearl, ivory, champagne, gold, amber, bronze;
    float4 key, rim, ambientLow, ambientHigh, scatter;
    float4 ember, emberCore, deep, haze, bead;
    float4 shaft, thin, cast, stain;
    float4 first, second, third, fourth;
    float strandCount, strandRadius, strandGrowth, swayStrands;
    float swayLength, gather, poreCount, poreLength;
    float poreGirth, poreAge, relief, streakPixels;
    float strandContrast, gapOpenness, poreOpenness, matureAge;
    float oldAge, aging, sheen, shineWidth, wrap;
    float scatterDepth, innerWarmth, glow, glowReach;
    float glowThrough, birthGlow, birthGlowTime, healingGlow;
    float pulseGlow, crestSpacing, crestLength, emberGlow, emberShare;
    float hazeStart, hazeDensity, hazeLimit, hazeGlow, shafts;
    float exposure, bloom, bloomThreshold, vignette;
    float grain, hairLength, hairDensity, hairLight;
    float tipGlow, fineRadius, velvet, contact;
    float filmDensity, fibreDensity, filmGlow, filmPearl;
    float filmShadow, laceCell, laceWidth, laceWear;
    float scallop, ribGirth, rimGirth, rootReach;
    float rimGlow, threadLength, sprayLength, sprayGirth;
    float beadSize, beadLight, budSize, budShare;
    float iridescence, breath, wave, drape, tipShare, knotSize, curlLength, poreGroups, budPoint, swell, glimmer, undertow, leafDepth, shelter;
    float variety, hueWay, hueLineage, hueVigor, hueDepth, wet, wetLayer;
    float hueFade, hueSettled;
};

/// All that describes the organism's limbs, in reach of every shader that wants to look.
struct Limbs {
    const device LimbRecord *records;
    const device NodeShape *shapes;
    const device NodeGirth *girths;
    /// Of every page of nodes.
    const device float4 *origins;
    constant FrameUniforms &frame;
};

/// Ticks that have passed since `tick`. The counts wrap around, their difference does not, see `SceneClock`.
float ticksSince(constant FrameUniforms &frame, int tick) {
    return float(as_type<int>(as_type<uint>(frame.tick) - as_type<uint>(tick))) + frame.tickFraction;
}

/// How much of a change is over that began at `tick`.
float progress(constant FrameUniforms &frame, int tick, float ticks) {
    return ticks > 0 ? saturate(ticksSince(frame, tick) / ticks) : 1;
}

/// How a limb lives at the moment of the frame.
LimbLife lifeOf(const device LimbRecord &limb, constant FrameUniforms &frame) {
    LimbLife a = limb.lifeBefore, b = limb.life;
    float t = progress(frame, limb.lifeTick, limb.lifeTicks);
    return { mix(a.glow, b.glow, t), mix(a.vigor, b.vigor, t), mix(a.damage, b.damage, t), mix(a.porosity, b.porosity, t),
             mix(a.decay, b.decay, t), mix(a.growing, b.growing, t), mix(a.ending, b.ending, t), mix(a.front, b.front, t), mix(a.foot, b.foot, t), mix(a.fork, b.fork, t), mix(a.dusk, b.dusk, t), mix(a.roomA, b.roomA, t), mix(a.roomB, b.roomB, t) };
}

/// How far the tissue has withered at a place, from 0 to 1. `front` is `LimbLife.front`.
float witheredAt(float front, float along) { return 1 - smoothstep(0.0f, witheringReach, along - front); }

/// How dark it is at a place on a limb, from 0 to 1: where the body begins once its older part is left out, see `Departed`. A limb that has been in the
/// picture all the while until it is forgotten goes dark at the very last.
float darkAt(const device LimbRecord &limb, constant FrameUniforms &frame, float along) {
    float night = 1 - smoothstep(0.0f, duskReach, limb.pathDistance + along - frame.start);
    return max(night, smoothstep(0.92f, 1.0f, lifeOf(limb, frame).dusk));
}

/// A limb at the moment of the frame.
struct Limb {
    const device LimbRecord &record;
    /// Where it ends.
    float tip;
    float girthProgress;
};

Limb limbAt(Limbs limbs, uint index) {
    const device LimbRecord &record = limbs.records[index];
    float tip = mix(record.lengthBefore, record.length, progress(limbs.frame, record.lengthTick, record.lengthTicks));
    return { record, tip / record.spacing, progress(limbs.frame, record.girthTick, record.girthTicks) };
}

float3 placeOfSlot(Limbs limbs, uint slot) {
    // Both origins lie on a grid that floats represent exactly, so nothing is lost here, and
    // the rest is small where it matters.
    float3 cell = limbs.origins[slot / nodesPerPage].xyz - limbs.frame.eyeCell.xyz;
    return cell + (float3(limbs.shapes[slot].place) - limbs.frame.eyeOffset.xyz);
}

float3 unpackNormal(uint packed) {
    float2 e = unpack_snorm2x16_to_float(packed);
    float3 n = float3(e, 1 - abs(e.x) - abs(e.y));
    float t = max(-n.z, 0.0f);
    n.xy += select(float2(t), float2(-t), n.xy >= 0);
    return normalize(n);
}

/// A place on the centreline: a Catmull-Rom spline through the nodes. Derivatives are by `u`.
struct Station {
    float3 place, first, second;
    float radius, slope;
    /// The radius if it did not run out into a sheet.
    float whole;
};

Station station(Limbs limbs, Limb which, float u) {
    const device LimbRecord &limb = which.record;
    float x = max(u, 0.0f);
    uint cell = min(uint(x), limb.nodeCount - 1);
    float t = x - float(cell);
    uint slot = limb.firstNode + cell;
    float4 p[4];
    for (uint i = 0; i < 4; i++) {
        NodeGirth girth = limbs.girths[slot + i];
        p[i] = float4(placeOfSlot(limbs, slot + i), mix(girth.before, girth.now, which.girthProgress));
    }
    float4 a = 0.5f * (p[2] - p[0]);
    float4 b = p[0] - 2.5f * p[1] + 2 * p[2] - 0.5f * p[3];
    float4 c = 0.5f * (p[3] - p[0]) + 1.5f * (p[1] - p[2]);
    float4 value = p[1] + t * (a + t * (b + t * c));
    float4 first = a + t * (2 * b + 3 * t * c);

    Station result;
    result.place = value.xyz;
    result.first = first.xyz;
    result.second = 2 * b.xyz + 6 * t * c.xyz;
    result.radius = max(value.w, 0.0f);
    result.slope = value.w > 0 ? first.w : 0;
    result.whole = result.radius;
    if (limb.endLength > 0) {
        float y = saturate((which.tip - x) * limb.spacing / limb.endLength);
        float ending = mix(limb.lifeBefore.ending, limb.life.ending, progress(limbs.frame, limb.lifeTick, limb.lifeTicks));
        float full = 1 - ending * (1 - y * y * (3 - 2 * y));
        result.slope = result.slope * full - result.radius * ending * 6 * y * (1 - y) * limb.spacing / limb.endLength;
        result.radius *= full;
    }
    return result;
}

/// The girth of a limb at rest as a share of that which it is drawn with. All that is drawn on its skin goes by the girth at rest: if it went by the
/// other, it would change with every breath, and with how near the eye is. `rest` holds the girths that breathing has not touched.
float shareAtRest(Limbs limbs, const device NodeGirth *rest, Limb which, float u) {
    float x = max(u, 0.0f);
    uint cell = min(uint(x), which.record.nodeCount - 1);
    float t = x - float(cell);
    // The weights of the four nodes in the spline of `station`.
    float4 w = 0.5f * float4(t * (-1 + t * (2 - t)), 2 + t * t * (3 * t - 5), t * (1 + t * (4 - 3 * t)), t * t * (t - 1)), drawn, still;
    for (uint i = 0; i < 4; i++) {
        uint slot = which.record.firstNode + cell + i;
        drawn[i] = mix(limbs.girths[slot].before, limbs.girths[slot].now, which.girthProgress);
        still[i] = mix(rest[slot].before, rest[slot].now, which.girthProgress);
    }
    float now = dot(w, drawn);
    return now > 0 ? saturate(dot(w, still) / now) : 1;
}

/// The normal that angles about a limb are measured from.
float3 bearing(Limbs limbs, Limb which, float u, float3 tangent) {
    const device LimbRecord &limb = which.record;
    float x = max(u, 0.0f);
    uint cell = min(uint(x), limb.nodeCount - 1);
    uint slot = limb.firstNode + 1 + cell;
    float3 normal = mix(unpackNormal(limbs.shapes[slot].normal), unpackNormal(limbs.shapes[slot + 1].normal),
                        x - float(cell));
    return normalize(normal - dot(normal, tangent) * tangent);
}

/// Seconds since the tip passed the place `u`.
float ageAt(Limbs limbs, Limb which, float u) {
    float x = clamp(u, 0.0f, float(which.record.nodeCount - 1));
    uint cell = uint(x), slot = which.record.firstNode + 1 + cell;
    float2 ages = float2(ticksSince(limbs.frame, limbs.shapes[slot].birthTick), ticksSince(limbs.frame, limbs.shapes[slot + 1].birthTick));
    return max(mix(ages.x, ages.y, x - float(cell)), 0.0f) * limbs.frame.timeStep;
}

// MARK: The skin of a limb

/// The derivative of a place on the skin by `u`, for the direction `out` from the centreline.
float3 alongSkin(Station here, float3 out, float radius) {
    float speed = length_squared(here.first);
    float bend = max(speed - radius * dot(out, here.second), 0.3f * speed);
    return here.first * (bend / speed) + here.slope * out;
}

float3 skinNormal(Station here, float3 out, float radius) {
    float speed = length_squared(here.first);
    float bend = max(speed - radius * dot(out, here.second), 0.3f * speed);
    return normalize(out - here.slope / bend * here.first);
}

/// The sphere that rounds off the end of a limb and continues the slope of its skin.
struct Dome {
    float3 center, axis;
    float radius;
    /// Between the axis's normal plane and the skin where the two meet.
    float slope;
};

Dome domeAt(Station end, float radius, bool looksBack) {
    float speed = length(end.first), side = looksBack ? -1 : 1;
    Dome dome;
    dome.axis = end.first * (side / speed);
    dome.slope = atan(clamp(-side * end.slope / speed, 0.0f, 2.0f));
    dome.center = end.place - radius * tan(dome.slope) * dome.axis;
    dome.radius = radius / cos(dome.slope);
    return dome;
}
