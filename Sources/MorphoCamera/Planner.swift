import Foundation
import MorphoCore
import simd

/// Thinks out the next movement, in small steps so that no frame has to wait: what to do, which
/// region to do it with, from where to see that, how to get there, and how to stay.
struct Planner {
    let world: WorldView
    let scout: ViewScout
    let body: CameraBody
    let memory: CameraMemory
    let grammar: ShotGrammar
    let time: Double
    /// Until when the camera means to stay inside the organism.
    let insideUntil: Double
    let hasBeenInside: Bool

    private static let candidates = 3, directions = 18, webDirections = 40, stays = 10, relaxations = 30, relaxationsAtOnce = 3, tries = 5
    private static let points = 44
    /// What there is to do near by, and not with the young.
    private static let near: [Behaviour] = [.approach, .follow, .traverse, .observe, .microscopic, .discover]

    private var isInside: Bool { time < insideUntil && !hasPassingToSee }
    /// For that it leaves the inside too.
    private var hasPassingToSee: Bool { world.regions.contains { memory.awaits($0) } }
    /// The young are looked at as a whole, from outside: one founder, and what it has borne so far.
    private var seesOnlyTheWhole: Bool { world.isYoung && world.founders == 1 && simd_distance(body.position, world.center) > world.radius }
    /// Whether what is in view is so small that nothing tells how large it is.
    private var isLostInDetail: Bool { body.focusDistance < 0.2 * world.radius }
    /// What is in view now.
    private var gaze: SIMD3<Double> { body.position + body.focusDistance * body.forward }

    func step(_ plan: inout Plan, _ random: inout RandomStream) {
        switch plan.stage {
        case .choose: choose(&plan, &random)
        case .scout: look(&plan, &random)
        case .route: findWay(&plan, &random)
        case .relax: relax(&plan)
        case .stay: settle(&plan, &random)
        case .gaze: compose(&plan)
        case .ready: break
        }
    }

    /// Nothing came of it: another behaviour.
    private func fail(_ plan: inout Plan) {
        plan = Plan(isOrdered: plan.isOrdered, failed: plan.failed + [plan.behaviour], sought: plan.sought)
        // If nothing at all can be done, everything may be tried again, since the camera moves and the organism grows.
        if plan.failed.count > 6 { plan.failed = [] }
    }

    // MARK: What to do, and with what

    private func choose(_ plan: inout Plan, _ random: inout RandomStream) {
        if plan.isOrdered {
            plan.behaviour = plan.failed.count % 2 == 0 ? .reveal : .establish
        } else {
            let fresh = world.regions.filter { ($0.key.kind == .event || $0.isGreatWeb) && memory.visit($0.key) == nil }.reduce(0) { max($0, $1.rarity * $1.openness.squareRoot()) }
            let context = ShotGrammar.Context(time: time, scale: body.focusDistance / world.span, sinceWhole: time - (memory.whole?.time ?? -600),
                                              change: memory.change(of: world), isInside: isInside, hasBeenInside: hasBeenInside, events: fresh,
                                              tips: world.regions.contains { $0.key.kind == .tip } ? 1 : 0)
            plan.behaviour = grammar.choose(context, without: plan.failed + (seesOnlyTheWhole ? Self.near : []), &random)
            if hasPassingToSee, !seesOnlyTheWhole, !plan.failed.contains(.observe) { plan.behaviour = .observe }
            let awaited = plan.behaviour == .observe ? world.regions.filter { memory.awaits($0) }.map(\.key) : []
            if !awaited.isEmpty { plan.sought = awaited }
        }
        let behaviour = plan.behaviour, model = InterestModel(world: world, memory: memory, time: time)
        let near: (SIMD3<Double>, Double)?
        switch behaviour {
        case .microscopic: near = (gaze, 0.16 * world.radius)
        case .follow, .observe: near = (gaze, 0.5 * world.radius)
        case .approach where body.focusDistance < 0.6 * world.radius: near = (gaze, 0.5 * world.radius)
        case .traverse where isInside: near = (gaze, 0.6 * world.radius)
        default: near = nil
        }
        let toEye = simd_normalize(body.position - world.center + SIMD3(1e-9, 0, 0))
        var found: [Plan.Candidate] = []
        let isInside = self.isInside
        for region in world.regions where !plan.isOrdered && !seesOnlyTheWhole || region.key.kind == .body {
            var interest = model.interest(in: region, for: behaviour, near: near)
            guard interest.value > 0 else { continue }
            let offset = (region.stand ?? region.center) - world.center, isCentral = simd_length(offset) < 0.65 * world.radius
            if isInside, !isCentral { continue }
            if behaviour == .circumnavigate, region.key.kind == .limb {
                // Something on the far side.
                guard region.radius > 0.2 * world.radius, simd_dot(offset, toEye) < 0.1 * world.radius else { continue }
            }
            if behaviour == .traverse, simd_distance(region.center, body.position) < 0.35 * world.radius { interest.value *= 0.3 }
            if region.key.kind == .limb, isInside, region.radius > 0.5 * world.radius { continue }
            if region.key.kind == .body {
                interest.reason = memory.change(of: world) > 0.35 ? "it has changed as a whole" : hasBeenInside ? "after a long stay inside" : "to see it as a whole again"
            }
            interest.value *= exp(0.35 * random.gaussian())
            if behaviour == .observe, memory.awaits(region) { interest.value += 100 }
            found.append(.init(key: region.key, interest: interest.value, reason: interest.reason, size: size(of: region, for: behaviour, &random), turn: random.range(0, 2 * .pi)))
        }
        guard !found.isEmpty else { return fail(&plan) }
        found.sort { ($0.interest, $1.key) > ($1.interest, $0.key) }
        plan.candidates = Array(found.prefix(Self.candidates))
        switch behaviour {
        case .establish, .reveal: plan.fovY = random.range(0.54, 0.64)
        case .traverse: plan.fovY = random.range(0.72, 0.86)
        case .microscopic: plan.fovY = random.range(0.46, 0.60)
        default: plan.fovY = random.range(0.56, 0.72)
        }
        (plan.stage, plan.index, plan.at) = (.scout, 0, 0)
    }

