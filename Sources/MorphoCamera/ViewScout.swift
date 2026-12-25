import Foundation
import MorphoCore
import simd

/// Judges views of a region without drawing them: by casting rays through the picture that would be seen.
struct ViewScout {
    let world: WorldView
    /// Width of the picture over its height.
    let aspect: Double

    /// Whether a picture can have this width over its height.
    static func isSound(aspect: Double) -> Bool { (0.2...5).contains(aspect) }

    struct View: Codable, Equatable {
        var eye: SIMD3<Double>
        /// What it looks at.
        var subject: SIMD3<Double>
        var value: Double
    }

    /// What a picture is made of. All shares are of its area.
    struct Picture: Equatable {
        /// Covered by limbs or sheets, and by what stands far before the subject.
        var filled = 0.0, blocked = 0.0
        /// The same as `filled`, but each thing only as far as it stands out from the haze when the subject is in focus.
        var clear = 0.0
        /// How evenly what is near, at the subject, and far beyond share it: 1 if there is much of all three.
        var layers = 0.0
        /// Of the faces in view, how well they are lit.
        var light = 0.0
        /// Seen through a sheet.
        var film = 0.0
        /// Seen through three sheets or more, one behind another.
        var veils = 0.0
        /// Mean of the logarithm of the distance to what is seen, the middle of the picture counting most.
        var depth: Double?
        /// Where the middle of all that is filled lies, from -1 to 1 to the right and upward.
        var mass = SIMD2(0.0, 0.0)
    }

    /// The light that the camera will have come to by then, about; see `CameraBody`.
    private func light(for forward: SIMD3<Double>) -> SIMD3<Double> {
        let usual = CameraBody.usualLight, right = simd_cross(forward, SIMD3(0, 1, 0)), up = simd_cross(right, forward)
        let mixed = simd_normalize(usual + 0.6 * simd_normalize(0.62 * up - 0.5 * right - 0.35 * forward))
        return simd_normalize(mixed + max(0.15 - simd_dot(mixed, -forward), 0) * -forward)
    }

    /// How many different sheets a line of sight goes through, up to three.
    private func layers(behind first: SolidTree.Hit, from eye: SIMD3<Double>, along way: SIMD3<Double>, within limit: Double) -> Int {
        var owners = [first.owner], at = first.distance
        for _ in 0..<6 where owners.count < 3 {
            at += 0.03
            guard at < limit, let next = world.tree.cast(from: eye + at * way, along: way, within: limit - at).sheet else { break }
            at += next.distance
            if !owners.contains(next.owner) { owners.append(next.owner) }
        }
        return owners.count
    }

