import MorphoCamera
import MorphoCore
import MorphoRender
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
    /// The n-th largest fan at the side of a limb, from where most of it is to be seen.
    case fan(Int)
    /// The n-th largest fan that a limb runs out into.
    case end(Int)
    /// The n-th largest web.
    case web(Int)
    /// The margin of the n-th largest fan, from close by.
    case margin(Int)
    /// The n-th largest of the fans born within the last 60 s, and of those that are dying.
    case young(Int), failing(Int)
    /// The tip of the n-th largest growing limb.
    case tip(Int)
    /// The end that withers away from behind, in a life without a centre.
    case rear
    /// The skin of the n-th largest limb half way along, straight from its clearest side, with so many units of the world across the picture.
    case skin(Int, Double)
    /// The middle of the n-th largest fan at the side of a limb, from where most of it is to be seen, with so many units of the world across the picture.
    case film(Int, Double)
    /// The bud in which the tip of the n-th largest growing limb ends, from the side of the usual light, with so many of its own girths across the picture.
    case bud(Int, Double)
    /// Eye, target, and field of view in degrees.
    case fixed(SIMD3<Double>, SIMD3<Double>, Double)

    /// Diameter of the lens as a share of the distance in focus. The same share gives the same blur at every scale.
    private static let lens = 0.016

    /// Toward the key light in the world: the usual one. A view that would have
    /// it in its face names one of its own, which is as near as can be. Films keep that of their first frame.
    static func light(for view: CameraPose) -> SIMD3<Double> {
        let usual = Renderer.usualLight, back = -simd_normalize(view.forward)
        return simd_normalize(usual + max(0.2 - simd_dot(usual, back), 0) * back)
    }

    static let names = "whole | limb[:N] | branch[:N] | micro[:N] | reach[:N] | junction[:N] | base:ID | fan[:N] | end[:N] | web[:N] | margin[:N] | young[:N] | failing[:N] | tip[:N] | skin:N:WIDTH | film:N:WIDTH | bud:N:GIRTHS | rear | x,y,z,targetX,targetY,targetZ[,degrees]"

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
        if parts.count == 3, ["skin", "film", "bud"].contains(parts[0]), let n = Int(parts[1]), n >= 0, let width = Double(parts[2]), width > 0, width.isFinite {
            self = parts[0] == "skin" ? .skin(n, width) : parts[0] == "film" ? .film(n, width) : .bud(n, width)
            return
        }
        guard let name = parts.first, parts.count <= 2, let n = parts.count == 2 ? Int(parts[1]) : 0, n >= 0 else { return nil }
        switch name {
        case "whole": self = .whole
        case "limb": self = .limb(n)
        case "branch": self = .branch(n)
        case "micro": self = .micro(n)
        case "reach": self = .reach(n)
        case "junction": self = .junction(n)
        case "base": self = .base(n)
        case "fan": self = .fan(n)
        case "end": self = .end(n)
        case "web": self = .web(n)
        case "margin": self = .margin(n)
        case "young": self = .young(n)
        case "failing": self = .failing(n)
        case "tip": self = .tip(n)
        case "rear": self = .rear
        default: return nil
        }
    }

    func pose(in organism: Organism, aspect: Double) -> CameraPose {
        switch self {
        case .whole:
            return Self.surrounding(organism.branches.flatMap { Self.samples(of: $0) }, from: SIMD3(0.35, 0.2, 1), aspect: aspect)
        case .limb(let n):
            let limb = Self.pick(n, organism.branches.filter { Self.order(of: $0, in: organism) == 1 }, organism) { $0.radius * $0.length }
            return Self.clearView(of: Self.samples(of: limb), size: 1.15, in: organism, aspect: aspect)
        case .branch(let n):
            let limb = Self.pick(n, organism.branches.filter { Self.order(of: $0, in: organism) == 3 }, organism) { $0.radius * $0.length }
            return Self.clearView(of: Self.samples(of: limb), size: 1, in: organism, aspect: aspect)
        case .micro(let n):
            let limb = Self.pick(n, organism.branches.filter { $0.scale < 0.3 && $0.isLiving && $0.state == .dormant }, organism) { $0.radius }
            let end = Self.samples(of: limb, from: 0.8)
            return Self.clearView(of: end, size: 1.3, in: organism, aspect: aspect)
        case .reach(let n):
            let places = organism.branches.map { $0.sample(at: 0).position }, center = places.reduce(.zero, +) / Double(places.count)
            let limb = Self.pick(n, organism.branches.filter { $0.forebear != nil && $0.length > 6 * $0.radius && $0.radius > 0.1 }, organism) {
                simd_distance($0.sample(at: $0.length).position, center) * $0.radius.squareRoot()
            }
            return Self.clearView(of: Self.samples(of: limb, from: 0.35), size: 0.95, in: organism, aspect: aspect)
        case .junction(let n):
            let limb = Self.pick(n, organism.branches.filter { $0.parent != nil && $0.length > 3 * $0.radius }, organism) { $0.radius }
            return Self.base(of: limb, in: organism, aspect: aspect)
        case .base(let id):
            guard let limb = organism.branch(id: id), limb.parent != nil else { return StillPose.whole.pose(in: organism, aspect: aspect) }
            return Self.base(of: limb, in: organism, aspect: aspect)
        case .fan(let n), .end(let n), .young(let n), .failing(let n):
            let isWanted: (Fan) -> Bool
            switch self {
            case .end: isWanted = { $0.place == .end }
            case .young: isWanted = { $0.age < 60 }
            case .failing: isWanted = { (0.25...0.75).contains($0.vitality) && $0.age > 100 }
            default: isWanted = { $0.place == .side }
            }
            guard let fan = Self.pickFan(n, organism, isWanted), let limb = organism.branch(id: fan.branch) else { return StillPose.whole.pose(in: organism, aspect: aspect) }
            let points = (0...8).flatMap { u in (0...3).map { fan.point(along: Double(u) / 8, out: Double($0) / 3, on: limb) } }
            return Self.clearView(of: points, size: 1.1, in: organism, aspect: aspect)
        case .margin(let n):
            guard let fan = Self.pickFan(n, organism, { $0.place == .side }), let limb = organism.branch(id: fan.branch) else { return StillPose.whole.pose(in: organism, aspect: aspect) }
            let u = stride(from: 0.0, through: 1, by: 0.05).max { fan.reach(at: $0) < fan.reach(at: $1) }!
            let points = (0...6).flatMap { step in [0.82, 1.0].map { fan.point(along: min(max(u + 0.03 * Double(step - 3), 0), 1), out: $0, on: limb) } }
            return Self.clearView(of: points, size: 1.2, in: organism, aspect: aspect)
        case .web(let n):
            // By how much of it is to be seen between the limbs.
            func ends(_ web: Membrane, _ part: Double) -> (SIMD3<Double>, SIMD3<Double>, Double, Double) {
                let a = organism.branch(id: web.branchA)!, b = organism.branch(id: web.branchB)!, places = web.places(at: part)
                return (a.sample(at: places.a).position, b.sample(at: places.b).position, a.tissueRadius(at: places.a), b.tissueRadius(at: places.b))
            }
            let webs = organism.membranes.map { web -> (Membrane, Double) in
                let (from, to, low, high) = ends(web, 1)
                return (web, max(simd_distance(from, to) - low - high, 0) * web.rangeA.length)
            }.sorted { ($0.1, $1.0.id) > ($1.1, $0.0.id) }
            guard !webs.isEmpty else { return StillPose.whole.pose(in: organism, aspect: aspect) }
            let web = webs[min(n, webs.count - 1)].0
            let points = (2...5).flatMap { step -> [SIMD3<Double>] in
                let (from, to, low, high) = ends(web, Double(step) / 6), width = max(simd_distance(from, to), 1e-9)
                return [0.1, 0.5, 0.9].map { from + (to - from) * (low + (width - low - high) * $0) / width }
            }
            return Self.clearView(of: points, size: 1.7, in: organism, aspect: aspect)
        case .bud(let n, let girths):
            let limb = Self.tip(n, organism), end = limb.sample(at: limb.length).position, girth = 2 * limb.tissueRadius(at: limb.length)
            let ahead = simd_normalize(end - limb.sample(at: max(limb.length - 0.3 * limb.scale, 0)).position), light = Renderer.usualLight
            let side = simd_normalize(simd_cross(ahead, light)), across = simd_cross(side, ahead)
            // A little aside of the light, or there would be no shape to be seen.
            let out = simd_normalize(across + 0.7 * side), target = end + 0.5 * girth * ahead
            return Self.pose(from: target + 0.5 * girths * girth / aspect / tan(35 * .pi / 360) * out, to: target)
        case .tip(let n):
            let limb = Self.tip(n, organism)
            let points = (0...4).map { limb.sample(at: max(limb.length - 1.6 * limb.scale * Double($0) / 4, 0)).position }
                + [limb.sample(at: limb.length).position + simd_normalize(limb.sample(at: limb.length).position - limb.sample(at: max(limb.length - 0.2 * limb.scale, 0)).position) * limb.scale]
            return Self.clearView(of: points, size: 1.3, in: organism, aspect: aspect)
        case .rear:
            let found = organism.branches.filter { $0.parent == nil }.map { ($0, organism.witheringFront(on: $0)) }.filter { $0.1 > -Branch.witheringReach && $0.1 < $0.0.length }
            guard let (limb, front) = found.max(by: { $0.0.radius < $1.0.radius }) else { return StillPose.whole.pose(in: organism, aspect: aspect) }
            return Self.clearView(of: (0...6).map { limb.sample(at: min(max(front, 0) + 2.5 * Double($0), limb.length)).position }, size: 1.1, in: organism, aspect: aspect)
        case .skin(let n, let width):
            let limb = Self.pick(n, organism.branches.filter { $0.length > 6 * $0.radius && $0.isLiving }, organism) { $0.radius * $0.length }
            let here = limb.sample(at: 0.5 * limb.length), radius = limb.tissueRadius(at: 0.5 * limb.length), light = Renderer.usualLight
            let ahead = simd_normalize(limb.sample(at: 0.52 * limb.length).position - here.position)
            func value(_ out: SIMD3<Double>) -> Double {
                // The nearest tissue on the way out, and light from the side.
                let free = (1...24).map { step -> Double in
                    let far = radius + 8 * radius * Double(step) / 24
                    return (organism.nearestSurface(to: here.position + far * out, within: 2 * radius)?.distance ?? 2 * radius) - 0.4 * (far - radius)
                }.min()!
                return min(free / radius, 0.2) + 0.3 * (1 - abs(simd_dot(out, light) - 0.55))
            }
            let side = simd_normalize(simd_cross(ahead, abs(ahead.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0))), other = simd_cross(ahead, side)
            let ways = (0..<48).map { index -> SIMD3<Double> in
                let angle = Double(index) * .pi / 24
                return cos(angle) * side + sin(angle) * other
            }
            let out = ways.max { value($0) < value($1) }!
            let target = here.position + radius * out, distance = 0.5 * width / aspect / tan(35 * .pi / 360)
            return Self.pose(from: target + distance * out, to: target)
        case .film(let n, let width):
            let whole = StillPose.fan(n).pose(in: organism, aspect: aspect)
            guard let fan = Self.pickFan(n, organism, { $0.place == .side }), let limb = organism.branch(id: fan.branch) else { return whole }
            let target = fan.point(along: 0.5, out: 0.5, on: limb), distance = 0.5 * width / aspect / tan(35 * .pi / 360)
            return Self.pose(from: target - distance * whole.forward, to: target)
        case .fixed(let eye, let target, let degrees):
            return Self.pose(from: eye, to: target, degrees: degrees)
        }
    }

    /// How many limbs away it is from the nearest that leads, or from the one that has no parent: in a life with one trunk its generation.
    private static func order(of limb: Branch, in organism: Organism) -> Int {
        var order = 0, limb = limb
        while !limb.isLeading, let mother = limb.parent.flatMap({ organism.branch(id: $0) }) { (order, limb) = (order + 1, mother) }
        return order
    }

    private static func base(of limb: Branch, in organism: Organism, aspect: Double) -> CameraPose {
        let parent = organism.branch(id: limb.parent!)!
        let size = parent.tissueRadius(at: limb.attachS) + limb.radius
        let points = [limb.sample(at: 0), limb.sample(at: 1.3 * size), parent.sample(at: limb.attachS - size),
                      parent.sample(at: limb.attachS + size)]
        return clearView(of: points.map(\.position), size: 1.6, in: organism, aspect: aspect)
    }

    private static func tip(_ n: Int, _ organism: Organism) -> Branch {
        pick(n, organism.branches.filter { [.growing, .exploratory].contains($0.state) && $0.scale > 0.2 && $0.glow > 0.4 }, organism) { $0.scale * $0.glow }
    }

    private static func pick(_ n: Int, _ limbs: [Branch], _ organism: Organism, by size: (Branch) -> Double) -> Branch {
        guard !limbs.isEmpty else { return organism.root }
        let sorted = limbs.sorted { (size($0), $1.id) > (size($1), $0.id) }
        return sorted[min(n, sorted.count - 1)]
    }

    private static func pickFan(_ n: Int, _ organism: Organism, _ isWanted: (Fan) -> Bool) -> Fan? {
        let fans = organism.fans.filter(isWanted).sorted { ($0.reach * $0.root.length, $1.id) > ($1.reach * $1.root.length, $0.id) }
        return fans.isEmpty ? nil : fans[min(n, fans.count - 1)]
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
                    return (organism.nearestSurface(to: place, within: 0.03 * distance)?.distance ?? distance) > 0.02 * distance
                }
                if isFree { clear += 1 }
            }
            let value = 2 * clear / Double(points.count) + breadth
            if value > best.value { best = (pose(from: center + direction * distance, to: center), value) }
        }
        return best.pose
    }
}
