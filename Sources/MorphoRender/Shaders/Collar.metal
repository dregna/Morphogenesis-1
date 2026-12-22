// The collars in which limbs rise from their hosts.
//
// A collar is a set of curves, one for each column of its grid. Each starts on the limb's skin, at
// the ring where plain tube begins, going down along it, and ends on the skin of the host, going
// outward along that. In between it is a fillet in the corner between the two. Its control points
// lie on the limb, near the corner, and on the host, and so the whole curve stays among these:
// whatever limb and host are like, no vertex can go astray.

/// A place on the skin of a limb.
struct Foot {
    float u;
    float3 place, normal;
};

/// The place on a limb's skin that `p` stands over, or lies under, near the place `u`. Goes over
/// the rounded tip as well.
Foot footOf(Limbs limbs, Limb limb, float3 p, float u, int steps) {
    Station here;
    float3 away;
    u = clamp(u, 0.0f, limb.tip);
    for (int i = 0;; i++) {
        here = station(limbs, limb, u);
        away = p - here.place;
        if (i == steps) break;
        float speed = length_squared(here.first);
        // Where `p` lies beyond the centre of the limb's curvature there is no nearest place.
        float bend = max(speed - dot(away, here.second), 0.3f * speed);
        float furthest = here.radius / sqrt(speed) + 1;
        u = clamp(u + clamp(dot(away, here.first) / bend, -furthest, furthest), 0.0f, limb.tip);
    }
    Foot foot;
    foot.u = u;
    if (u >= limb.tip && dot(away, here.first) > 0) {
        Dome dome = domeAt(here, here.radius, false);
        foot.normal = normalize(p - dome.center);
        if (dot(foot.normal, dome.axis) > sin(dome.slope)) {
            foot.place = dome.center + dome.radius * foot.normal;
            return foot;
        }
    }
    float3 tangent = normalize(here.first);
    float3 out = away - dot(away, tangent) * tangent;
    float distance = length(out);
    out = distance > 1e-4f * here.radius ? out / distance : bearing(limbs, limb, u, tangent);
    foot.place = here.place + here.radius * out;
    foot.normal = skinNormal(here, out, here.radius);
    return foot;
}