    private func size(of region: Region, for behaviour: Behaviour, _ random: inout RandomStream) -> Double {
        switch region.key.kind {
        // Here it is the share of the picture that the body fills: beyond 1 it runs past the frame.
        case .body: return behaviour == .establish ? random.range(1.0, 1.3) : random.range(1.0, 1.4)
        case .limb: return random.range(0.6, 0.95)
        case .joint: return random.range(1.1, 1.7)
        // Through a row of sheets one looks from near, so that the first is a window.
        case .fan: return region.layers > 1 ? random.range(0.55, 0.9) : random.range(0.95, 1.4)
        case .web:
            // A great web first in its place in the body, see docs/MEMBRANES.md. The stay then goes nearer.
            return region.isGreatWeb ? min(max(random.range(0.36, 0.5) * world.radius / region.radius, 1), 2) : random.range(1, 1.5)
        case .tip: return behaviour == .microscopic ? random.range(1.0, 1.5) : random.range(1.8, 3)
        case .curl: return random.range(1.0, 1.6)
        case .margin: return random.range(0.9, 1.6)
        case .skin: return random.range(1.1, 1.8)
        case .event: return random.range(1.7, 2.7)
        case .coil: return random.range(0.8, 1.3)
        case .vault: return 1
        }
    }

    /// What was asked for is all in the picture, with room for what grows meanwhile and for the last wavering of the gaze.
    static func wholeView(of world: WorldView, aspect: Double, fovY: Double) -> WholeView { WholeView(world: world, aspect: aspect, fovY: fovY, share: 0.82) }

    /// Nil for what is not worth showing. But what was asked for is shown, even if a narrow window needs it to be far off, in the haze.
    private func value(of region: Region, from eye: SIMD3<Double>, toward subject: SIMD3<Double>, wish: ViewScout.Wish, in plan: Plan) -> Double? {
        scout.value(of: region, from: eye, toward: subject, wish: wish) ?? (plan.isOrdered ? 0.1 * world.radius / max(simd_distance(eye, subject), world.radius) : nil)
    }

    // MARK: From where

