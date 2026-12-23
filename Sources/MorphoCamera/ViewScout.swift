import Foundation
import MorphoCore
import simd

/// Judges views of a region without drawing them: by casting rays through the picture that would be seen.
struct ViewScout {
    let world: WorldView
    /// Width of the picture over its height.
    let aspect: Double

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
        /// How evenly what is near, at the subject, and far beyond share it: 1 if there is much of all three.
        var layers = 0.0
        /// Of the faces in view, how well they are lit.
        var light = 0.0
        /// Seen through a sheet.
        var film = 0.0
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

    func picture(from eye: SIMD3<Double>, toward subject: SIMD3<Double>, fovY: Double, columns: Int = 14, rows: Int = 8) -> Picture {
        let way = subject - eye, distance = max(simd_length(way), 1e-9), forward = way / distance
        let side = simd_cross(forward, SIMD3(0, 1, 0)), right = simd_length(side) > 1e-3 ? simd_normalize(side) : perpendicular(to: forward), up = simd_cross(right, forward)
        let half = tan(fovY / 2), light = light(for: forward), limit = distance + 4 * world.radius
        var result = Picture(), near = 0.0, middle = 0.0, far = 0.0, lit = 0.0, faces = 0.0, depth = 0.0, weights = 0.0
        let share = 1 / Double(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let x = (2 * (Double(column) + 0.5) / Double(columns) - 1) * half * aspect, y = (2 * (Double(row) + 0.5) / Double(rows) - 1) * half
                let direction = simd_normalize(forward + x * right + y * up), hits = world.tree.cast(from: eye, along: direction, within: limit)
                if hits.sheet != nil { result.film += share }
                guard let first = [hits.limb, hits.sheet].compactMap({ $0?.distance }).min() else { continue }
                result.filled += share
                result.mass += share * SIMD2(x / half / aspect, y / half)
                let central = 1 / (0.1 + (x * x / aspect / aspect + y * y) / (half * half))
                depth += central * log(max(first, 1e-3))
                weights += central
                if first < 0.42 * distance { result.blocked += share }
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
        result.light = faces > 0 ? lit / faces : 0.5
        return result
    }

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
        let berth = Self.berth(at: distance)
        if let near = world.tree.nearest(to: eye, within: berth), near.distance < berth { return nil }
        // How much of it is in sight.
        var seen = 0
        for sample in region.samples {
            let short = 0.12 * region.radius + 0.02 * distance
            if world.tree.sees(sample, from: eye, short: short) { seen += 1 }
        }
        let sight = Double(seen) / Double(region.samples.count)
        guard sight > 0.34 else { return nil }
        let picture = picture(from: eye, toward: subject, fovY: wish.fovY)
        guard picture.filled < 0.965 else { return nil }

        func within(_ x: Double, _ low: Double, _ from: Double, _ to: Double, _ high: Double) -> Double {
            x < from ? min(max((x - low) / (from - low), 0), 1) : x > to ? min(max((high - x) / (high - to), 0), 1) : 1
        }
        let isBody = region.key.kind == .body
        let fill = isBody ? 1 : wish.inside ? within(picture.filled, 0.3, 0.6, 0.92, 1.02) : within(picture.filled, 0.05, 0.3, 0.68, 0.98)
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

    /// The distance from which the whole body fills the picture `share` times, and the middle of what is seen.
    func whole(from direction: SIMD3<Double>, fovY: Double, share: Double) -> (eye: SIMD3<Double>, subject: SIMD3<Double>) {
        let side = simd_cross(SIMD3(0, 1, 0), direction), right = simd_length(side) > 1e-3 ? simd_normalize(side) : SIMD3(1, 0, 0), up = simd_cross(direction, right)
        let flat = world.hull.map { point -> SIMD3<Double> in
            let offset = point - world.center
            return SIMD3(simd_dot(offset, right), simd_dot(offset, up), simd_dot(offset, direction))
        }
        let low = flat.reduce(flat[0]) { simd_min($0, $1) }, high = flat.reduce(flat[0]) { simd_max($0, $1) }, middle = (low + high) / 2
        let slope = share * tan(fovY / 2)
        let distance = flat.reduce(1.5) { most, point in
            let offset = point - middle, wide = max(abs(offset.y), abs(offset.x) / aspect)
            return max(most, offset.z + wide / slope)
        }
        let subject = world.center + middle.x * right + middle.y * up + middle.z * direction
        return (subject + distance * direction, subject)
    }
}

extension WorldView {
    /// What a picture taken with this pose would be made of, by casting rays: the share of it that is covered by
    /// tissue, the share covered by what stands far before the focus, and that seen through a sheet. For diagnostics.
    public func composition(of pose: CameraPose, aspect: Double) -> (filled: Double, blocked: Double, film: Double) {
        let picture = ViewScout(world: self, aspect: aspect).picture(from: pose.position, toward: pose.position + pose.focusDistance * pose.forward, fovY: pose.fovY)
        return (picture.filled, picture.blocked, picture.film)
    }
}