kernel void collarColumn(uint2 id [[thread_position_in_grid]],
                         constant FrameUniforms &frame [[buffer(0)]],
                         const device LimbRecord *records [[buffer(1)]],
                         const device NodeShape *shapes [[buffer(2)]],
                         const device NodeGirth *girths [[buffer(3)]],
                         const device float4 *origins [[buffer(4)]],
                         const device SurfacePiece *pieces [[buffer(5)]],
                         constant PieceGrid &grid [[buffer(6)]],
                         device CollarColumn *columns [[buffer(7)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    SurfacePiece piece = pieces[id.y];
    Limb limb = limbAt(limbs, piece.limb), host = limbAt(limbs, limb.record.host);
    float t = progress(frame, limb.record.rootTick, limb.record.rootTicks);
    LimbRoot before = limb.record.rootBefore, now = limb.record.root;
    float exit = mix(before.exit, now.exit, t), end = mix(before.end, now.end, t);
    float seat = mix(before.seat, now.seat, t);
    // The processor goes by rounded radii. Here the axis is followed back to the very skin.
    Foot middle = footOf(limbs, host, station(limbs, limb, min(exit, piece.to)).place, seat, 4);
    for (int i = 0; i < 6; i++) {
        Station here = station(limbs, limb, min(exit, piece.to));
        middle = footOf(limbs, host, here.place, middle.u, 1);
        exit = clamp(exit - dot(here.place - middle.place, middle.normal) / length(here.first), 0.0f, end);
    }
    // A limb that has only just come out has not yet drawn any of its host's skin up with it.
    float width = mix(before.width, now.width, t) * saturate((piece.to - exit) / max(end - exit, 1e-3f));

    // On the ring at the top. Its corners in the picture are those of the tube, see `surfacePoint`.
    Station high = station(limbs, limb, piece.to);
    float radius = max(high.radius, frame.minimumRadius * length(high.place) / frame.focalPixels);
    float angle = 2 * M_PI_F * float(id.x) / float(1u << grid.level);
    float3 tangent = normalize(high.first), normal = bearing(limbs, limb, piece.to, tangent);
    float3 out = cos(angle) * normal + sin(angle) * cross(tangent, normal);
    float3 top = high.place + radius * out;
    float3 down = -normalize(alongSkin(high, out, radius));
    float3 topNormal = skinNormal(high, out, radius);

    // The straight way from where the axis comes out of the host to the ring.
    float3 up = middle.normal, axis = normalize(high.place - middle.place + 1e-6f * up);
    // Never quite along the host's skin.
    axis = normalize(axis + max(0.3f - dot(axis, up), 0.0f) * up);

    // The corner between limb and host, as if the limb were straight and the host's skin flat: how
    // far it is from the middle, and in which direction.
    out = normalize(out - dot(out, axis) * axis);
    float3 way = radius * (out - dot(out, up) / dot(axis, up) * axis);
    float corner = length(way);
    way *= min(1.0f, longestFoot * radius / corner);
    corner = min(corner, longestFoot * radius);
    float3 outward = normalize(way);
    float far = corner + width;
    // The rim does not meet itself on the other side of the host.
    Station ground = station(limbs, host, middle.u);
    float across = length(outward - dot(outward, normalize(ground.first)) * normalize(ground.first));
    far = min(far, 2.4f * ground.radius / max(across, 1e-3f));
    corner = min(corner, 0.7f * far);

    // There over the host's skin, always straight on. Ways that start in one point do not cross, so
    // whatever limb and host are like the rim is not folded.
    Foot foot = middle, rim = middle;
    const int strides = 6;
    for (int i = 1; i <= strides; i++) {
        // The first half leads to the corner.
        float stride = (i <= strides / 2 ? corner : far - corner) / (strides / 2);
        rim = footOf(limbs, host, rim.place + stride * outward, rim.u, 2);
        outward = normalize(outward - dot(outward, rim.normal) * rim.normal);
        if (i == strides / 2) foot = rim;
    }

    float span = distance(top, rim.place);
    float topReach = clamp(0.6f * dot(foot.place - top, down), 0.1f * span, 0.7f * span);
    float rimReach = clamp(0.6f * width, 0.1f * span, 0.7f * span);
    // A hair above the skin, clear of the host's facets.
    float3 last = rim.place + frame.tolerance * length(rim.place) / frame.focalPixels * rim.normal;
    CollarColumn column;
    column.top = top;
    column.topHandle = top + topReach * down;
    column.rimHandle = last - rimReach * outward;
    column.rim = last;
    column.topAcross = cross(topNormal, down);
    column.rimAcross = cross(rim.normal, outward);
    column.width = width;
    columns[id.y << grid.level | id.x] = column;
}

/// The places of a collar's vertices in rows from the top, where `s` is 0, to the rim. Where the
/// limb is bent its own tube may come through at one side, and then that is what is seen.
kernel void collarPlaces(uint3 id [[thread_position_in_grid]],
                         constant PieceGrid &grid [[buffer(6)]],
                         const device CollarColumn *columns [[buffer(7)]],
                         device packed_float3 *places [[buffer(8)]]) {
    CollarColumn column = columns[id.z << grid.level | id.x];
    float s = float(id.y) / float(grid.rows - 1), r = 1 - s;
    places[((id.z * grid.rows + id.y) << grid.level) + id.x]
        = r * r * r * float3(column.top) + 3 * r * r * s * float3(column.topHandle)
        + 3 * r * s * s * float3(column.rimHandle) + s * s * s * float3(column.rim);
}

/// The columns and the places of one collar.
struct Collar {
    const device CollarColumn *columns;
    const device packed_float3 *places;
};

/// The vertex in row `row`, counted from the hem up. The top row is not among these.
SurfacePoint collarPoint(Collar collar, uint row, uint column, PieceGrid grid, constant FrameUniforms &frame) {
    CollarColumn curve = collar.columns[column];
    if (row <= 1) {
        float3 rim = curve.rim, outward = normalize(rim - float3(curve.rimHandle));
        float3 normal = cross(outward, float3(curve.rimAcross));
        if (row == 1) return { rim, normal, 1 };
        // The hem lies just beyond the rim and below the host's skin. So the two surfaces cross where
        // the collar already has the normal of the host, and the crossing does not show.
        float hair = frame.tolerance * length(rim) / frame.focalPixels;
        return { rim + (0.03f * curve.width + 4 * hair) * outward - (0.003f * curve.width + 3 * hair) * normal, normal, 1 };
    }
    uint last = (1u << grid.level) - 1, place = (grid.rows - row) << grid.level;
    float3 above = collar.places[place - last - 1 + column], below = collar.places[place + last + 1 + column];
    float3 before = collar.places[place + ((column + last) & last)], after = collar.places[place + ((column + 1) & last)];
    float3 normal = cross(after - before, above - below);
    float size = length(normal);
    normal = size > 0 ? normal / size : cross(normalize(below - above), float3(curve.topAcross));
    return { collar.places[place + column], normal, 1 };
}