    private func look(_ plan: inout Plan, _ random: inout RandomStream) {
        let at = plan.at, step = plan.index
        guard at < plan.candidates.count else {
            guard !plan.options.isEmpty else { return fail(&plan) }
            (plan.stage, plan.index) = (.route, 0)
            return
        }
        let candidate = plan.candidates[at], region = world.region(candidate.key), count = region?.isGreatWeb == true ? Self.webDirections : Self.directions
        plan.index += 1
        if region == nil || plan.index >= count { (plan.at, plan.index) = (at + 1, 0) }
        guard let region else { return }
        var direction = evenDirection(step, of: count, turned: candidate.turn)
        if region.isGreatWeb, step < count / 2, let normal = region.normal {
            // Limbs hide it from most sides. First from before and behind it, somewhat aslant.
            let side = perpendicular(to: normal), around = Double(step / 2) * 2.399963 + candidate.turn, aslant = 0.35 + 0.75 * Double(step / 2) / Double(count / 4)
            direction = (step % 2 == 0 ? 1 : -1) * cos(aslant) * normal + sin(aslant) * (cos(around) * side + sin(around) * simd_cross(normal, side))
        }
        if let beyond = region.beyond, region.layers > 1, step < 2 * count / 3 {
            // Along the row in which the sheets stand, from before and behind it.
            let side = perpendicular(to: beyond), around = Double(step / 2) * 2.399963 + candidate.turn, aslant = 0.5 * Double(step / 2) / Double(count / 3)
            direction = (step % 2 == 0 ? 1 : -1) * cos(aslant) * beyond + sin(aslant) * (cos(around) * side + sin(around) * simd_cross(beyond, side))
        }
        if region.key.kind == .coil, let axis = region.normal {
            // From before either end of it, about along its axis.
            let side = perpendicular(to: axis), around = Double(step / 2) * 2.399963 + candidate.turn, aslant = 0.4 * Double(step / 2) / Double(count / 2)
            direction = (step % 2 == 0 ? 1 : -1) * cos(aslant) * axis + sin(aslant) * (cos(around) * side + sin(around) * simd_cross(axis, side))
        }
        // Never from steeply above or below: near the vertical a picture has no horizon.
        let level = SIMD3(direction.x, 0, direction.z), height = 0.72 * direction.y
        direction = (1 - height * height).squareRoot() * (simd_length(level) > 1e-6 ? simd_normalize(level) : SIMD3(1, 0, 0)) + SIMD3(0, height, 0)
        if region.key.kind == .skin, let out = region.normal, simd_dot(direction, out) < 0 { direction -= 2 * simd_dot(direction, out) * out }
        var view = ViewScout.View(eye: .zero, subject: region.center, value: 0)
        if region.key.kind == .body {
            (view.eye, view.subject) = plan.isOrdered ? Self.wholeView(of: world, aspect: scout.aspect, fovY: plan.fovY).view(from: direction)
                : scout.whole(from: direction, fovY: plan.fovY, share: candidate.size)
        } else if let stand = region.stand {
            // From there or close by.
            view.eye = stand + 0.15 * Double(step) / Double(count) * simd_distance(stand, region.center) * direction
        } else {
            var distance = candidate.size * region.radius / tan(plan.fovY / 2) * (step % 3 == 2 ? 0.72 : 1)
            // From inside things are seen from as near as there is room. But a great web first in its place in the body: the stay goes nearer.
            if isInside, !region.isGreatWeb { distance = min(distance, 0.45 * world.radius) }
            // Nor is a part of a great body looked at from so far that it is all but the whole: it goes in, and what is large runs past the frame.
            // Where the lead passes on it may have to stand back, to see it at all, but no further than where the whole body is seen from.
            if !region.isGreatWeb, !world.isYoung { distance = min(distance, (!region.isPassing ? 0.6 : step % 3 == 0 ? 1.6 : 0.8) * world.radius) }
            view.eye = region.center + max(distance, 0.5) * direction
        }
        let wish = ViewScout.Wish(fovY: plan.fovY, inside: isInside || region.isWithin, last: memory.visit(region.key)?.direction)
        guard var value = value(of: region, from: view.eye, toward: view.subject, wish: wish, in: plan) else { return }

        // How it lies to where the camera is now.
        let center = world.center, from = simd_normalize(body.position - center + SIMD3(1e-9, 0, 0)), to = simd_normalize(view.eye - center + SIMD3(1e-9, 0, 0))
        let around = acos(min(max(simd_dot(from, to), -1), 1))
        switch plan.behaviour {
        case .circumnavigate:
            guard around > 1.45 else { return }
            value *= 0.7 + 0.5 * memory.isUnseen(side: to, at: time)
        case .reveal:
            value *= 1.15 - 0.35 * around / .pi
            // Out of something small it draws back so that this stays in sight, and turns out to be a bud on the whole.
            if isLostInDetail, world.tree.sees(gaze, from: view.eye, short: 0.5 * body.focusDistance + 0.1) { value *= 1.5 }
        case .establish: value *= 0.8 + 0.4 * memory.isUnseen(side: to, at: time) - 0.15 * around / .pi
        case .traverse: value *= 0.75 + 0.35 * around / .pi
        default:
            let here = simd_normalize(body.position - region.center + SIMD3(1e-9, 0, 0))
            value *= 1.1 - 0.3 * acos(min(max(simd_dot(here, direction), -1), 1)) / .pi
        }
        view.value = value * pow(candidate.interest, 0.35)
        let place = plan.options.firstIndex { $0.view.value < view.value } ?? plan.options.count
        plan.options.insert(.init(candidate: at, view: view), at: place)
        if plan.options.count > Self.tries { plan.options.removeLast() }
    }

    // MARK: How to get there

    private func clearance(at point: SIMD3<Double>) -> Double { world.tree.nearest(to: point, within: world.radius)?.distance ?? world.radius }

