import MorphoCore
import simd

/// Names a web or a fan for good.
struct SheetKey: Hashable, Comparable {
    let isFan: Bool
    let id: Int

    static func < (a: SheetKey, b: SheetKey) -> Bool { a.isFan == b.isFan ? a.id < b.id : b.isFan }
}

/// What has to change for a sheet to be drawn as it is now.
struct SheetUpdate {
    let key: SheetKey
    /// The limbs that bear it; twice the same for a fan.
    let limbs: (BranchID, BranchID)
    /// Without the indices of the limbs.
    var record: SheetRecord
    /// Around all that belongs to it, with its folds and threads.
    var bounds: SheetBounds
}

struct SheetBounds: Equatable {
    var center = SIMD3<Float>.zero
    var reach: Float = 0
}

/// What `SceneBuilder` remembers of a sheet. The organism lets it grow in steps some seconds apart, and
/// reports its condition when that has changed enough. What is drawn goes over gradually from what was shown.
final class SheetForm {
    let key: SheetKey
    private(set) var record = SheetRecord()
    private(set) var limbs: (BranchID, BranchID) = (0, 0)
    /// Around all that belongs to it, and where its pattern is anchored: in the world.
    private var center = SIMD3<Double>.zero, reach: Float = 0, anchor = SIMD3<Double>.zero
    private var growthStart = 0, stateStart = 0
    private var isNew = true

    /// Ticks from one growth of a fan or web to the next, over which it is spread, and those for a change of condition.
    private static let fanEase = 48, webEase = 16, stateEase = 40

    init(_ key: SheetKey) { self.key = key }

    var vitality: Float { record.now.vitality }
    var limbIDs: (BranchID, BranchID) { limbs }

    private func passed(_ start: Int, _ ticks: Float, at tick: Int) -> Float { ticks > 0 ? min(max(Float(tick - start) / ticks, 0), 1) : 1 }

    func update(from fan: Fan, in organism: Organism, previousTick: Int?, origin: SIMD3<Double> = .zero) -> SheetUpdate {
        let limb = organism.branch(id: fan.branch)!, reaches = fan.ribs.map { Float($0.reach) }, tick = organism.tick
        if isNew {
            limbs = (fan.branch, fan.branch)
            record.kind = fan.place == .end ? SheetRecord.end : SheetRecord.side
            record.courses = PerRib { SIMD4(Float(fan.ribs[$0].course.lean), Float(fan.ribs[$0].course.lift), Float(fan.ribs[$0].course.bend.x), Float(fan.ribs[$0].course.bend.y)) }
            record.startA = Float(fan.root.start)
            (record.length, record.lengthBefore) = (Float(fan.root.length), Float(fan.root.length))
            (record.azimuth, record.gauge) = (Float(fan.azimuth), Float(fan.gauge))
            begin(seed: fan.seed, scale: fan.scale, age: fan.age, at: fan.point(along: 0.5, out: 0, on: limb), in: organism)
        }
        let hasGrown = isNew || (0..<Fan.ribCount).contains { record.reaches[$0].y != reaches[$0] }
        if hasGrown {
            let old = record.reaches, t = passed(growthStart, record.growthTicks, at: previousTick ?? tick), isNew = isNew
            // A new one that the observer sees come into being grows from nothing.
            record.reaches = PerRib { SIMD2(isNew ? (previousTick == nil ? reaches[$0] : 0) : old[$0].x + (old[$0].y - old[$0].x) * t, reaches[$0]) }
            setGrowth(Self.fanEase, at: tick, previousTick: previousTick)
            let points = stride(from: 0, through: 12, by: 2).flatMap { u in [0, 0.5, 1].map { fan.point(along: Double(u) / 12, out: $0, on: limb) } }
            // Between points the margin may lie a little further out than the ribs reach.
            enclose(points, margin: 2 * fan.gauge + fan.size + 0.12 * fan.reach)
        }
        takeState(of: SheetState(tension: Float(fan.tension), perforation: Float(fan.perforation), ruffle: Float(fan.ruffle), vitality: Float(fan.vitality) * Self.presence(limbs, in: organism),
                                 tear: Float(fan.tear), thickness: Float(fan.thickness), size: Float(fan.size),
                                 growing: Self.room(fan.ribs.reduce(0) { $0 + $1.reach }, of: organism.config.fanReach * fan.gauge * fan.ribs.reduce(0) { $0 + $1.share })),
                  at: tick, previousTick: previousTick)
        return finish(at: tick, origin: origin)
    }

