// Draws limbs. A piece of surface is a grid of vertices that the vertex shader bends into a
// stretch of tube, a rounded end, or a collar.

SurfacePoint tubePoint(Limbs limbs, Limb limb, float u, uint column, uint level) {
    RingCorner corner = ringCorner(limbs, limb, u, column, level);
    SurfacePoint point = {};
    point.place = corner.here.place + corner.radius * corner.out;
    point.normal = skinNormal(corner.here, corner.out, corner.radius);
    point.forth = normalize(corner.here.first);
    point.coverage = corner.coverage;
    point.skin = { float2(cos(corner.angle), sin(corner.angle)), max(u, 0.0f) * limb.record.spacing, corner.radius };
    point.age = ageAt(limbs, limb, u);
    return point;
}

SurfacePoint capPoint(Limbs limbs, Limb limb, SurfacePiece piece, uint row, uint column, PieceGrid grid) {
    bool looksBack = piece.to < piece.from;
    if (looksBack) column = ((1u << grid.level) - column) % (1u << grid.level);
    SurfacePoint point = tubePoint(limbs, limb, piece.from, column, grid.level);
    if (row == 0) return point;
    RingCorner corner = ringCorner(limbs, limb, piece.from, column, grid.level);
    Dome dome = domeAt(corner.here, corner.radius, looksBack);
    float angle = mix(dome.slope, M_PI_2_F, float(row) / float(grid.rows));
    point.normal = cos(angle) * corner.out + sin(angle) * dome.axis;
    point.place = dome.center + dome.radius * point.normal;
    point.forth = (looksBack ? -1 : 1) * (cos(angle) * dome.axis - sin(angle) * corner.out);
    // Not quite 0 at the end, where all strands meet.
    point.skin.radius = max(dome.radius * cos(angle), 0.05f * corner.radius);
    point.skin.along += (looksBack ? -1 : 1) * dome.radius * (angle - dome.slope);
    return point;
}

/// `surfacePoint` without its skin put to rest.
SurfacePoint drawnPoint(Limbs limbs, SurfacePiece piece, Collar collar, uint row, uint column,
                          PieceGrid grid) {
    Limb limb = limbAt(limbs, piece.limb);
    float along = float(row) / float(grid.rows);
    if (piece.kind == pieceCap) return capPoint(limbs, limb, piece, row, column, grid);
    if (piece.kind == pieceCollar && row < grid.rows) return collarPoint(limbs, limb, piece.to, collar, row, column, grid);
    // Neither end is a computed place, which must be the same for both neighbours.
    return tubePoint(limbs, limb, row == grid.rows ? piece.to : mix(piece.from, piece.to, along), column, grid.level);
}

/// The vertex of a piece in row `row`, from its lower end up. `collar` is for collars only, and `rest` as for `shareAtRest`: the place is that on the
/// limb as it is drawn, and the girths in `skin` and `hostSkin`, by which patterns go, are those at rest.
SurfacePoint surfacePoint(Limbs limbs, const device NodeGirth *rest, SurfacePiece piece, Collar collar, uint row, uint column, PieceGrid grid) {
    SurfacePoint point = drawnPoint(limbs, piece, collar, row, column, grid);
    Limb limb = limbAt(limbs, piece.limb);
    // For collars that is done already, see `collarSkins`.
    if (piece.kind != pieceCollar || row == grid.rows) point.skin.radius *= shareAtRest(limbs, rest, limb, point.skin.along / limb.record.spacing);
    if (point.hostShare > 0 && limb.record.host != noLimb) {
        Limb host = limbAt(limbs, limb.record.host);
        point.hostSkin.radius *= shareAtRest(limbs, rest, host, point.hostSkin.along / host.record.spacing);
    }
    return point;
}

struct SurfaceVertex {
    float4 position [[position, invariant]];
    /// Relative to the eye.
    float3 place;
    float3 normal, forth;
    float coverage, age;
    /// `SkinPlace`: bearing, along, radius at rest.
    float4 skin, hostSkin;
    float hostAge, hostShare;
    /// `swellAt` of the limb and of the host.
    float2 swell;
    /// `Flow` of the limb and of the host, and `hueAt`.
    float3 flow, hostFlow;
    uint limb [[flat]];
};

