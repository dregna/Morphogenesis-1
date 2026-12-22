import simd

// Crests of energy run from the root through all limbs. A limb takes over from its host how far they have
// come and how strong they are, and comes into its own over its first stretch. All that comes from the
// host is the same along the whole limb, so it is worked out here, once for a limb and a frame, and the
// shaders add what depends on the place: `flowAt` in `Material.metal` does the same as `LimbFlow.at`.

/// What the shaders need to know about the energy in a limb.
struct LimbFlow: Equatable {
    /// The way from the root to where the limb begins, along the axes.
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
    /// All power is multiplied by this. Below 1 while the way changes for which the crests go.
    var fade: Float = 1

    /// How far crests have come at a place of the limb, and how much energy there is, without `fade`.
    func at(_ along: Float) -> (path: Float, power: Float) {
        let since = max(along - exit, 0)
        return (start + along - exp(-since / (4 * abs(ahead) + 1e-3)) * ahead, own + (power - own) * exp(-since / reach))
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

    /// On the way from what was to `self`, of which `t` is over. Where crests would have to cross a great
    /// distance they would race. So the limb goes dark first, and is lit again when they are in place.
    func following(_ former: LimbFlow, _ t: Float) -> LimbFlow {
        guard t < 1 else { return self }
        func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float {
            let y = min(max((x - low) / (high - low), 0), 1)
            return y * y * (3 - 2 * y)
        }
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        let isFar = smooth(0.5, 2, abs(ahead - former.ahead) + abs(exit - former.exit)), half = 0.5 - 0.43 * isFar
        let crossed = smooth(0.5 - half, 0.5 + half, t), over = smooth(0, 1, t), dip = 1 - (1 - 2 * t) * (1 - 2 * t)
        var flow = self
        flow.exit = mix(former.exit, exit, crossed)
        flow.ahead = mix(former.ahead, ahead, crossed)
        flow.power = mix(former.power, power, over)
        flow.fade = mix(former.fade, fade, over) * (1 - isFar * dip)
        return flow
    }
}

extension NodeStore {
    /// The energy in all limbs at the time of a frame, by their indices.
    func flows(at frame: FrameUniforms) -> [LimbFlow] {
        var flows = [LimbFlow](repeating: LimbFlow(), count: indexCount)
        limbs.withUnsafeBufferPointer { limbs in
            for place in fromTheRoot {
                let index = limbs[place].index, host = Int(limbs[place].record.host)
                let isRoot = limbs[place].record.host == LimbRecord.noLimb
                flows[index] = limbs[place].flow(at: frame, on: isRoot ? nil : (flows[host], spacings[host]))
            }
        }
        return flows
    }
}

extension NodeStore.Limb {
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
        if let host {
            let there = host.flow.at(root.seat * host.spacing)
            flow.ahead = flow.start + flow.exit - there.path
            flow.power = there.power
            flow.fade = host.flow.fade
        }
        guard let former else { return flow }
        return flow.following(former.flow, frame.progress(since: former.tick, over: LimbFlow.change))
    }
}
