import MorphoCamera
import MorphoCore
import simd

/// A place to look from, found in the organism itself. The stand-in for the director.
enum StillPose {
    /// The whole body.
    case whole
    /// The n-th largest of the limbs that spring from the first one.
    case limb(Int)
    /// The n-th largest limb of the third generation.
    case branch(Int)
    /// The n-th stoutest of all fine curled tips.
    case micro(Int)
    /// The limb whose end reaches n-th furthest out into empty space, with the body cut off by the frame.
    case reach(Int)
    /// The base of the n-th stoutest limb.
    case junction(Int)
    /// The base of the limb with this ID.
    case base(BranchID)
    /// Eye, target, and field of view in degrees.
    case fixed(SIMD3<Double>, SIMD3<Double>, Double)

    /// Diameter of the lens as a share of the distance in focus. The same share gives the same blur at every scale.
    private static let lens = 0.016

    /// Toward the key light in the world: from above, and to the left of the front. A view that would have
    /// it in its face names one of its own, which is as near as can be. Films keep that of their first frame.
    static func light(for view: CameraPose) -> SIMD3<Double> {
        let usual = simd_normalize(SIMD3(-0.55, 0.72, 0.42)), back = -simd_normalize(view.forward)
        return simd_normalize(usual + max(0.2 - simd_dot(usual, back), 0) * back)
    }

    static let names = "whole | limb[:N] | branch[:N] | micro[:N] | reach[:N] | junction[:N] | base:ID | x,y,z,targetX,targetY,targetZ[,degrees]"

    init?(_ text: String) {
        let numbers = text.split(separator: ",").compactMap { Double($0) }
        if numbers.count == 6 || numbers.count == 7, numbers.allSatisfy(\.isFinite) {
            let eye = SIMD3(numbers[0], numbers[1], numbers[2]), target = SIMD3(numbers[3], numbers[4], numbers[5])
            let degrees = numbers.count == 7 ? numbers[6] : 35
            guard eye != target, degrees > 0, degrees < 170 else { return nil }
            self = .fixed(eye, target, degrees)
            return
        }
        let parts = text.split(separator: ":")
        guard let name = parts.first, parts.count <= 2, let n = parts.count == 2 ? Int(parts[1]) : 0, n >= 0 else { return nil }
        switch name {
        case "whole": self = .whole
        case "limb": self = .limb(n)
        case "branch": self = .branch(n)
        case "micro": self = .micro(n)
        case "reach": self = .reach(n)
        case "junction": self = .junction(n)
        case "base": self = .base(n)
        default: return nil
        }
    }

    func pose(in organism: Organism, aspect: Double) -> CameraPose {
        switch self {
        case .whole:
            return Self.surrounding(organism.branches.flatMap { Self.samples(of: $0) }, from: SIMD3(0.35, 0.2, 1), aspect: aspect)
        case .limb(let n):
            let limb = Self.pick(n, organism.branches.filter { $0.generation == 1 }, organism) { $0.radius * $0.length }
            return Self.clearView(of: Self.samples(of: limb), size: 1.15, in: organism, aspect: aspect)
        case .branch(let n):
            let limb = Self.pick(n, organism.branches.filter { $0.generation == 3 }, organism) { $0.radius * $0.length }
            return Self.clearView(of: Self.samples(of: limb), size: 1, in: organism, aspect: aspect)
        case .micro(let n):
            let limb = Self.pick(n, organism.branches.filter { $0.scale < 0.3 && $0.isLiving && $0.state == .dormant }, organism) { $0.radius }
            let end = Self.samples(of: limb, from: 0.8)
            return Self.clearView(of: end, size: 1.3, in: organism, aspect: aspect)
        case .reach(let n):
            let places = organism.branches.map { $0.sample(at: 0).position }, center = places.reduce(.zero, +) / Double(places.count)
            let limb = Self.pick(n, organism.branches.filter { $0.generation >= 1 && $0.length > 6 * $0.radius && $0.radius > 0.1 }, organism) {
                simd_distance($0.sample(at: $0.length).position, center) * $0.radius.squareRoot()
            }
            return Self.clearView(of: Self.samples(of: limb, from: 0.35), size: 0.95, in: organism, aspect: aspect)
        case .junction(let n):
            let limb = Self.pick(n, organism.branches.filter { $0.parent != nil && $0.length > 3 * $0.radius }, organism) { $0.radius }
            return Self.base(of: limb, in: organism, aspect: aspect)
        case .base(let id):
            guard let limb = organism.branch(id: id), limb.parent != nil else { return StillPose.whole.pose(in: organism, aspect: aspect) }
            return Self.base(of: limb, in: organism, aspect: aspect)
        case .fixed(let eye, let target, let degrees):
            return Self.pose(from: eye, to: target, degrees: degrees)
        }
    }

