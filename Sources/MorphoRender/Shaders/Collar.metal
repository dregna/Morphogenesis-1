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
    /// The limb there.
    Station here;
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
    foot.here = here;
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
    // Further away the ways to the rim would draw together and cross: around the host on its other
    // side, and along it where it bends.
    float far = min(corner + width, 1.5f * middle.here.radius);
    corner = min(corner, 0.7f * far);

    // There over the host's skin, always straight on. Ways that start in one point do not cross
    // so near to it, and so the rim is not folded.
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
    column.rimPlace = rim.u;
    columns[id.y << grid.level | id.x] = column;
}

/// A place on a column, `s` of the way from the top to the rim, and in `fallen` how long the way there is.
float3 placeOn(CollarColumn column, float s, thread float &fallen) {
    float3 a = column.top, b = column.topHandle, c = column.rimHandle, d = column.rim, place = a;
    fallen = 0;
    // The first step ends in no other place than the last would if there were but one.
    const int steps = 8;
    for (int i = 1; i <= steps; i++) {
        float t = i == steps ? s : s * float(i) / float(steps), r = 1 - t;
        float3 next = r * r * r * a + 3 * r * r * t * b + 3 * r * t * t * c + t * t * t * d;
        fallen += distance(place, next);
        place = next;
    }
    return place;
}

/// Where the vertices of a collar lie on the skin of the limb itself. This, and the columns before it, is worked out with the girths at rest, for
/// what is drawn on the skin belongs to a place of the tissue and stays there while host and limb breathe.
kernel void collarSkins(uint3 id [[thread_position_in_grid]],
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
    uint first = id.z << grid.level, last = (1u << grid.level) - 1;
    float s = float(id.y) / float(grid.rows - 1), fallen, unused;
    float3 place = placeOn(columns[first | id.x], s, fallen);
    // The limb's own strands go down the collar and part as it widens. Close above the limb's tube
    // they lie as they do on that, for it may come through.
    SurfacePiece piece = pieces[id.z];
    Limb limb = limbAt(limbs, piece.limb);
    float spacing = limb.record.spacing, turn = 2 * M_PI_F * float(id.x) / float(last + 1);
    Foot own = footOf(limbs, limb, place, piece.to - fallen / spacing, 3);
    float3 ahead = normalize(own.here.first), base = bearing(limbs, limb, own.u, ahead), off = place - own.here.place;
    float2 around = float2(dot(off, base), dot(off, cross(ahead, base)));
    float out = length(around), above = max(out - own.here.radius, 0.0f), lift = above / max(own.here.radius, 1e-9f);
    float far = smoothstep(0.2f, 1.8f, lift), ring = 0;
    if (far > 0) {
        float3 before = placeOn(columns[first | ((id.x + last) & last)], s, unused), after = placeOn(columns[first | ((id.x + 1) & last)], s, unused);
        ring = distance(before, after) * float(last + 1) / (4 * M_PI_F);
    }
    device CollarPlace &result = places[((id.z * grid.rows + id.y) << grid.level) + id.x];
    result.bearing = normalize(mix(around / max(out, 1e-9f), float2(cos(turn), sin(turn)), far) + 1e-9f);
    result.along = mix(own.u * spacing - above, piece.to * spacing - fallen, far);
    result.radius = mix(own.here.radius, ring, far);
    result.lift = lift;
}

/// The places of a collar's vertices in rows from the top, where `s` is 0, to the rim, and where
/// each lies on the skin of the host. Where the limb is bent its own tube may come through at one
/// side, and then that is what is seen. On the limb's own skin they lie where `collarSkins` says.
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
    CollarColumn column = columns[id.z << grid.level | id.x];
    float s = float(id.y) / float(grid.rows - 1);
    float fallen;
    float3 place = placeOn(column, s, fallen);
    device CollarPlace &result = places[((id.z * grid.rows + id.y) << grid.level) + id.x];
    result.place = place;

    Limb limb = limbAt(limbs, pieces[id.z].limb);

    Limb host = limbAt(limbs, limb.record.host);
    Foot foot = footOf(limbs, host, place, column.rimPlace, 3);
    Station here = foot.here;
    float3 tangent = normalize(here.first), normal = bearing(limbs, host, foot.u, tangent), away = place - here.place;
    float2 turned = float2(dot(away, normal), dot(away, cross(tangent, normal)));
    result.hostBearing = turned / max(length(turned), 1e-9f);
    result.hostPlace = foot.u * host.record.spacing;
    result.hostRadius = here.radius;
    result.hostAge = ageAt(limbs, host, foot.u);
}

/// The columns and the places of one collar.
struct Collar {
    const device CollarColumn *columns;
    const device CollarPlace *places;
};

/// The vertex in row `row`, counted from the hem up. The top row is not among these.
SurfacePoint collarPoint(Limbs limbs, Limb limb, float end, Collar collar, uint row, uint column, PieceGrid grid) {
    constant FrameUniforms &frame = limbs.frame;
    CollarColumn curve = collar.columns[column];
    uint last = (1u << grid.level) - 1, place = (grid.rows - max(row, 1u)) << grid.level;
    CollarPlace here = collar.places[place + column];
    float3 before = collar.places[place + ((column + last) & last)].place, after = collar.places[place + ((column + 1) & last)].place;
    float down = float(grid.rows - max(row, 1u)) / float(grid.rows - 1);

    SurfacePoint point = {};
    point.coverage = 1;
    // The limb's own strands go on until they get in among those of the host.
    point.skin = { here.bearing, here.along, here.radius };
    point.age = ageAt(limbs, limb, max(point.skin.along / limb.record.spacing, 0.0f));
    point.hostSkin = { here.hostBearing, here.hostPlace, here.hostRadius };
    point.hostAge = here.hostAge;
    point.hostShare = smoothstep(0.35f, 0.95f, down) * mix(smoothstep(0.0f, 0.5f, here.lift), 1.0f, smoothstep(0.8f, 1.0f, down));
    if (row <= 1) {
        float3 rim = curve.rim, outward = normalize(rim - float3(curve.rimHandle));
        float3 normal = cross(outward, float3(curve.rimAcross));
        point.normal = normal;
        point.forth = -outward;
        point.place = rim;
        if (row == 1) return point;
        // The hem lies just beyond the rim and below the host's skin. So the two surfaces cross where
        // the collar already has the normal of the host, and the crossing does not show.
        float hair = frame.tolerance * length(rim) / frame.focalPixels, over = 0.03f * curve.width + 4 * hair;
        point.place = rim + over * outward - (0.003f * curve.width + 3 * hair) * normal;
        // On the host the hem is as far along and around as it is in space.
        Limb host = limbAt(limbs, limb.record.host);
        Station below = station(limbs, host, here.hostPlace / host.record.spacing);
        float3 tangent = normalize(below.first), base = bearing(limbs, host, here.hostPlace / host.record.spacing, tangent);
        float3 away = point.place - below.place;
        point.hostSkin.bearing = normalize(float2(dot(away, base), dot(away, cross(tangent, base))));
        point.hostSkin.along += dot(away, tangent);
        return point;
    }
    float3 above = collar.places[place - last - 1 + column].place, below = collar.places[place + last + 1 + column].place;
    float3 normal = cross(after - before, above - below);
    float size = length(normal);
    point.normal = size > 0 ? normal / size : cross(normalize(below - above), float3(curve.topAcross));
    point.forth = normalize(above - below);
    point.place = here.place;
    return point;
}