    /// In focus is the subject; or with `depths` whatever is seen on the whole, as far as that is within these.
    func picture(from eye: SIMD3<Double>, toward subject: SIMD3<Double>, fovY: Double, columns: Int = 14, rows: Int = 8, depths: ClosedRange<Double>? = nil, countsVeils: Bool = false) -> Picture {
        let way = subject - eye, distance = max(simd_length(way), 1e-9), forward = way / distance
        let side = simd_cross(forward, SIMD3(0, 1, 0)), right = simd_length(side) > 1e-3 ? simd_normalize(side) : perpendicular(to: forward), up = simd_cross(right, forward)
        let half = tan(fovY / 2), light = light(for: forward), limit = distance + 4 * world.radius
        var result = Picture(), near = 0.0, middle = 0.0, far = 0.0, lit = 0.0, faces = 0.0, depth = 0.0, weights = 0.0
        let share = 1 / Double(columns * rows)
        var seen: [Double] = []
        seen.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let x = (2 * (Double(column) + 0.5) / Double(columns) - 1) * half * aspect, y = (2 * (Double(row) + 0.5) / Double(rows) - 1) * half
                let direction = simd_normalize(forward + x * right + y * up), hits = world.tree.cast(from: eye, along: direction, within: limit)
                if let sheet = hits.sheet {
                    result.film += share
                    if countsVeils, layers(behind: sheet, from: eye, along: direction, within: min(hits.limb?.distance ?? limit, 3 * distance)) >= 3 { result.veils += share }
                }
                guard let first = [hits.limb, hits.sheet].compactMap({ $0?.distance }).min() else { continue }
                result.filled += share
                seen.append(first)
                result.mass += share * SIMD2(x / half / aspect, y / half)
                let central = 1 / (0.1 + (x * x / aspect / aspect + y * y) / (half * half))
                depth += central * log(max(first, 1e-3))
                weights += central
                if first < 0.7 * distance { near += share } else if first < 1.5 * distance { middle += share } else { far += share }
                // The shadows of every third are enough.
                if let hit = hits.limb, (row * columns + column) % 3 == 0 {
                    faces += 1
                    let turned = simd_dot(hit.normal, light)
                    let place = eye + (hit.distance - 0.002 * distance) * direction + 0.01 * distance * hit.normal
                    if turned > 0.05, world.tree.cast(from: place, along: light, within: 1.5 * world.radius).limb == nil { lit += min(turned * 1.6, 1) }
                }
            }
        }
        func enough(_ share: Double, _ wanted: Double) -> Double { min(share / wanted, 1) }
        result.layers = (0.6 * enough(near, 0.08) + enough(middle, 0.2) + enough(far, 0.12)) / 2.6
        if result.filled > 0 { result.mass /= result.filled }
        if weights > 0 { result.depth = depth / weights }
        let focus = depths.map { min(max(result.depth.map { exp($0) } ?? distance, $0.lowerBound), $0.upperBound) } ?? distance
        for first in seen {
            result.clear += share * Self.clearness(at: first / focus)
            if first < 0.42 * focus { result.blocked += share }
        }
        result.light = faces > 0 ? lit / faces : 0.5
        return result
    }

    /// Where the gaze begins that is to rise to the roof of a vault: as low as wished, but not in empty water.
    func firstGaze(from eye: SIMD3<Double>, along low: SIMD3<Double>, risingTo high: SIMD3<Double>, fovY: Double) -> SIMD3<Double> {
        let (from, to) = (simd_normalize(low), simd_normalize(high - eye)), distance = simd_distance(high, eye)
        for step in 0..<5 {
            let gaze = eye + distance * simd_normalize(from + Double(step) / 5 * (to - from))
            // With less than this in view a stay counts as dull.
            if picture(from: eye, toward: gaze, fovY: fovY).clear > 0.1 { return gaze }
        }
        return high
    }

    /// How much of a thing's own colour the haze leaves, by its distance as a multiple of that in focus. As the renderer's
    /// usual look has it (`hazeStart`, `hazeDensity`, `hazeLimit`).
    static func clearness(at depth: Double) -> Double { 0.1 + 0.9 * exp(-1.1 * max(depth - 0.92, 0)) }

    /// What is asked of a view.
    struct Wish {
        var fovY: Double
        /// Whether it is meant to be closed in by tissue.
        var inside = false
        /// From the region toward the eye, as last time.
        var last: SIMD3<Double>?
    }

    /// The value of looking at a region from `eye`, about 0 to 1, or nil if that is no place to be.
    func value(of region: Region, from eye: SIMD3<Double>, toward subject: SIMD3<Double>, wish: Wish) -> Double? {
        let way = eye - subject, distance = simd_length(way), toEye = way / max(distance, 1e-9)
        // Within something there is less room, and what is near belongs to it.
        let berth = (region.isWithin ? 0.5 : 1) * Self.berth(at: distance)
        if let near = world.tree.nearest(to: eye, within: berth), near.distance < berth { return nil }
        // How much of it is in sight.
        var seen = 0
        for sample in region.samples {
            let short = 0.12 * region.radius + 0.02 * distance
            if world.tree.sees(sample, from: eye, short: short) { seen += 1 }
        }
        let sight = Double(seen) / Double(region.samples.count)
        guard sight > 0.34 else { return nil }
        let picture = picture(from: eye, toward: subject, fovY: wish.fovY, countsVeils: region.layers > 1)
        let isBody = region.key.kind == .body, isSkin = region.key.kind == .skin
        // Neither a wall, nor something in the haze.
        guard picture.filled < 0.965 || isSkin, isBody || picture.clear > 0.1 else { return nil }

        func within(_ x: Double, _ low: Double, _ from: Double, _ to: Double, _ high: Double) -> Double {
            x < from ? min(max((x - low) / (from - low), 0), 1) : x > to ? min(max((high - x) / (high - to), 0), 1) : 1
        }
        let fill = isBody ? 1 : min(picture.clear / 0.25, 1) * (region.key.kind == .vault ? within(picture.filled, 0.2, 0.35, 0.75, 0.97) : isSkin ? within(picture.filled, 0.4, 0.8, 1, 1.1) : wish.inside ? within(picture.filled, 0.3, 0.6, 0.92, 1.02) : within(picture.filled, 0.05, 0.3, 0.68, 0.98))
        let open = 1 - min(picture.blocked / 0.22, 1)
        var value = 1.5 * sight + 1.5 * fill + 1.2 * open + 0.8 * picture.layers + 1.1 * min(picture.light / 0.55, 1)
        var most = 6.1
        if let normal = region.normal {
            let turned = abs(simd_dot(normal, toEye))
            if region.key.kind == .skin {
                // Aslant, so that the skin leads into the distance.
                value += 1.2 * within(simd_dot(normal, toEye), 0.1, 0.4, 0.75, 1.1)
            } else {
                // Sheets show their form best somewhat from the side, and their light before open water.
                value += 1.2 * within(turned, 0.1, 0.45, 0.85, 1.25)
                value += 0.8 * openWater(behind: region, from: eye)
                most += 0.8
            }
            most += 1.2
        } else {
            // A limb is best seen broadside on.
            let length = region.samples.reduce(0) { $0 + simd_distance($1, region.center) }
            let breadth = region.samples.reduce(0) { sum, sample in
                let offset = sample - region.center
                return sum + simd_length(offset - simd_dot(offset, toEye) * toEye)
            }
            value += 0.8 * (length > 0 ? breadth / length : 1)
            most += 0.8
        }
        if region.layers > 1 {
            // Veils behind veils are what it came for.
            value += 2 * min(picture.veils / 0.15, 1)
            most += 1
        }
        if let last = wish.last {
            value += 0.7 * min((1 - simd_dot(last, toEye)) / 0.6, 1)
            most += 0.7
        }
        // From steeply above or below a picture has no rest. Now and then it is worth it.
        value -= 0.8 * max(abs(toEye.y) - 0.8, 0) / 0.2
        return max(value / most, 0)
    }

    /// Share of a sheet behind which there is nothing near.
    private func openWater(behind region: Region, from eye: SIMD3<Double>) -> Double {
        let free = region.samples.filter { sample in
            let way = simd_normalize(sample - eye)
            return world.tree.cast(from: sample + way * 0.05 * region.radius, along: way, within: 6 * region.radius).limb == nil
        }
        return Double(free.count) / Double(region.samples.count)
    }

    /// How far to stay from everything when looking at something this far away.
    static func berth(at distance: Double) -> Double { min(0.12 + 0.14 * distance, 2.5) }

    /// From where the whole body is seen large. With a `share` of 1 it just fills the picture in the one direction or the other;
    /// but one that is long is seen from nearer, past the edges, so that it does not stand as a thin figure in much water.
    func whole(from direction: SIMD3<Double>, fovY: Double, share: Double) -> (eye: SIMD3<Double>, subject: SIMD3<Double>) {
        let side = simd_cross(SIMD3(0, 1, 0), direction), right = simd_length(side) > 1e-3 ? simd_normalize(side) : SIMD3(1, 0, 0), up = simd_cross(direction, right)
        let flat = world.hull.map { point -> SIMD3<Double> in
            let offset = point - world.center
            return SIMD3(simd_dot(offset, right), simd_dot(offset, up), simd_dot(offset, direction))
        }
        let slope = tan(fovY / 2), front = flat.reduce(0) { max($0, $1.z) }
        var middle = SIMD2(0.0, 0.0), distance = max(world.radius / slope, 1.5)
        // What is nearer looks larger, so the distance cannot be told at once. A single limb that reaches out toward the eye
        // must not decide it all, so its nearness counts only so far.
        for _ in 0..<40 {
            var low = SIMD2(repeating: Double.infinity), high = SIMD2(repeating: -Double.infinity)
            for point in flat {
                let place = (SIMD2(point.x, point.y) - middle) / max(distance - point.z, 0.3 * distance) / slope
                (low, high) = (simd_min(low, place), simd_max(high, place))
            }
            let size = simd_max((high - low) / 2, SIMD2(repeating: 1e-3)) / SIMD2(aspect, 1), long = size.max(), short = size.min()
            let wanted = share * min(max(0.8 * (long / short).squareRoot(), 1), 1.7)
            middle += 0.3 * (low + high) / 2 * slope * distance
            distance = max(distance * pow(long / wanted, 0.4), 1.5, front + 0.2 * world.radius)
        }
        let subject = world.center + middle.x * right + middle.y * up
        return (subject + world.withdrawn(distance) * direction, subject)
    }
}

