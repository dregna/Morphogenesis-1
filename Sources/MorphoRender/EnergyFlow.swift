import simd

// Crests of energy run from the root through all limbs. A limb takes over from its host how far they have
// come and how strong they are, and comes into its own over its first stretch. All that comes from the
// host is the same along the whole limb, so it is worked out here, once for a limb and a frame, and the
// shaders add what depends on the place: `flowAt` in `Material.metal` does the same as `LimbFlow.at`.

/// What the shaders need to know about the energy in a limb.
struct LimbFlow: Equatable {
    /// The way from the root to where the limb begins, along the axes; less that of the scene's origin, see `SceneOrigin`.
    var start: Float = 0
    /// Where the limb comes out of its host, as an arc length.
    var exit: Float = 0
    /// How much longer the way along the axes is there than the way that the crests have come through the host.
    var ahead: Float = 0
    /// How much energy the host has there, and how much the limb has further out.
    var power: Float = 0
    var own: Float = 0
    /// Over how long a stretch the one gives way to the other.
    var reach: Float = 1
    /// All power is multiplied by this.
    var fade: Float = 1
    /// The family of the host there and that of the limb, by which living light has its colour, and how well both are. The limb goes over from the one
    /// to the other as with the power.
    var kin: Float = 0
    var ownKin: Float = 0
    var vigor: Float = 0
    var ownVigor: Float = 0
    /// By what share of its girth the limb swells at the height of the deepest breath. 0 if that could not be seen now, which spares the shaders the work.
    var stir: Float = 0
    /// While the limb, or one that it stands on, goes over to another host: how much of its light still comes by the old way, and `ahead`
    /// of that. The crests of both ways are lit meanwhile, the one fading into the other, so that no light races and none goes out.
    var past: Float = 0
    var aheadBefore: Float = 0
    /// Over what length the limb comes into its own count: four times `ahead`, whichever way that is.
    var settling: Float = 0

    /// What a limb adds to the family that it comes from: -0.5 to 0.5, by its seed. As `fractions(scatter(seed, 61)).x - 0.5f` in the shaders.
    static func character(of seed: UInt32) -> Float {
        var h = (seed ^ (61 &* 0x9e37_79b9 &+ 0x7f4a_7c15)) &* 0x85eb_ca6b
        h = (h ^ (h >> 15)) &* 0xc2b2_ae35
        return Float((h ^ (h >> 13)) & 255) / 255 - 0.5
    }

    func family(_ along: Float) -> (kin: Float, vigor: Float) {
        let share = exp(-max(along - exit, 0) / reach)
        return (ownKin + (kin - ownKin) * share, ownVigor + (vigor - ownVigor) * share)
    }

    /// How far crests have come at a place of the limb: by the way they go now, and by that which they went before.
    func ways(_ along: Float) -> (now: Float, before: Float) {
        let share = exp(-max(along - exit, 0) / (settling + 1e-3))
        return (start + along - share * ahead, start + along - share * (past > 0 ? aheadBefore : ahead))
    }

    /// How far they have come there, half way between both while the way changes, and how much energy there is, without `fade`.
    func at(_ along: Float) -> (path: Float, power: Float) {
        let ways = ways(along), since = max(along - exit, 0)
        return (ways.now + (ways.before - ways.now) * past, own + (power - own) * exp(-since / reach))
    }
}

/// How a limb was shown when it changed to another host, and since when.
struct FormerFlow {
    var flow: LimbFlow
    var tick: Int32
}

extension LimbFlow {
    /// Ticks in which a limb goes over to another host. Like those of `LimbLife`.
    static let change: Float = 30

    /// On the way from what was to `self`, of which `t` is over. A limb whose host has withered away beneath it goes over in the
    /// same way: further out both ways are one, so that its light stays as it is.
    func following(_ former: LimbFlow, _ t: Float) -> LimbFlow {
        guard t < 1 else { return self }
        let over = t * t * (3 - 2 * t)
        func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * over }
        var flow = self
        // If its host is under way too, that is taken half way between.
        if past > 0 { flow.ahead = ahead + (aheadBefore - ahead) * past }
        flow.past = 1 - over
        // If it was under way already it is taken as it stood.
        flow.aheadBefore = former.ahead + (former.aheadBefore - former.ahead) * former.past
        (flow.exit, flow.settling) = (mix(former.exit, exit), mix(former.settling, settling))
        flow.power = mix(former.power, power)
        (flow.kin, flow.ownKin, flow.vigor) = (mix(former.kin, kin), mix(former.ownKin, ownKin), mix(former.vigor, vigor))
        flow.fade = mix(former.fade, fade)
        return flow
    }
}