    private func nextOption(_ plan: inout Plan) {
        plan.options.removeFirst()
        if plan.options.isEmpty { fail(&plan) } else { (plan.stage, plan.index) = (.route, 0) }
    }

    private func findWay(_ plan: inout Plan, _ random: inout RandomStream) {
        let end = plan.options[0].view.eye, least = world.roadmap.least
        // Tissue may have closed in on it so far that no way could begin here. Then it first gets out of that.
        let isCramped = clearance(at: body.position) < 0.25 * least, start = isCramped ? outlet() ?? body.position : body.position
        plan.outlet = start == body.position ? 0 : simd_distance(start, body.position)
        plan.ends = SIMD2(max(clearance(at: start), 0.02), clearance(at: end))
        plan.berth = 1.6 * least
        let need = (0.8 * plan.ends.x, 0.8 * plan.ends.y), way = end - start, length = simd_length(way)
        var points: [SIMD3<Double>]?
        switch plan.behaviour {
        case .circumnavigate: points = arc(from: start, to: end, &random)
        case .traverse: points = passage(from: start, to: end, need: need, &random)
        default: break
        }
        if points == nil, world.tree.clearance(from: start, to: end, enough: min(need.0, need.1, least), within: world.radius) >= min(need.0, need.1, least) {
            // Straight would be dull.
            let side = perpendicular(to: way + SIMD3(1e-9, 0, 0)), angle = random.range(0, 2 * .pi), bow = random.range(0.06, 0.16) * length
            let out = cos(angle) * side + sin(angle) * simd_cross(way / max(length, 1e-9), side)
            points = (0...12).map { start + Double($0) / 12 * way + sin(.pi * Double($0) / 12) * bow * out }
        }
        guard let points = points ?? world.roadmap.route(from: start, to: end, tree: world.tree, clearances: need) else { return nextOption(&plan) }
        plan.route = Route(plan.outlet > 0 ? [body.position] + points : points).resampled(Self.points)
        (plan.stage, plan.index) = (.relax, 0)
    }

    /// The nearest place with room enough that is reached straight and without touching tissue. What only might grow, and
    /// the margins that it keeps otherwise, do not count on this short way.
    private func outlet() -> SIMD3<Double>? {
        let from = body.position, wanted = 0.6 * world.roadmap.least
        for step in 1...10 {
            let reach = 0.5 * wanted * pow(1.45, Double(step))
            var best: (room: Double, place: SIMD3<Double>)?
            for index in 0..<26 {
                let way = evenDirection(index, of: 26, turned: Double(step)), place = from + reach * way, room = clearance(at: place)
                guard room >= wanted, room > best?.room ?? 0, isBare(from: from, to: place) else { continue }
                best = (room, place)
            }
            if let best { return best.place }
        }
        return nil
    }

    private func isBare(from: SIMD3<Double>, to: SIMD3<Double>) -> Bool {
        let length = simd_distance(from, to), count = max(Int(length / 0.04), 4)
        let start = world.tree.nearest(to: from, within: 1, padded: false)?.distance ?? 1, enough = min(0.7 * start, 0.05)
        return length == 0 || (0...count).allSatisfy { step in
            world.tree.nearest(to: from + Double(step) / Double(count) * (to - from), within: 1, padded: false)?.distance ?? 1 >= enough
        }
    }

    /// Around the body, by 90 to 240 degrees.
    private func arc(from start: SIMD3<Double>, to end: SIMD3<Double>, _ random: inout RandomStream) -> [SIMD3<Double>] {
        let center = world.center, a = start - center, b = end - center, (near, far) = (max(simd_length(a), 1e-6), max(simd_length(b), 1e-6))
        var axis = simd_cross(a, b), angle = atan2(simd_length(axis), simd_dot(a, b))
        axis = simd_length(axis) > 1e-6 * near * far ? simd_normalize(axis) : perpendicular(to: a)
        // Now and then the longer way.
        if angle > 2.2, random.unit() < 0.4 { (axis, angle) = (-axis, 2 * .pi - angle) }
        let orbit = random.range(1.35, 1.75) * world.radius
        return (0...24).map { step in
            let t = Double(step) / 24, height = sin(.pi * t)
            let radius = exp(log(near) * (1 - t) + log(far) * t), wide = radius + max(orbit - radius, 0) * pow(height, 0.6)
            return center + simd_quatd(angle: angle * t, axis: axis).act(a / near) * wide
        }
    }