/// For when the user asks for the whole body: all of it is in the picture, whatever its form and that of the window.
struct WholeView {
    let world: WorldView
    /// Of a height of 1 at a distance of 1, half of what the body may fill to each side: less than all of it, for what grows meanwhile, and
    /// for sheets, which reach past the limbs.
    private let reach: SIMD2<Double>

    init(world: WorldView, aspect: Double, fovY: Double, share: Double) {
        self.world = world
        reach = share * tan(fovY / 2) * SIMD2(aspect.isFinite && aspect > 0 ? min(max(aspect, 0.05), 20) : 16.0 / 9, 1)
    }

    private func sides(of direction: SIMD3<Double>) -> (right: SIMD3<Double>, up: SIMD3<Double>) {
        let side = simd_cross(SIMD3(0, 1, 0), direction), right = simd_length(side) > 1e-6 ? simd_normalize(side) : SIMD3(1, 0, 0)
        return (right, simd_cross(direction, right))
    }

    /// From the nearest place in this direction from which it all fits, looking straight back.
    func view(from direction: SIMD3<Double>) -> (eye: SIMD3<Double>, subject: SIMD3<Double>) {
        let (right, up) = sides(of: direction)
        // How far to either side the lines of sight along the edges reach that just take in all points, where they pass the middle of the body.
        var low = SIMD2(repeating: -Double.infinity), high = low
        for point in world.hull {
            let offset = point - world.center, place = SIMD2(simd_dot(offset, right), simd_dot(offset, up)), ahead = simd_dot(offset, direction) * reach
            (low, high) = (simd_max(low, ahead - place), simd_max(high, ahead + place))
        }
        let middle = (high - low) / 2, subject = world.center + middle.x * right + middle.y * up
        return (subject + distance(from: subject, to: direction) * direction, subject)
    }