    func update(from web: Membrane, in organism: Organism, previousTick: Int?, origin: SIMD3<Double> = .zero) -> SheetUpdate {
        let a = organism.branch(id: web.branchA)!, b = organism.branch(id: web.branchB)!, tick = organism.tick
        if isNew {
            limbs = (web.branchA, web.branchB)
            record.kind = web.kind == .frill ? SheetRecord.frill : SheetRecord.web
            (record.startA, record.startB) = (Float(web.rangeA.start), Float(web.rangeB.start))
            // By what never changes, so that it is the same whenever drawing begins.
            record.gauge = Float(max(web.scale, 1e-6) * 1.6)
            begin(seed: web.seed, scale: web.scale, age: web.age, at: a.sample(at: web.rangeA.start).position, in: organism)
        }
        let length = Float(min(web.rangeA.length, web.rangeB.length)), hasGrown = isNew || length != record.length
        if hasGrown {
            let t = passed(growthStart, record.growthTicks, at: previousTick ?? tick)
            record.lengthBefore = isNew ? (previousTick == nil ? length : 0) : record.lengthBefore + (record.length - record.lengthBefore) * t
            record.length = length
            setGrowth(Self.webEase, at: tick, previousTick: previousTick)
            let points = (0...6).flatMap { part -> [SIMD3<Double>] in
                let places = web.places(at: Double(part) / 6)
                return [a.sample(at: places.a).position, b.sample(at: places.b).position]
            }
            enclose(points, margin: 2 * web.size)
        }
        takeState(of: SheetState(tension: Float(web.tension), perforation: Float(web.perforation), ruffle: Float(web.ruffle), vitality: Float(web.vitality) * Self.presence(limbs, in: organism),
                                 tear: Float(web.tear), thickness: Float(web.thickness), size: Float(web.size),
                                 growing: Self.room(web.rangeA.length, of: organism.config.membraneLength * web.scale)),
                  at: tick, previousTick: previousTick)
        return finish(at: tick, origin: origin)
    }

    /// A sheet that has been in the picture until its limb is forgotten goes with that at the very last, as `darkAt` in the shaders has it.
    private static func presence(_ limbs: (BranchID, BranchID), in organism: Organism) -> Float {
        let dusk = max(organism.branch(id: limbs.0)?.dusk ?? 0, organism.branch(id: limbs.1)?.dusk ?? 0), share = Float(min(max((1 - dusk) / 0.08, 0), 1))
        return share * share * (3 - 2 * share)
    }
    static func isFading(_ limbs: (BranchID, BranchID), in organism: Organism) -> Bool { presence(limbs, in: organism) < 1 }

    private func begin(seed: UInt32, scale: Double, age: Double, at place: SIMD3<Double>, in organism: Organism) {
        record.seed = seed
        record.scale = Float(scale)
        anchor = place
        record.bornTick = SceneClock.tick(ofBirth: organism.time - age, timeStep: organism.config.timeStep, now: organism.tick)
    }

    private func enclose(_ points: [SIMD3<Double>], margin: Double) {
        let low = points.reduce(points[0]) { simd_min($0, $1) }, high = points.reduce(points[0]) { simd_max($0, $1) }
        center = (low + high) / 2
        reach = Float(points.reduce(0) { max($0, simd_distance($1, center)) } + margin)
    }

    private func setGrowth(_ ease: Int, at tick: Int, previousTick: Int?) {
        growthStart = previousTick ?? tick
        record.growthTicks = previousTick.map { Float(max(tick - $0, ease)) } ?? 0
    }

    /// How much of its growth a sheet has before it, by its lengths alone: 1 for a young one, and 0 when these are
    /// what they can be. It is the same whenever drawing begins. That many come to rest sooner, the shaders tell by age.
    private static func room(_ length: Double, of full: Double) -> Float {
        let left = min(max((1 - length / max(full, 1e-9)) / 0.3, 0), 1)
        return Float(left * left * (3 - 2 * left))
    }

    private func takeState(of state: SheetState, at tick: Int, previousTick: Int?) {
        if isNew {
            record.before = state
            if previousTick != nil { record.before.vitality = 0 }
        } else {
            record.before = record.before.mixed(with: record.now, passed(stateStart, record.stateTicks, at: previousTick ?? tick))
        }
        record.now = state
        stateStart = previousTick ?? tick
        record.stateTicks = previousTick.map { Float(max(tick - $0, Self.stateEase)) } ?? 0
        isNew = false
    }

    private func finish(at tick: Int, origin: SIMD3<Double>) -> SheetUpdate {
        // What is long over takes no time, for its beginning gets out of reach of the GPU's clock.
        if tick - growthStart >= SceneClock.oldest { (growthStart, record.growthTicks) = (tick, 0) }
        if Int(SceneClock.tick(tick) &- record.bornTick) >= SceneClock.oldest { record.bornTick = SceneClock.tick(tick - SceneClock.oldest) }
        (record.growthTick, record.stateTick) = (SceneClock.tick(growthStart), SceneClock.tick(stateStart))
        record.anchor = NodeStore.origin(near: anchor - origin)
        return SheetUpdate(key: key, limbs: limbs, record: record, bounds: SheetBounds(center: SIMD3<Float>(center - origin), reach: reach))
    }
}