    private static func base(of limb: Branch, in organism: Organism, aspect: Double) -> CameraPose {
        let parent = organism.branch(id: limb.parent!)!
        let size = parent.tissueRadius(at: limb.attachS) + limb.radius
        let points = [limb.sample(at: 0), limb.sample(at: 1.3 * size), parent.sample(at: limb.attachS - size),
                      parent.sample(at: limb.attachS + size)]
        return clearView(of: points.map(\.position), size: 1.6, in: organism, aspect: aspect)
    }

    private static func pick(_ n: Int, _ limbs: [Branch], _ organism: Organism, by size: (Branch) -> Double) -> Branch {
        guard !limbs.isEmpty else { return organism.root }
        let sorted = limbs.sorted { (size($0), $1.id) > (size($1), $0.id) }
        return sorted[min(n, sorted.count - 1)]
    }

    private static func samples(of branch: Branch, from start: Double = 0) -> [SIMD3<Double>] {
        (0...12).map { branch.sample(at: branch.length * (start + (1 - start) * Double($0) / 12)).position }
    }

    private static func pose(from eye: SIMD3<Double>, to target: SIMD3<Double>, degrees: Double = 35) -> CameraPose {
        CameraPose(position: eye, forward: simd_normalize(target - eye), up: SIMD3(0, 1, 0), fovY: degrees * .pi / 180,
                   focusDistance: simd_distance(eye, target), aperture: lens * simd_distance(eye, target))
    }

    private static func surrounding(_ points: [SIMD3<Double>], from direction: SIMD3<Double>, aspect: Double) -> CameraPose {
        let back = simd_normalize(direction), right = simd_normalize(simd_cross(SIMD3(0, 1, 0), back)), up = simd_cross(back, right)
        let flat = points.map { SIMD3(simd_dot($0, right), simd_dot($0, up), simd_dot($0, back)) }
        let low = flat.reduce(flat[0]) { simd_min($0, $1) }, high = flat.reduce(flat[0]) { simd_max($0, $1) }
        let middle = (low + high) / 2
        // As near as every point allows.
        let distance = flat.map { point in
            point.z + 1.12 * max(abs(point.y - middle.y), abs(point.x - middle.x) / aspect) / tan(35 * .pi / 360)
        }.max()!
        let target = middle.x * right + middle.y * up + middle.z * back
        return pose(from: middle.x * right + middle.y * up + distance * back, to: target)
    }

    /// From the side with the freest view, among directions spread evenly over the sphere.
    private static func clearView(of points: [SIMD3<Double>], size: Double, in organism: Organism, aspect: Double) -> CameraPose {
        let center = points.reduce(.zero, +) / Double(points.count)
        let radius = points.map { simd_distance($0, center) }.max()! * size
        let distance = radius / tan(35 * .pi / 360) * 1.1
        var best = (pose: pose(from: center + SIMD3(0, 0, distance), to: center), value: -Double.infinity)
        for index in 0..<40 {
            let y = 0.75 * (1 - 2 * (Double(index) + 0.5) / 40), angle = Double(index) * Golden.goldenAngle
            let direction = SIMD3((1 - y * y).squareRoot() * cos(angle), y, (1 - y * y).squareRoot() * sin(angle))
            // Broadside on, and with nothing in between.
            let offsets = points.map { $0 - center }
            let breadth = offsets.reduce(0) { $0 + simd_length($1 - simd_dot($1, direction) * direction) }
                / max(offsets.reduce(0) { $0 + simd_length($1) }, 1e-9)
            var clear = 0.0
            for point in points {
                let isFree = (1...12).allSatisfy { step in
                    let place = point + (center + direction * distance - point) * (0.25 + 0.75 * Double(step) / 12)
                    return (organism.nearestSurface(to: place, within: radius)?.distance ?? radius) > 0.02 * distance
                }
                if isFree { clear += 1 }
            }
            let value = 2 * clear / Double(points.count) + breadth
            if value > best.value { best = (pose(from: center + direction * distance, to: center), value) }
        }
        return best.pose
    }
}
