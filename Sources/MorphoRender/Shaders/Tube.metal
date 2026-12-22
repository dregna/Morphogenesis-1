// Draws limbs. A piece of surface is a grid of vertices that the vertex shader bends into a
// stretch of tube, a rounded end, or a collar.

SurfacePoint tubePoint(Limbs limbs, Limb limb, float u, uint column, uint level) {
    RingCorner corner = ringCorner(limbs, limb, u, column, level);
    return { corner.here.place + corner.radius * corner.out, skinNormal(corner.here, corner.out, corner.radius),
             corner.coverage };
}

SurfacePoint capPoint(Limbs limbs, Limb limb, SurfacePiece piece, uint row, uint column, PieceGrid grid) {
    bool looksBack = piece.to < piece.from;
    if (looksBack) column = ((1u << grid.level) - column) % (1u << grid.level);
    if (row == 0) return tubePoint(limbs, limb, piece.from, column, grid.level);
    RingCorner corner = ringCorner(limbs, limb, piece.from, column, grid.level);
    Dome dome = domeAt(corner.here, corner.radius, looksBack);
    float angle = mix(dome.slope, M_PI_2_F, float(row) / float(grid.rows));
    float3 normal = cos(angle) * corner.out + sin(angle) * dome.axis;
    return { dome.center + dome.radius * normal, normal, corner.coverage };
}

/// The vertex of a piece in row `row`, from its lower end up. `collar` are the columns of its collar.
SurfacePoint surfacePoint(Limbs limbs, SurfacePiece piece, const device CollarColumn *collar, uint row, uint column,
                          PieceGrid grid) {
    Limb limb = limbAt(limbs, piece.limb);
    float along = float(row) / float(grid.rows);
    if (piece.kind == pieceCap) return capPoint(limbs, limb, piece, row, column, grid);
    if (piece.kind == pieceCollar && row == 0) return collarHem(collar[column], limbs.frame);
    if (piece.kind == pieceCollar && row < grid.rows) {
        return collarPoint(limbs, limb, piece, collar[column],
                           float(grid.rows - row) / float(grid.rows - 1));
    }
    // Neither end is a computed place, which must be the same for both neighbours.
    return tubePoint(limbs, limb, row == grid.rows ? piece.to : mix(piece.from, piece.to, along), column, grid.level);
}

struct SurfaceVertex {
    float4 position [[position, invariant]];
    float3 normal;
    /// Relative to the eye.
    float3 place;
    float coverage;
};

vertex SurfaceVertex surfaceVertex(uint vertexIndex [[vertex_id]], uint instance [[instance_id]],
                                   constant FrameUniforms &frame [[buffer(0)]],
                                   const device LimbRecord *records [[buffer(1)]],
                                   const device NodeShape *shapes [[buffer(2)]],
                                   const device NodeGirth *girths [[buffer(3)]],
                                   const device float4 *origins [[buffer(4)]],
                                   const device SurfacePiece *pieces [[buffer(5)]],
                                   constant PieceGrid &grid [[buffer(6)]],
                                   const device CollarColumn *collars [[buffer(7)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    SurfacePiece piece = pieces[instance];
    SurfacePoint point = surfacePoint(limbs, piece, collars + (instance << grid.level), vertexIndex >> grid.level,
                                      vertexIndex & ((1u << grid.level) - 1), grid);
    SurfaceVertex out;
    out.position = frame.clipFromEye * float4(point.place, 1);
    out.normal = point.normal;
    out.place = point.place;
    out.coverage = point.coverage;
    return out;
}

fragment float4 surfaceFragment(SurfaceVertex in [[stage_in]], constant FrameUniforms &frame [[buffer(0)]]) {
    float3 normal = normalize(in.normal);
    float light = saturate(dot(normal, frame.light.xyz));
    // Seen edge on, clay catches a little of the surroundings.
    float edge = pow(1 - saturate(-dot(normal, normalize(in.place))), 3.0f);
    float3 color = frame.clay.rgb * (light + frame.ambient * (1 + edge));
    return float4(color, in.coverage);
}
