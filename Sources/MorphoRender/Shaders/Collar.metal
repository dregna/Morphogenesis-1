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
    // A limb that has only just come out has not yet drawn any of its host's skin up with it.
    float width = mix(before.width, now.width, t) * saturate((piece.to - exit) / max(end - exit, 1e-3f));

    // The ring at the top is the first one of the tube, corner by corner.
    RingCorner corner = ringCorner(limbs, limb, piece.to, id.x, grid.level);
    float3 top = corner.here.place + corner.radius * corner.out;
    float3 topNormal = skinNormal(corner.here, corner.out, corner.radius);
    float3 down = -normalize(alongSkin(corner.here, corner.out, corner.radius));

    // Where the axis comes out of the host, and the straight way from there to the ring.
    Foot middle = footOf(limbs, host, station(limbs, limb, min(exit, piece.to)).place, seat, 4);
    float3 axis = normalize(corner.here.place - middle.place + 1e-6f * middle.normal);
    // Never quite along the host's skin.
    axis = normalize(axis + max(0.3f - dot(axis, middle.normal), 0.0f) * middle.normal);

    // The corner between limb and host. There the limb would meet the host if it were straight.
    float angle = 2 * M_PI_F * float(id.x) / float(1u << grid.level);
    float3 tangent = normalize(corner.here.first), normal = bearing(limbs, limb, piece.to, tangent);
    float3 out = cos(angle) * normal + sin(angle) * cross(tangent, normal);
    out = normalize(out - dot(out, axis) * axis);
    float3 side = middle.place + corner.radius * out;
    float longest = longestFoot * corner.radius;
    float way = clamp(wayOut(limbs, host, middle.u, side, axis), -longest, longest);
    Foot foot = footOf(limbs, host, side + way * axis, middle.u, 3);

    // Outward from there, down the host's skin.
    float3 outward = foot.place - middle.place;
    outward -= dot(outward, foot.normal) * foot.normal;
    float straight = length(outward);
    if (straight < 1e-3f * corner.radius) {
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
    columns[id.y << grid.level | id.x] = column;
}

/// The lowest row lies just beyond the rim and below the host's skin. So the two surfaces cross
/// where the collar already has the normal of the host, and the crossing does not show.
SurfacePoint collarHem(CollarColumn column, constant FrameUniforms &frame) {
    float3 rim = column.rim, outward = normalize(rim - float3(column.rimHandle));
    float3 normal = cross(outward, float3(column.rimAcross));
    float hair = frame.tolerance * length(rim) / frame.focalPixels;
    return { rim + (0.03f * column.width + 4 * hair) * outward - (0.003f * column.width + 3 * hair) * normal, normal, 1 };
}

/// The point of a column at `s`, from 0 at the top to 1 at the rim. The limb itself goes on inside
/// the collar, from `piece.to` down to `piece.from`. Where it is bent it may come out at one side,
/// and there the collar is laid over it.
SurfacePoint collarPoint(Limbs limbs, Limb limb, SurfacePiece piece, CollarColumn column, float s) {
    float3 a = column.top, b = column.topHandle, c = column.rimHandle, d = column.rim;
    float r = 1 - s;
    float3 along = r * r * (b - a) + 2 * r * s * (c - b) + s * s * (d - c);
    // Around the limb both ends agree about the direction across, even where their normals point
    // against each other.
    float3 across = mix(float3(column.topAcross), float3(column.rimAcross), s);
    SurfacePoint point;
    point.place = r * r * r * a + 3 * r * r * s * b + 3 * r * s * s * c + s * s * s * d;
    point.normal = normalize(cross(along, across));
    point.coverage = 1;
    if (s <= 0 || s >= 1) return point;

    Foot foot = footOf(limbs, limb, point.place, mix(piece.to, piece.from, s), 3);
    float height = dot(point.place - foot.place, foot.normal), soft = 2 * column.width * s * r;
    // A smooth maximum of the height and zero.
    float share = saturate((height + soft) / max(2 * soft, 1e-9f));
    float raised = height > soft ? height : share * share * soft;
    float hold = 1 - s * s * s * s * s * s;
    point.place += hold * (raised - height) * foot.normal;
    point.normal = normalize(mix(point.normal, mix(foot.normal, point.normal, share), hold));
    return point;
}