    /// Through the inside of the body.
    private func passage(from start: SIMD3<Double>, to end: SIMD3<Double>, need: (Double, Double), _ random: inout RandomStream) -> [SIMD3<Double>]? {
        let places = world.roadmap.places
        let inner = places.indices.filter { index in
            places[index].enclosure > 0.4 && simd_distance(places[index].position, start) > 0.15 * world.radius
                && simd_distance(places[index].position, end) > 0.15 * world.radius
        }.map { index -> (Double, Int) in
            let place = places[index], detour = simd_distance(place.position, start) + simd_distance(place.position, end)
            return ((place.enclosure + 4 * place.clearance / world.radius) * random.range(0.7, 1.3) / (1 + detour / (2 * world.radius)), index)
        }.sorted { $0 > $1 }
        for (_, index) in inner.prefix(3) {
            let via = places[index].position, room = places[index].clearance
            if let one = world.roadmap.route(from: start, to: via, tree: world.tree, clearances: (need.0, room), inward: 1.5),
               let two = world.roadmap.route(from: via, to: end, tree: world.tree, clearances: (room, need.1), inward: 1.5) {
                return one + two.dropFirst()
            }
        }
        return nil
    }

    private func relax(_ plan: inout Plan) {
        for _ in 0..<Self.relaxationsAtOnce { plan.route.relax(in: world.tree, berth: plan.berth, ends: (plan.ends.x, plan.ends.y)) }
        plan.index += Self.relaxationsAtOnce
        guard plan.index >= Self.relaxations else { return }
        let enough = min(0.35 * world.roadmap.least, 0.5 * plan.ends.x, 0.5 * plan.ends.y)
        var (out, free) = ([body.position], plan.route.points[...])
        if plan.outlet > 0 {
            // Up to where it is out, only what is there counts.
            while let next = free.first, simd_distance(next, body.position) < plan.outlet || clearance(at: next) < enough, free.count > 2 { out.append(free.removeFirst()) }
            guard out.count < Self.points / 2, zip(out, out.dropFirst()).allSatisfy({ isBare(from: $0, to: $1) }) else { return nextOption(&plan) }
        }
        guard Route(Array(free)).clearance(in: world.tree, enough: enough) >= enough else { return nextOption(&plan) }
        (plan.stage, plan.index, plan.stayValue) = (.stay, 0, -1)
        plan.route = plan.route.resampled(Self.points)
    }

    // MARK: How to stay