vertex SurfaceVertex surfaceVertex(uint vertexIndex [[vertex_id]], uint instance [[instance_id]],
                                   constant FrameUniforms &frame [[buffer(0)]],
                                   const device LimbRecord *records [[buffer(1)]],
                                   const device NodeShape *shapes [[buffer(2)]],
                                   const device NodeGirth *girths [[buffer(3)]],
                                   const device float4 *origins [[buffer(4)]],
                                   const device SurfacePiece *pieces [[buffer(5)]],
                                   constant PieceGrid &grid [[buffer(6)]],
                                   const device CollarColumn *columns [[buffer(7)]],
                                   const device CollarPlace *places [[buffer(8)]],
                                   const device LimbFlow *flows [[buffer(9)]], constant LookUniforms &look [[buffer(10)]],
                                   const device NodeGirth *rest [[buffer(12)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    SurfacePiece piece = pieces[instance];
    Collar collar = { columns + (instance << grid.level), places + ((instance * grid.rows) << grid.level) };
    SurfacePoint point = surfacePoint(limbs, rest, piece, collar, vertexIndex >> grid.level,
                                      vertexIndex & ((1u << grid.level) - 1), grid);
    SurfaceVertex out;
    out.position = frame.clipFromEye * float4(point.place, 1);
    out.normal = point.normal;
    out.forth = point.forth;
    out.place = point.place;
    out.coverage = point.coverage;
    out.age = point.age;
    out.skin = float4(point.skin.bearing, point.skin.along, point.skin.radius);
    out.hostSkin = float4(point.hostSkin.bearing, point.hostSkin.along, point.hostSkin.radius);
    out.hostAge = point.hostAge;
    out.hostShare = point.hostShare;
    out.limb = piece.limb;
    out.swell = swellAt(frame, records[piece.limb], flows[piece.limb], point.skin.along, look);
    Flow flow = flowAt(flows[piece.limb], point.skin.along);
    out.flow = float3(flow.path, flow.power, hueAt(flows[piece.limb], point.skin.along, flow.path, look));
    if (point.hostShare > 0 && records[piece.limb].host != noLimb) {
        uint host = records[piece.limb].host;
        out.swell.y = swellAt(frame, records[host], flows[host], point.hostSkin.along, look);
        flow = flowAt(flows[host], point.hostSkin.along);
        out.hostFlow = float3(flow.path, flow.power, hueAt(flows[host], point.hostSkin.along, flow.path, look));
    } else {
        // So that nothing leaps where this begins.
        out.hostFlow = out.flow;
    }
    return out;
}

/// For passes that draw only depth. Its positions are to the bit those of `surfaceVertex`.
struct DepthVertex {
    float4 position [[position, invariant]];
    float coverage;
};

vertex DepthVertex depthVertex(uint vertexIndex [[vertex_id]], uint instance [[instance_id]],
                               constant FrameUniforms &frame [[buffer(0)]],
                               const device LimbRecord *records [[buffer(1)]],
                               const device NodeShape *shapes [[buffer(2)]],
                               const device NodeGirth *girths [[buffer(3)]],
                               const device float4 *origins [[buffer(4)]],
                               const device SurfacePiece *pieces [[buffer(5)]],
                               constant PieceGrid &grid [[buffer(6)]],
                               const device CollarColumn *columns [[buffer(7)]],
                               const device CollarPlace *places [[buffer(8)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    Collar collar = { columns + (instance << grid.level), places + ((instance * grid.rows) << grid.level) };
    SurfacePoint point = drawnPoint(limbs, pieces[instance], collar, vertexIndex >> grid.level,
                                      vertexIndex & ((1u << grid.level) - 1), grid);
    return { frame.clipFromEye * float4(point.place, 1), point.coverage };
}

/// Limbs finer than a pixel cover only some of its samples: always the same ones, so that both
/// passes agree.
uint samplesCovered(float coverage, float2 pixel) {
    uint count = uint(saturate(coverage) * 4 + 0.99f * pixelFraction(pixel));
    return count >= 4 ? 0xf : (1u << count) - 1;
}

struct FineMask {
    uint samples [[sample_mask]];
};

fragment FineMask fineDepthFragment(DepthVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]]) {
    return { samplesCovered(in.coverage, in.position.xy + frame.corner) };
}

/// What `surfaceFragment` can do without.
constant bool hasShadows [[function_constant(0)]];
constant bool hasOcclusion [[function_constant(1)]];
constant int shadowTaps [[function_constant(2)]];

/// The share of light from all around that other limbs leave, and in y and z which way normals bend
/// where one touches, from the picture of half the size. Of its four nearest values only those count
/// that belong to the same surface.
float3 occlusionAt(float2 pixel, float distance, texture2d<float> occlusion) {
    float2 spot = 0.5f * pixel - 0.5f, cell = floor(spot), t = spot - cell;
    float4 sum = 0;
    float total = 1e-4f;
    uint2 last = uint2(occlusion.get_width(), occlusion.get_height()) - 1;
    for (int i = 0; i < 4; i++) {
        float2 corner = float2(i & 1, i >> 1);
        float4 value = occlusion.read(min(uint2(max(cell + corner, 0.0f)), last));
        float2 share = mix(1 - t, t, corner);
        float weight = (share.x * share.y + 0.02f) * exp2(-60 * abs(value.y / distance - 1));
        sum += weight * float4(value.xzw, length(value.zw));
        total += weight;
    }
    return total > 2e-4f ? float3(sum.x, sum.yz * (sum.w / max(length(sum.yz), 1e-6f))) / total : float3(1, 0, 0);
}

/// Where a limb ends, as an arc length.
float tipOf(const device LimbRecord &limb, constant FrameUniforms &frame) {
    return mix(limb.lengthBefore, limb.length, progress(frame, limb.lengthTick, limb.lengthTicks));
}

/// The direction on a surface in which a value grows fastest, by how it and the place change from
/// pixel to pixel; `otherwise` if it does not.
float3 gradientOf(float byX, float byY, float3 dx, float3 dy, float3 normal, float3 otherwise) {
    float3 gradient = byX * cross(dy, normal) + byY * cross(normal, dx);
    // The sign of the triangle: how the picture lies on the surface.
    gradient *= dot(cross(dx, dy), normal) < 0 ? -1 : 1;
    gradient -= dot(gradient, normal) * normal;
    float size = length_squared(gradient);
    return size > 1e-30f ? gradient / sqrt(size) : otherwise;
}

/// How wide the pores of a limb stand open: the stouter and the older the wider.
float poreAperture(const device LimbRecord &limb, float radius, float age, constant FrameUniforms &frame, constant LookUniforms &look) {
    LimbLife life = lifeOf(limb, frame);
    float stout = smoothstep(0.0f, 1.0f, 0.5f + 0.25f * log2(max(radius, 1e-6f) / look.poreGirth));
    float old = 1 - exp(-age / look.poreAge);
    return saturate(stout * old * (0.55f + 0.6f * life.porosity) + 0.25f * life.damage * stout);
}

/// Pores open as a limb swells, by more than that does.
float opened(float swell) { return 1 + 6 * (swell - 1); }

fragment float4 surfaceFragment(SurfaceVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]],
                                const device LimbRecord *records [[buffer(1)]],
                                constant LookUniforms &look [[buffer(2)]],
                                constant ShadowUniforms &shadows [[buffer(3)]], const device LimbFlow *flows [[buffer(5)]],
                                depth2d<float> fineShadow [[texture(0)]], depth2d<float> wideShadow [[texture(1)]],
                                texture2d<float> occlusion [[texture(2)]]) {
    float3 view = -normalize(in.place), smooth = unit(in.normal, view);
    float3 forth = unit(in.forth - dot(in.forth, smooth) * smooth, unit(cross(smooth, frame.up.xyz), frame.right.xyz)), across = cross(forth, smooth);
    SkinPlace skin = { in.skin.xy, in.skin.z, in.skin.w };
    SkinPlace hostSkin = { in.hostSkin.xy, in.hostSkin.z, in.hostSkin.w };
    float blur = blurAt(dot(in.place, frame.forward.xyz), frame);
    SkinReach reach = skinReach(skin, blur), hostReach = skinReach(hostSkin, blur);

    const device LimbRecord &limb = records[in.limb];
    float outward = max(dot(view, smooth), 0.3f);
    Tissue tissue;
    float3 rise = 0;
    Weave own, other;
    if (in.hostShare < 1) {
        own = weave(skin, reach, float2(dot(view, across), dot(view, forth)) / outward, poreAperture(limb, skin.radius, in.age, frame, look) * opened(in.swell.x), limb.seed, look);
        tissue = limbTissue(own, limb, tipOf(limb, frame), skin.along, skin.radius, in.age, wavesOn({ in.flow.x, in.flow.y, 0, 0 }, flows[in.limb], skin.along, frame, look), in.flow.z, frame, look);
        rise = own.slope * across + own.climb * forth;
    }
    if (in.hostShare > 0 && limb.host != noLimb) {
        const device LimbRecord &host = records[limb.host];
        // Directions on the host: the way in which its pattern advances from pixel to pixel.
        float3 dx = dfdx(in.place), dy = dfdy(in.place);
        float ax = dfdx(hostSkin.along), ay = dfdy(hostSkin.along);
        float3 hostForth = gradientOf(ax, ay, dx, dy, smooth, forth), hostAcross = cross(hostForth, smooth);
        other = weave(hostSkin, hostReach, float2(dot(view, hostAcross), dot(view, hostForth)) / outward,
                      poreAperture(host, hostSkin.radius, in.hostAge, frame, look) * opened(in.swell.y), host.seed, look);
        Tissue below = limbTissue(other, host, tipOf(host, frame), hostSkin.along, hostSkin.radius, in.hostAge, wavesOn({ in.hostFlow.x, in.hostFlow.y, 0, 0 }, flows[limb.host], hostSkin.along, frame, look), in.hostFlow.z, frame, look);
        float3 hostRise = other.slope * hostAcross + other.climb * hostForth;
        if (in.hostShare < 1) {
            // Strand by strand: the higher one is seen.
            float share = 3.2f * (in.hostShare - 0.5f) + other.height - own.height;
            share = smoothstep(-0.12f, 0.12f, share);
            // Their light and colour go over evenly meanwhile, or strands of the one would stand out on the other like teeth.
            float even = smoothstep(0.0f, 1.0f, in.hostShare);
            float3 emission = mix(tissue.emission, below.emission, even), stray = mix(tissue.stray, below.stray, even), albedo = mix(tissue.albedo, below.albedo, even);
            tissue = mix(tissue, below, share);
            tissue.emission = mix(tissue.emission, emission, 0.8f);
            tissue.stray = mix(tissue.stray, stray, 0.8f);
            tissue.albedo = mix(tissue.albedo, albedo, 0.5f);
            rise = mix(rise, hostRise, share);
        } else {
            tissue = below;
            rise = hostRise;
        }
    }
    float2 pixel = in.position.xy + frame.corner;
    float ambient = 1, touch = 0;
    if (hasOcclusion) {
        float3 found = occlusionAt(pixel, dot(in.place, frame.forward.xyz), occlusion);
        ambient = found.x;
        // Where two limbs touch their normals meet half way, as if skin had grown over the line.
        float3 bend = look.contact * (found.y * frame.right.xyz - found.z * frame.up.xyz);
        smooth = normalize(smooth + bend - dot(bend, smooth) * smooth);
        touch = saturate(look.contact * length(found.yz));
    }
    float3 normal = normalize(smooth - look.relief * rise);

    KeyLight key = { 1, 1e6f };
    if (hasShadows) key = keyLight(in.place, smooth, pixel, frame, shadows, fineShadow, wideShadow, shadowTaps);
    // And it is dark and closed there, whatever glows on either side.
    ambient *= 1 - 0.8f * touch;
    key.share *= 1 - 0.6f * touch;
    tissue.emission *= 1 - 0.7f * touch;
    tissue.stray *= 1 - 0.7f * touch;
    float3 color = lightTissue(tissue, in.place, normal, smooth, key, ambient, frame, look);
    return float4(sound(throughAir(color, tissue.emission, airTo(in.place, frame, look))), 1);
}

/// The background, behind all limbs.
struct AirVertex {
    float4 position [[position]];
    float3 ray;
};

vertex AirVertex airVertex(uint index [[vertex_id]], constant FrameUniforms &frame [[buffer(0)]], constant float4 &window [[buffer(1)]]) {
    float2 corner = float2(index == 1 ? 3 : -1, index == 2 ? 3 : -1);
    // The window holds the tangents at the middle of the picture and from there to its edges.
    float2 tangents = window.xy + corner * window.zw;
    return { float4(corner, 0, 1), frame.forward.xyz + tangents.x * frame.right.xyz + tangents.y * frame.up.xyz };
}

fragment float4 airFragment(AirVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]], constant LookUniforms &look [[buffer(2)]]) {
    return float4(airColor(normalize(in.ray), look), 1);
}