    /// How far off the eye has to be in this direction if it looks at `subject`.
    func distance(from subject: SIMD3<Double>, to direction: SIMD3<Double>) -> Double {
        let (right, up) = sides(of: direction)
        return world.hull.reduce(1.5) { most, point in
            let offset = point - subject, ahead = simd_dot(offset, direction)
            // Nor so near to what reaches out toward it that it would be pushed off.
            return max(most, ahead + abs(simd_dot(offset, right)) / reach.x, ahead + abs(simd_dot(offset, up)) / reach.y, ahead + 0.1 * world.radius + 1)
        }
    }
}

extension Region {
    /// A web of which limbs leave open so much that it is seldom seen: 0.3 hundredths of the square across the body.
    var isGreatWeb: Bool { key.kind == .web && rarity > 0.55 }

    /// Whether it is seen from within, closed in by it.
    var isWithin: Bool { key.kind == .coil || key.kind == .vault }

    /// Where the lead of a life without a centre has just passed on.
    var isPassing: Bool { event?.kind == .passing }
}

extension WorldView {
    /// The great webs there are now, in ascending order of their numbers.
    public var greatWebs: [Int] { regions.filter(\.isGreatWeb).map(\.key.id) }

    /// What a picture taken with this pose would be made of, by casting rays: the share of it that is covered by
    /// tissue, the share covered by what stands far before the focus, and that seen through a sheet. For diagnostics.
    /// `clear` is the share covered, less what the haze takes from it.
    public func composition(of pose: CameraPose, aspect: Double) -> (filled: Double, blocked: Double, film: Double, clear: Double) {
        let picture = ViewScout(world: self, aspect: ViewScout.isSound(aspect: aspect) ? aspect : 1).picture(from: pose.position, toward: pose.position + pose.focusDistance * pose.forward, fovY: pose.fovY)
        return (picture.filled, picture.blocked, picture.film, picture.clear)
    }