    /// A slow drift from the view that was chosen to another good one near it.
    private func settle(_ plan: inout Plan, _ random: inout RandomStream) {
        let option = plan.options[0], view = option.view, candidate = plan.candidates[option.candidate]
        guard let region = world.region(candidate.key) else { return fail(&plan) }
        let offset = view.eye - view.subject, distance = max(simd_length(offset), 1e-9), direction = offset / distance
        if let trial = plan.trial {
            // Also half way.
            plan.trial = nil
            let wish = ViewScout.Wish(fovY: plan.fovY, inside: isInside || region.isWithin)
            guard let half = value(of: region, from: trial.points[5], toward: (trial.goal + view.subject) / 2, wish: wish, in: plan) else { return }
            let worth = trial.value + 0.5 * half
            if worth > plan.stayValue { (plan.stay, plan.stayGaze, plan.stayValue) = (trial.points, trial.goal, worth) }
            return
        }
        if plan.index < Self.stays {
            let isBody = region.key.kind == .body
            // Less and less, in case there is no room.
            let modest = 1 - 0.75 * Double(plan.index) / Double(Self.stays - 1)
            let turn = (isBody ? random.range(0.5, 1.15) : region.key.kind.isSmall ? random.range(0.35, 0.8) : random.range(0.35, 0.85)) * modest
            let nearer = exp((isBody ? random.range(-0.15, 0.1) : random.range(-0.45, 0.2)) * modest)
            // Mostly around the vertical: that is how depth shows.
            let side = simd_normalize(SIMD3(random.gaussian() * 0.35, random.unit() < 0.5 ? 1 : -1, random.gaussian() * 0.35))
            var goal = view.subject
            if [.limb, .joint, .fan].contains(region.key.kind) {
                // Along it, a part of the way.
                let sample = region.samples[Int(random.unit() * Double(region.samples.count)) % region.samples.count]
                goal += 0.5 * modest * (sample - view.subject)
            }
            let whole = plan.isOrdered ? Self.wholeView(of: world, aspect: scout.aspect, fovY: plan.fovY) : nil
            // Down the middle of a coil it goes straight on, as far as there is a way, and looks through it.
            let isThrough = region.key.kind == .coil, reach = (Double(plan.index % 2) * 0.6 + 0.9) * (1 - 0.6 * Double(plan.index) / Double(Self.stays - 1))
            if isThrough { goal = view.subject - 1.6 * distance * direction }
            // Beneath a vault it glides on along the hall while the gaze rises, so that the arches pass overhead.
            var glide: SIMD3<Double>?
            if region.foot != nil {
                let level = simd_normalize(SIMD3(-direction.x, 0, -direction.z) + SIMD3(1e-9, 0, 0)), across = SIMD3(-level.z, 0, level.x)
                glide = random.range(0.2, 0.5) * modest * distance * simd_normalize(level + random.range(-0.8, 0.8) * across + SIMD3(0, random.range(-0.2, 0.15), 0))
                goal += glide!
            }
            let points = (0...10).map { step -> SIMD3<Double> in
                let t = Double(step) / 10
                if isThrough { return view.eye - t * reach * distance * direction }
                if let glide { return view.eye + t * glide }
                if let whole {
                    let way = simd_quatd(angle: turn * t, axis: side).act(direction)
                    return view.subject + whole.distance(from: view.subject, to: way) * way
                }
                return view.subject + t * (goal - view.subject) + simd_quatd(angle: turn * t, axis: side).act(direction) * distance * pow(nearer, t)
            }
            plan.index += 1
            // Through a curl it goes as far in as there is room for the eye at all.
            // How much it moves counts: around its subject, or as far into a curl or along a hall as may be.
            let movement = isThrough ? 0.5 * reach : glide.map { 1.2 * simd_length($0) / distance } ?? 0.25 * turn
            let berth = isThrough ? min(0.5 * ViewScout.berth(at: distance), 0.6 * world.roadmap.least, 0.7 * plan.ends.y) : min(0.6 * ViewScout.berth(at: distance), 0.7 * plan.ends.y)
            let route = Route(points)
            guard route.clearance(in: world.tree, enough: berth) >= berth else { return }
            let wish = ViewScout.Wish(fovY: plan.fovY, inside: isInside || region.isWithin)
            guard let value = value(of: region, from: points[10], toward: goal, wish: wish, in: plan), value + 0.55 + movement > plan.stayValue else { return }
            plan.trial = .init(points: points, goal: goal, value: value + movement)
            return
        }
        guard !plan.stay.isEmpty else { return nextOption(&plan) }

        var stayTime: Double
        switch plan.behaviour {
        case .establish: stayTime = random.range(18, 32)
        case .approach: stayTime = random.range(24, 48)
        case .follow: stayTime = random.range(34, 62)
        case .traverse: stayTime = random.range(14, 30)
        case .observe: stayTime = random.range(28, 48)
        case .microscopic: stayTime = random.range(36, 64)
        case .reveal: stayTime = random.range(14, 26)
        case .circumnavigate, .discover: stayTime = random.range(16, 34)
        }
        let isGreatWeb = region.isGreatWeb
        // Time to go nearer to it.
        if isGreatWeb { stayTime = max(1.6 * stayTime, 42) }
        if region.isWithin { stayTime *= 1.9 }
        let isVault = region.foot != nil
        if isVault { stayTime = random.range(44, 72) }
        // Where there is little room to move, it does not stay so long that all seems to stand still.
        // At a great web it moves all the same: nearer.
        if !isGreatWeb { stayTime = min(stayTime, (isVault ? 1.25 : 1) * Shot.longestStay(on: Route(plan.stay), at: distance)) }
        let pace: Double
        switch plan.behaviour {
        case .establish, .circumnavigate: pace = 0.06
        case .traverse: pace = 0.09
        default: pace = 0.085
        }
        let isSheet = [.fan, .web, .margin].contains(region.key.kind)
        var place = SIMD2(random.range(0.08, 0.3) * (random.unit() < 0.5 ? 1 : -1), random.range(-0.12, 0.12))
        // So that not all of the picture hangs on one side of it, beside empty water.
        let first = region.foot.map { scout.firstGaze(from: view.eye, along: $0 - region.stand!, risingTo: view.subject, fovY: 0.9) } ?? view.subject, mass = scout.picture(from: view.eye, toward: first, fovY: plan.fovY).mass
        place = plan.isOrdered ? .zero : 0.5 * place - Self.balance(of: mass)
        plan.shot = Shot(behaviour: plan.behaviour, key: region.key, limb: region.limb, what: Self.words(for: region), why: candidate.reason,
                         travel: plan.route, stay: Route(plan.stay), pace: pace * random.range(0.85, 1.15), stayTime: stayTime,
                         gazeFrom: gaze, gaze: first, gazeEnd: plan.stayGaze, fovY: isVault ? 0.9 : plan.fovY,
                         bank: region.key.kind == .body ? 0 : random.range(-0.10, 0.10), place: isVault ? SIMD2(0.5 * place.x, 0) : place,
                         // Beneath a vault it looks up against the light: the arches stand dark, and what shines in them is seen.
                         lightFloor: isVault || region.layers > 1 ? -0.25 : isSheet ? random.range(-0.25, 0.1) : 0.15, anchor: region.center, bodyRadius: world.radius,
                         berth: 0.8 * plan.berth, stayBerth: 0.5 * min(ViewScout.berth(at: distance), plan.ends.y),
                         isRare: isGreatWeb || (region.event.map { RegionFinder.weight(of: $0) } ?? 0) > 0.85)
        if plan.isOrdered { plan.shot?.isOrdered = true }
        if region.key.kind == .tip, let tip = world.tip(of: region.limb) {
            plan.shot?.tipOffset = region.center - tip
            plan.shot?.children = world.children(of: region.limb)
        }
        (plan.stage, plan.index, plan.glances) = (.gaze, 0, [])
    }

