// Loose hairs that stand off a limb's outline and catch the rim light.
//
// A limb is drawn once more as a slightly wider, empty shell. Where the line of sight passes the
// limb itself but not its shell, it runs through the room in which hairs stand. How near to the skin
// it comes, and where along the limb, makes a plane that follows the outline, and hairs are lines
// in it. Each belongs to a place on the skin: as the limb turns it rises over the horizon and sets.

struct HairVertex {
    float4 position [[position]];
    float3 place, normal, forth;
    float4 skin;
    /// The radius at rest, by which strands go: `skin` has the one that is drawn.
    float rest;
    /// How far the shell is from the skin.
    float reach;
    uint limb [[flat]];
};

vertex HairVertex hairVertex(uint vertexIndex [[vertex_id]], uint instance [[instance_id]],
                             constant FrameUniforms &frame [[buffer(0)]],
                             const device LimbRecord *records [[buffer(1)]],
                             const device NodeShape *shapes [[buffer(2)]],
                             const device NodeGirth *girths [[buffer(3)]],
                             const device float4 *origins [[buffer(4)]],
                             const device SurfacePiece *pieces [[buffer(5)]],
                             constant PieceGrid &grid [[buffer(6)]],
                             constant LookUniforms &look [[buffer(9)]], const device NodeGirth *rest [[buffer(12)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    SurfacePiece piece = pieces[instance];
    HairVertex out = {};
    // Only stretches of tube have hairs. All corners of others fall on one point.
    if (piece.kind != pieceTube) return out;
    uint row = vertexIndex >> grid.level;
    float u = row == grid.rows ? piece.to : mix(piece.from, piece.to, float(row) / float(grid.rows));
    Limb limb = limbAt(limbs, piece.limb);
    SurfacePoint point = tubePoint(limbs, limb, u, vertexIndex & ((1u << grid.level) - 1), grid.level);
    out.rest = point.skin.radius * shareAtRest(limbs, rest, limb, u);
    WeaveLevel level = weaveLevel(out.rest, look);
    out.reach = look.hairLength * mix(level.width.x, level.width.y, level.split);
    out.place = point.place + out.reach * point.normal;
    out.position = frame.clipFromEye * float4(out.place, 1);
    // What faces the eye or looks away from it has no hairs. Behind all there is it costs nothing.
    float facing = -dot(point.normal, normalize(out.place));
    if (facing > 0.92f || facing < -0.4f) out.position.z = -out.position.w;
    out.normal = point.normal;
    out.forth = point.forth;
    out.skin = float4(point.skin.bearing, point.skin.along, point.skin.radius);
    out.limb = piece.limb;
    return out;
}

fragment float4 hairFragment(HairVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]],
                             const device LimbRecord *records [[buffer(1)]], constant LookUniforms &look [[buffer(2)]],
                             texture2d<float> occlusion [[texture(2)]]) {
    float3 forth = normalize(in.forth), out = normalize(in.normal - dot(in.normal, forth) * forth), view = -normalize(in.place);
    float3 across = cross(forth, out), sight = normalize(view - dot(view, forth) * forth);
    // Where the line of sight is nearest to the axis, and how near.
    float facing = dot(out, sight);
    float radius = in.skin.w, nearest = (radius + in.reach) * sqrt(max(1 - facing * facing, 0.0f));
    float height = (nearest - radius) / in.reach, perPixel = fwidth(height);
    float3 edge = out - facing * sight;
    float angle = atan2(in.skin.y, in.skin.x) + atan2(dot(edge, across), dot(edge, out));
    // How far along the limb it gets on the way from the shell to there.
    float along = in.skin.z - (radius + in.reach) * facing * dot(view, forth) / max(length(view - dot(view, forth) * forth), 0.2f);
    float alongPixel = length(float2(dfdx(in.skin.z), dfdy(in.skin.z)));
    if (facing < 0 || height < 0 || height > 1 || perPixel > 0.7f) discard_fragment();

    // None are left where the skin is dull and dead.
    float left = 1 - smoothstep(0.0f, 0.3f, witheredAt(lifeOf(records[in.limb], frame).front, along));
    left *= 1 - smoothstep(0.0f, 0.6f, darkAt(lifeOf(records[in.limb], frame), along));
    if (left <= 0) discard_fragment();

    WeaveLevel level = weaveLevel(in.rest, look);
    float width = level.width.x, cell = 4 * width, spot = along / cell, first = floor(spot), light = 0;
    for (int k = -1; k <= 1; k++) {
        for (uint hair = 0; hair < 7; hair++) {
            uint name = scatter(scatter(records[in.limb].seed + hair, uint(int(first) + k)), 9);
            float4 h = fractions(name), g = fractions(scatter(name, 1));
            // How far the hair's place on the skin is from the horizon.
            float turned = angle - 2 * M_PI_F * h.x;
            turned -= 2 * M_PI_F * rint(turned / (2 * M_PI_F));
            float risen = 1 - 1.6f * abs(turned);
            if (risen <= 0 || g.w > look.hairDensity) continue;
            // It leaves the skin, bends over and comes back, or ends in the air.
            float span = 0.4f + 0.55f * h.y, x = (spot - first - float(k) - 0.2f - 0.5f * h.z) / span;
            if (x < 0 || x > (g.x > 0.5f ? 1.0f : 0.45f + g.y)) continue;
            float skewed = pow(x, 0.6f + g.z), top = (0.3f + 0.7f * h.w) * risen;
            float path = top * 4 * skewed * (1 - skewed) + 0.03f * sin(9 * x + 40 * g.y);
            float climb = top * 4 * (1 - 2 * skewed) / (span * cell);
            float off = abs(height - path) / length(float2(perPixel, climb * alongPixel));
            light += saturate(0.9f - off) * 0.55f * (0.4f + 0.6f * risen) * smoothstep(0.0f, 0.08f, height);
        }
    }
    // Between those that can be told apart are many finer ones.
    light += 0.30f * look.hairDensity * pow(1 - height, 3.0f) * (0.7f + 0.3f * sin(3 * spot + 9 * sin(0.7f * spot)));
    // They are too fine to be seen out of focus.
    float blur = abs(blurAt(dot(in.place, frame.forward.xyz), frame));
    light = min(light, 1.0f) * (1 - smoothstep(0.35f, 0.7f, perPixel)) * (1 - smoothstep(1.0f, 2.5f, blur));
    // Not where another limb is close behind them: there they stand in a hollow, and out of the light.
    if (!is_null_texture(occlusion)) {
        uint2 spot = min(uint2(0.5f * (in.position.xy + frame.corner)), uint2(occlusion.get_width(), occlusion.get_height()) - 1);
        float4 behind = occlusion.read(spot);
        float room = (behind.y - dot(in.place, frame.forward.xyz)) / in.reach;
        light *= max(smoothstep(6.0f, 30.0f, room), 0.5f * behind.x * behind.x * smoothstep(2.0f, 8.0f, room));
    }
    float3 color = look.hairLight * (look.rim.rgb * 0.3f + 0.16f * look.key.rgb * look.ivory.rgb * saturate(0.4f + dot(normalize(edge), frame.light.xyz)));
    // The usual ones to the bit as ever.
    if (left < 1) light *= left;
    return float4(sound(throughAir(color, float3(0), airTo(in.place, frame, look))), 1) * light;
}
