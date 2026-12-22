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

/// How far from `p` a line in direction `a` leaves a limb, which counts as a straight one around
/// the place `u`. A line that misses it has its nearest point there instead.
float wayOut(Limbs limbs, Limb limb, float u, float3 p, float3 a) {
    Station here = station(limbs, limb, u);
    float3 t = normalize(here.first), o = p - here.place;
    float3 oAcross = o - dot(o, t) * t, aAcross = a - dot(a, t) * t;
    float aa = max(length_squared(aAcross), 1e-3f), oa = dot(oAcross, aAcross), rr = here.radius * here.radius;
    float way = (sqrt(max(oa * oa - aa * (length_squared(oAcross) - rr), 0.0f)) - oa) / aa;
    if (u + dot(o + way * a, t) / limb.record.spacing > limb.tip) {
        // Through the rounded tip.
        o = p - station(limbs, limb, limb.tip).place;
        oa = dot(o, a);
        way = sqrt(max(oa * oa - length_squared(o) + rr, 0.0f)) - oa;
    }
    return way;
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
    float3 axis = normalize(high.place - middle.place + 1e-6f * middle.normal);
    // Never quite along the host's skin.
    axis = normalize(axis + max(0.3f - dot(axis, middle.normal), 0.0f) * middle.normal);

    // The corner between limb and host. There the limb would meet the host if it were straight.
    out = normalize(out - dot(out, axis) * axis);
    float3 side = middle.place + radius * out;
    float longest = longestFoot * radius;
    float way = clamp(wayOut(limbs, host, middle.u, side, axis), -longest, longest);
    Foot foot = footOf(limbs, host, side + way * axis, middle.u, 3);

    // Outward from there, down the host's skin.
    float3 outward = foot.place - middle.place;
    outward -= dot(outward, foot.normal) * foot.normal;
    float straight = length(outward);
    if (straight < 1e-3f * radius) {
        outward = out - dot(out, foot.normal) * foot.normal;
        straight = max(length(outward), 1e-6f);
    }
    outward /= straight;
    Foot rim = foot;
    for (int i = 0; i < 3; i++) {
        rim = footOf(limbs, host, rim.place + width / 3 * outward, rim.u, 2);
        outward = normalize(outward - dot(outward, rim.normal) * rim.normal);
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
    column.exit = exit;
    columns[id.y << grid.level | id.x] = column;
}

/// The point of a column at `s`, from 0 at the top to 1 at the rim. The limb itself goes on inside
/// the collar. Where it is bent it may come out at one side,
/// and there the collar is laid over it.
CollarPlace collarPlace(Limbs limbs, Limb limb, SurfacePiece piece, CollarColumn column, float s) {
    float r = 1 - s;
    float3 place = r * r * r * float3(column.top) + 3 * r * r * s * float3(column.topHandle)
        + 3 * r * s * s * float3(column.rimHandle) + s * s * s * float3(column.rim);
    if (s <= 0 || s >= 1) return { place, float3(0) };
    Foot foot = footOf(limbs, limb, place, mix(piece.to, column.exit, s), 3);
    float height = dot(place - foot.place, foot.normal), soft = 2 * column.width * s * r;
    // A smooth maximum of the height and zero.
    float share = saturate((height + soft) / max(2 * soft, 1e-9f));
    // Where the limb's own skin comes through, a hair over it.
    float hair = 2 * limbs.frame.tolerance * length(place) / limbs.frame.focalPixels;
    float raised = (height > soft ? height : share * share * soft) + (1 - share) * hair;
    float hold = 1 - s * s * s * s * s * s;
    return { place + hold * (raised - height) * foot.normal, hold * (1 - share) * foot.normal };
}

/// The places of a collar's vertices in rows from the top, where `s` is 0, to the rim.
kernel void collarPlaces(uint3 id [[thread_position_in_grid]],
                         constant FrameUniforms &frame [[buffer(0)]],
                         const device LimbRecord *records [[buffer(1)]],
                         const device NodeShape *shapes [[buffer(2)]],
                         const device NodeGirth *girths [[buffer(3)]],
                         const device float4 *origins [[buffer(4)]],
                         const device SurfacePiece *pieces [[buffer(5)]],
                         constant PieceGrid &grid [[buffer(6)]],
                         const device CollarColumn *columns [[buffer(7)]],
                         device CollarPlace *places [[buffer(8)]]) {
    Limbs limbs = { records, shapes, girths, origins, frame };
    SurfacePiece piece = pieces[id.z];
    places[((id.z * grid.rows + id.y) << grid.level) + id.x]
        = collarPlace(limbs, limbAt(limbs, piece.limb), piece, columns[id.z << grid.level | id.x], float(id.y) / float(grid.rows - 1));
}

/// The columns and the places of one collar.
struct Collar {
    const device CollarColumn *columns;
    const device CollarPlace *places;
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
    float3 above = collar.places[place - last - 1 + column].place, below = collar.places[place + last + 1 + column].place;
    float3 before = collar.places[place + ((column + last) & last)].place, after = collar.places[place + ((column + 1) & last)].place;
    float3 normal = cross(after - before, above - below);
    float size = length(normal);
    normal = size > 0 ? normal / size : cross(normalize(below - above), float3(curve.topAcross));
    CollarPlace here = collar.places[place + column];
    float3 skin = here.skin;
    return { here.place, normalize(skin + (1 - length(skin)) * normal), 1 };
}