    /// By how much what is in view on the whole stands off the middle, in half heights, as far as that is to be made good.
    static func balance(of mass: SIMD2<Double>) -> SIMD2<Double> { SIMD2(min(max(1.1 * mass.x, -0.45), 0.45), min(max(0.5 * mass.y, -0.2), 0.2)) }

    // MARK: Where to look on the way

    private static let glances = 9

    /// Looks one way after another at one place after another along the way, and at last chooses among what was seen there.
    private func compose(_ plan: inout Plan) {
        guard let shot = plan.shot else { return fail(&plan) }
        let last = Self.glances - 1
        if plan.glances.isEmpty {
            let end = shot.gaze - shot.travel.place(at: shot.travel.length).point
            plan.glances = [[.init(look: SIMD4(body.forward, log(body.focusDistance)), worth: 0)],
                            [.init(look: SIMD4(simd_normalize(end + SIMD3(1e-9, 0, 0)), log(max(simd_length(end), 1e-3))), worth: 0)]]
            (plan.index, plan.sums, plan.nextSums, plan.before) = (0, [0], [], [[]])
            return
        }
        if plan.glances.count <= last {
            glance(&plan, shot, at: plan.glances.count - 1)
        } else if plan.before.count <= last {
            connect(&plan, shot)
        } else {
            var index = plan.before[last - 1][0], looks = [plan.glances[last][0].look]
            for step in (0..<last).reversed() {
                looks.append(plan.glances[step][index].look)
                if step > 0 { index = plan.before[step - 1][index] }
            }
            plan.shot?.looks = looks.reversed()
            plan.stage = .ready
        }
    }

    /// Where it is when so much of the way has gone by, as it feels.
    private static func eye(at sense: Double, on shot: Shot, from focus: Double) -> SIMD3<Double> {
        let end = shot.travel.place(at: shot.travel.length).point
        return shot.travel.place(at: Shot.place(at: sense, length: shot.travel.length, from: focus, to: max(simd_distance(end, shot.gaze), 1e-3))).point
    }

    /// One look from a place on the way. The last of `glances` is always the end of the way.
    private func glance(_ plan: inout Plan, _ shot: Shot, at station: Int) {
        let progress = Double(station) / Double(Self.glances - 1)
        func place(_ progress: Double) -> SIMD3<Double> { Self.eye(at: progress, on: shot, from: body.focusDistance) }
        let eye = place(progress)
        let toSubject = shot.gaze - eye, distance = max(simd_length(toSubject), 1e-6), subject = toSubject / distance
        let from = simd_normalize(shot.gazeFrom - eye), ahead = simd_normalize(place(min(progress + 0.25, 1)) - eye + 1e-6 * subject)
        let inward = simd_normalize(world.center - eye + 1e-6 * subject)
        let mixed = turned(from, toward: subject, by: smooth(progress / 0.62))
        let ways: [(way: SIMD3<Double>, liking: Double)] = [
            // Back to what it leaves, too.
            (mixed, 0.25), (from, (shot.behaviour == .reveal && isLostInDetail ? 1.1 : 0.45) * (1 - progress)), (subject, 0.15 + 0.6 * progress), (ahead, shot.behaviour == .traverse ? 0.5 : 0),
            (turned(ahead, toward: subject, by: 0.5), 0.1), (inward, 0), (turned(mixed, toward: inward, by: 0.4), 0.1), (turned(ahead, toward: inward, by: 0.5), 0.05),
            // Or past what is right above or below.
            (Self.flat(subject), 0.1 + 0.4 * progress), (Self.flat(inward), 0),
        ]
        let (way, liking) = ways[plan.index]
        let scale = min(distance, body.focusDistance * pow(distance / body.focusDistance, progress))
        let picture = scout.picture(from: eye, toward: eye + max(distance, 0.3 * scale) * way, fovY: plan.fovY, columns: 10, rows: 6, depths: 0.3 * scale...5 * scale)
        func above(_ x: Double, _ low: Double, _ high: Double) -> Double { min(max((x - low) / (high - low), 0), 1) }
        // Neither empty water nor a wall.
        var worth = liking + 1.3 * above(picture.clear, 0, 0.08) + 1.5 * above(picture.clear, 0.04, 0.25) - 0.9 * above(picture.filled, 0.75, 1)
        worth += 0.35 * picture.layers + 0.3 * min(picture.light / 0.5, 1) - 1.6 * above(picture.blocked, 0.1, 0.4) - 2.5 * above(abs(way.y), 0.55, 0.85)
        worth -= 0.9 * max(abs(picture.mass.x) - 0.15, 0)
        let depth = simd_dot(way, subject) > 0.97 ? log(distance) : picture.depth ?? log(scale)
        plan.seen.append(.init(look: SIMD4(way, min(max(depth, log(scale) - 1.2), log(scale) + 1.6)), worth: worth))
        plan.index += 1
        if plan.index == ways.count {
            plan.glances.insert(plan.seen, at: plan.glances.count - 1)
            (plan.seen, plan.index) = ([], 0)
        }
    }

