import MorphoCore

/// What the camera is about (SPEC §20, A to I).
public enum Behaviour: String, Codable, CaseIterable, Sendable {
    /// Moves slowly around the whole.
    case establish
    /// Goes toward a region.
    case approach
    /// Keeps with a growing tip.
    case follow
    /// Travels through openings.
    case traverse
    /// Stays with an event.
    case observe
    /// Explores a surface from very near.
    case microscopic
    /// Withdraws through the scales.
    case reveal
    /// Moves a long way around the organism.
    case circumnavigate
    /// Considers where to go next, while the last movement runs on.
    case discover
}

/// Which behaviour may come after which, and how readily. Not a playlist: weights that depend on
/// what was done lately and on what there is to see, among which chance decides.
struct ShotGrammar: Codable, Equatable {
    /// The latest behaviours, oldest first.
    private(set) var history: [Behaviour] = []
    /// When each was last begun, in the order of `allCases`.
    private var lastTimes = [Double](repeating: -600, count: Behaviour.allCases.count)
    static let memory = 14

    /// What bears on the choice.
    struct Context {
        var time: Double
        /// Distance in focus relative to the radius of the body.
        var scale: Double
        /// Since the whole was last in view, in seconds.
        var sinceWhole: Double
        /// How much the body has changed since then, 1 being a great deal.
        var change: Double
        /// Whether the camera means to stay inside for a while, and whether it has just done so.
        var isInside: Bool, hasBeenInside: Bool
        /// How much there is of fresh events and of growing tips, 0 to 1.
        var events: Double, tips: Double
    }

    private static func follows(_ next: Behaviour, _ last: Behaviour) -> Double {
        switch (last, next) {
        case (_, .discover): return 0
        case (.establish, .approach): return 5
        case (.establish, .traverse): return 5
        case (.establish, .observe): return 1.6
        case (.establish, .circumnavigate): return 1.2
        case (.establish, .follow): return 1
        case (.approach, .microscopic): return 3.6
        case (.approach, .traverse): return 2.4
        case (.approach, .follow), (.approach, .observe): return 1.6
        case (.approach, .approach): return 1.1
        case (.approach, .reveal), (.approach, .circumnavigate): return 0.8
        case (.follow, .microscopic), (.follow, .approach): return 1.8
        case (.follow, .traverse): return 2
        case (.follow, .reveal), (.follow, .observe): return 1.3
        case (.traverse, .microscopic), (.traverse, .approach): return 2
        case (.traverse, .follow), (.traverse, .observe), (.traverse, .traverse): return 1.3
        case (.traverse, .reveal): return 1.2
        case (.observe, .microscopic): return 2.4
        case (.observe, .traverse): return 2.2
        case (.observe, .approach), (.observe, .follow): return 1.5
        case (.observe, .reveal): return 1.3
        case (.microscopic, .reveal): return 3.6
        // Long in the small, and only then all at once back to the whole.
        case (.microscopic, .microscopic): return 2.2
        case (.microscopic, .approach), (.microscopic, .traverse): return 1.5
        case (.microscopic, .follow), (.microscopic, .observe): return 0.8
        case (.reveal, .circumnavigate): return 0.8
        case (.reveal, .approach): return 3
        case (.reveal, .traverse): return 3
        case (.reveal, .establish), (.reveal, .observe): return 0.8
        case (.circumnavigate, .approach): return 3.4
        case (.circumnavigate, .traverse), (.circumnavigate, .observe), (.circumnavigate, .follow): return 1.4
        case (.circumnavigate, .establish): return 0.5
        case (.establish, .establish), (.reveal, .reveal), (.circumnavigate, .circumnavigate): return 0
        default: return 0.35
        }
    }

    /// The weight of each behaviour, in the order of `allCases`.
    func weights(_ context: Context) -> [(Behaviour, Double)] {
        let last = history.last ?? .establish
        return Behaviour.allCases.enumerated().map { index, next in
            var weight = Self.follows(next, last)
            // What has not been done for long becomes more likely.
            weight *= 1 + min(max(context.time - lastTimes[index], 0) / 700, 2)
            // The same step as lately becomes less so.
            for (a, b) in zip(history, history.dropFirst()) where a == last && b == next { weight *= 0.6 }
            if history.suffix(4).contains(next) { weight *= 0.55 }
            let isWide = context.scale > 1.2
            switch next {
            case .establish, .reveal:
                if context.isInside { return (next, 0) }
                weight *= isWide && next == .reveal ? 0.05 : 1
                weight *= 0.3 + min(context.sinceWhole / 420, 2.5) + 1.5 * min(context.change, 1.5)
                if context.hasBeenInside { weight *= 5 }
            case .circumnavigate:
                if context.isInside { return (next, 0) }
                weight *= isWide ? 1.3 : 0.7
            case .follow: weight *= context.tips
            case .observe: weight *= 0.2 + 1.3 * context.events
            case .microscopic: weight *= isWide ? 0.15 : 1
            case .traverse: weight *= context.isInside ? 2.5 : 1.2
            case .approach, .discover: break
            }
            return (next, weight)
        }
    }

    func choose(_ context: Context, without: [Behaviour] = [], _ random: inout RandomStream) -> Behaviour {
        let weights = weights(context).filter { !without.contains($0.0) }, sum = weights.reduce(0) { $0 + $1.1 }
        var rest = random.unit() * sum
        for (behaviour, weight) in weights {
            rest -= weight
            if rest < 0 { return behaviour }
        }
        return .approach
    }

    mutating func record(_ behaviour: Behaviour, at time: Double) {
        history.append(behaviour)
        if history.count > Self.memory { history.removeFirst() }
        lastTimes[Behaviour.allCases.firstIndex(of: behaviour)!] = time
    }

    var isSound: Bool { lastTimes.count == Behaviour.allCases.count && history.count <= Self.memory && lastTimes.allSatisfy((-1e12...1e12).contains) }
}