    /// How far out in the picture the outermost point of the body lies: at its edge for 1, and beyond it for more.
    public func reach(in pose: CameraPose, aspect: Double) -> Double {
        let right = simd_cross(pose.forward, pose.up), half = tan(pose.fovY / 2)
        return hull.reduce(0) { most, point in
            let offset = point - pose.position, ahead = simd_dot(offset, pose.forward)
            return ahead > 0 ? max(most, abs(simd_dot(offset, right)) / (aspect * half * ahead), abs(simd_dot(offset, pose.up)) / (half * ahead)) : .infinity
        }
    }

    /// The square of the picture in which the body lies, from its left upper corner and in shares of the width and height.
    /// Nil if its middle is not in the picture.
    public func place(in pose: CameraPose, aspect: Double) -> (low: SIMD2<Double>, high: SIMD2<Double>)? {
        guard let middle = middle(in: pose, aspect: aspect), max(abs(middle.x), abs(middle.y)) < 1 else { return nil }
        let size = radius * SIMD2(1 / aspect, 1) / (tan(pose.fovY / 2) * simd_dot(center - pose.position, pose.forward))
        let unit = SIMD2(repeating: 1.0)
        return (simd_clamp((middle - size + unit) / 2, .zero, unit), simd_clamp((middle + size + unit) / 2, .zero, unit))
    }

    /// How far to the right and down of the middle of the picture that of the body is, 1 at its edges and more beyond, or nil if it is behind the eye.
    public func middle(in pose: CameraPose, aspect: Double) -> SIMD2<Double>? {
        let offset = center - pose.position, ahead = simd_dot(offset, pose.forward)
        guard ahead > 0 else { return nil }
        return SIMD2(simd_dot(offset, simd_cross(pose.forward, pose.up)) / aspect, -simd_dot(offset, pose.up)) / (tan(pose.fovY / 2) * ahead)
    }

    /// From how far off the user is shown all of the body from this side.
    public func wholeDistance(from pose: CameraPose, aspect: Double) -> Double {
        let view = WholeView(world: self, aspect: aspect, fovY: pose.fovY, share: 0.9).view(from: simd_normalize(pose.position - center))
        return simd_distance(view.eye, center)
    }

    /// The shares of the picture's width and height across which the body reaches, by its outermost points.
    public func extent(in pose: CameraPose, aspect: Double) -> (width: Double, height: Double) {
        let right = simd_cross(pose.forward, pose.up), half = tan(pose.fovY / 2)
        let places = hull.compactMap { point -> SIMD2<Double>? in
            let offset = point - pose.position, ahead = simd_dot(offset, pose.forward)
            guard ahead > 0 else { return nil }
            return simd_clamp(SIMD2(simd_dot(offset, right) / aspect, simd_dot(offset, pose.up)) / (half * ahead), SIMD2(-1, -1), SIMD2(1, 1))
        }
        guard let first = places.first else { return (0, 0) }
        let size = (places.reduce(first) { simd_max($0, $1) } - places.reduce(first) { simd_min($0, $1) }) / 2
        return (size.x, size.y)
    }
}