extension NodeStore {
    /// The energy in all limbs at the time of a frame, by their indices. Only with a `look` is it known how far they swell.
    func flows(at frame: FrameUniforms, look: LookUniforms? = nil) -> [LimbFlow] {
        var flows = [LimbFlow](repeating: LimbFlow(), count: indexCount)
        limbs.withUnsafeBufferPointer { limbs in
            for place in fromTheRoot {
                let index = limbs[place].index, host = Int(limbs[place].record.host)
                let isRoot = limbs[place].record.host == LimbRecord.noLimb
                flows[index] = limbs[place].flow(at: frame, on: isRoot ? nil : (flows[host], spacings[host]))
            }
            if let look, look.swell > 0 {
                for limb in limbs { flows[limb.index].stir = limb.stir(flows[limb.index], at: frame, look) }
            }
        }
        return flows
    }
}

extension NodeStore.Limb {
    /// See `LimbFlow.stir`.
    fileprivate func stir(_ flow: LimbFlow, at frame: FrameUniforms, _ look: LookUniforms) -> Float {
        guard flow.own * flow.fade > 0 else { return 0 }
        // Of a limb this small on screen it would move the outline by a fraction of a pixel.
        let eye = SIMD3(Float(frame.eyeCell.x), Float(frame.eyeCell.y), Float(frame.eyeCell.z)) + SIMD3(frame.eyeOffset.x, frame.eyeOffset.y, frame.eyeOffset.z)
        let whole = bounds.whole, distance = max(simd_distance(whole.center, eye) - whole.reach - whole.girth, Frustum.near)
        let size = min(max((whole.girth * frame.focalPixels / distance - 24) / 24, 0), 1)
        guard size > 0 else { return 0 }
        return look.swell * size * size * (3 - 2 * size)
    }

    /// `host` has its own flow already, and its node spacing.
    fileprivate func flow(at frame: FrameUniforms, on host: (flow: LimbFlow, spacing: Float)?) -> LimbFlow {
        let life = record.lifeBefore.mixed(with: record.life, frame.progress(since: record.lifeTick, over: record.lifeTicks))
        let root = root(at: frame)
        func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float {
            let y = min(max((x - low) / (high - low), 0), 1)
            return y * y * (3 - 2 * y)
        }
        var flow = LimbFlow(start: record.pathDistance, exit: root.exit * record.spacing, reach: max(6 * record.scale, 1e-6))
        // Crests run through what is awake, and not where a limb is very fine.
        flow.own = smooth(0.15, 0.8, life.glow) * min(1.5 * life.vigor, 1) * smooth(0.12, 0.7, record.scale)
        flow.power = flow.own
        (flow.ownKin, flow.ownVigor) = (LimbFlow.character(of: record.seed), life.vigor)
        (flow.kin, flow.vigor) = (flow.ownKin, flow.ownVigor)
        if let host {
            let there = host.flow.at(root.seat * host.spacing), ways = host.flow.ways(root.seat * host.spacing)
            flow.ahead = flow.start + flow.exit - ways.now
            flow.settling = 4 * abs(flow.ahead)
            if host.flow.past > 0 {
                (flow.past, flow.aheadBefore) = (host.flow.past, flow.start + flow.exit - ways.before)
                flow.settling += 4 * (abs(flow.aheadBefore) - abs(flow.ahead)) * flow.past
            }
            flow.power = there.power
            flow.fade = host.flow.fade
            (flow.kin, flow.vigor) = host.flow.family(root.seat * host.spacing)
            flow.ownKin += 0.618 * flow.kin
        }
        guard let former else { return flow }
        return flow.following(former.flow, frame.progress(since: former.tick, over: LimbFlow.change))
    }
}
