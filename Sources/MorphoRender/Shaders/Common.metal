#include <metal_stdlib>
using namespace metal;

// Types shared with Swift. `GPUTypes.swift` explains them, `GPUTypesTests` compares them.
// `u` is a place along a limb in units of its node spacing.

constant uint noLimb = 0xffffffff;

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
    float endScale, endLength;
    int bornTick;
    float pathDistance;
    float scale;
    uint state;
    float glow, vigor;
    float damage, porosity, decay;
    uint generation;
    float pulsePhase, pulseVelocity;
};

struct CollarColumn {
    packed_float3 top, topHandle, rimHandle, rim, topAcross, rimAcross;
    float width;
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
    float4 light, clay, background;
    float ambient, focalPixels, tolerance, minimumRadius;
    int tick;
    float tickFraction, exposure, padding;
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
    if (limb.endLength > 0) {
        float y = saturate((which.tip - x) * limb.spacing / limb.endLength);
        float full = mix(limb.endScale, 1.0f, y * y * (3 - 2 * y));
        result.slope = result.slope * full
            - result.radius * (1 - limb.endScale) * 6 * y * (1 - y) * limb.spacing / limb.endLength;
        result.radius *= full;
    }
    return result;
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