    /// The same direction, if need be nearer to the level.
    private static func flat(_ way: SIMD3<Double>) -> SIMD3<Double> {
        let y = min(max(way.y, -0.75), 0.75), across = max((way.x * way.x + way.z * way.z).squareRoot(), 1e-9), share = (1 - y * y).squareRoot() / across
        return abs(way.y) > 0.75 ? simd_normalize(SIMD3(way.x * share, y, way.z * share + 1e-9)) : way
    }

    /// The best row of looks that leads to one of them, each not far from the one before.
    private func connect(_ plan: inout Plan, _ shot: Shot) {
        let step = plan.before.count - 1, next = plan.glances[step + 1], glance = next[plan.nextSums.count]
        let eye = Self.eye(at: (Double(step) + 0.5) / Double(Self.glances - 1), on: shot, from: body.focusDistance)
        var best = (-Double.infinity, 0)
        for (index, old) in plan.glances[step].enumerated() {
            let turn = acos(min(max(simd_dot(old.way, glance.way), -1), 1)), change = glance.look.w - old.look.w
            var sum = plan.sums[index] - 1.4 * turn * turn - 0.12 * change * change
            guard sum > best.0 else { continue }
            // Nor by way of the vertical, nor of empty water.
            let middle = turned(old.way, toward: glance.way, by: 0.5)
            sum -= 8 * max(abs(middle.y) - 0.7, 0)
            // Between steep looks to different sides it would have to come up to the level, and lose all from view meanwhile.
            let across = abs(remainder(atan2(old.look.x, old.look.z) - atan2(glance.look.x, glance.look.z), 2 * .pi))
            sum -= 3 * smooth((across - 0.5) / 1) * smooth((max(abs(old.look.y), abs(glance.look.y)) - 0.6) / 0.3)
            if turn > 0.35 { sum -= 2.2 * water(from: eye, along: middle, fovY: plan.fovY, within: 3.5 * exp((old.look.w + glance.look.w) / 2)) }
            if sum > best.0 { best = (sum, index) }
        }
        plan.nextSums.append(best.0 + glance.worth)
        plan.before[step].append(best.1)
        guard plan.nextSums.count == next.count else { return }
        (plan.sums, plan.nextSums) = (plan.nextSums, [])
        plan.before.append([])
    }

    /// Whether there is nothing to see that way: the share of a few rays that meet nothing, above a half.
    private func water(from eye: SIMD3<Double>, along way: SIMD3<Double>, fovY: Double, within reach: Double) -> Double {
        let side = perpendicular(to: way), other = simd_cross(way, side), half = 0.8 * tan(fovY / 2)
        let met = (0..<6).reduce(0) { sum, index in
            let angle = Double(index) * .pi / 3, ray = simd_normalize(way + half * (cos(angle) * side + sin(angle) * other))
            let hits = world.tree.cast(from: eye, along: ray, within: reach)
            return sum + (hits.limb == nil && hits.sheet == nil ? 0 : 1)
        }
        return max(1 - Double(met) / 3, 0)
    }

    static func words(for region: Region) -> String {
        let limb = "limb \(region.limb)"
        switch region.key.kind {
        case .body: return "the whole organism"
        case .limb: return limb
        case .tip: return "the tip of \(limb)"
        case .joint: return "the base of \(limb)"
        case .fan: return "fan \(region.key.id) on \(limb)"
        case .web: return "web \(region.key.id) at \(limb)"
        case .curl: return "the curl of \(limb)"
        case .margin: return "the margin of fan \(region.key.id) on \(limb)"
        case .skin: return "the skin of \(limb)"
        case .event: return region.event.map { "\($0.id) on \(limb)" } ?? limb
        case .coil: return "the inside of the coil of \(limb)"
        case .vault: return "the vault under \(limb)"
        }
    }
}
