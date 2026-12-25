import MorphoCore
import simd

/// One movement of the camera: a way to somewhere, and a slow drift for as long as it stays there.
struct Shot: Codable, Equatable {
    var behaviour: Behaviour
    var key: RegionKey
    var limb: BranchID
    /// In words, for the research view.
    var what: String, why: String
    var travel: Route, stay: Route
    /// Share of the distance to what is near that it travels per second.
    var pace: Double
    var stayTime: Double
    /// What it looks at: what was in view before, the subject on arrival, and at the end of the stay.
    var gazeFrom: SIMD3<Double>, gaze: SIMD3<Double>, gazeEnd: SIMD3<Double>
    var fovY: Double, bank: Double
    /// Where in the picture the subject stands, in half heights from the middle.
    var place: SIMD2<Double>
    var lightFloor: Double
    /// Where the subject and how large the body was when this was planned.
    var anchor: SIMD3<Double>, bodyRadius: Double
    /// How many children of the limb whose tip it keeps with were known, and where from that tip the subject lies.
    var children = 0, tipOffset = SIMD3<Double>.zero
    /// Which way it looks while it travels, and in w the logarithm of how far to what is in focus:
    /// the first at the beginning of the way and the last at its end, close together where little is far to go.
    var looks: [SIMD4<Double>] = []
    /// To be kept free around the way and around the stay.
    var berth: Double, stayBerth: Double
    /// How much of that there was where the way began.
    var room = 1e6
    var isRare = false
    /// Whether the user has asked for the whole body. Nil in states that were saved before there was this.
    var isOrdered: Bool?

    // How far it has come.
    var isStaying = false
    /// Units along the present way, and seconds on it.
    var along = 0.0, elapsed = 0.0
    /// By how much a stay has moved back to take in a new child, or all of a body that grows, and for that also the way there.
    var wideness = 1.0, wanted = 1.0
    static let widest = 8.0
    var isLost = false
    /// How far along its present way something bars it, by the latest world.
    var barrier: Double?

    /// Whether all of the body has to be in view at the end, however much it grows meanwhile.
    var showsAll: Bool { isOrdered == true && key.kind == .body }

    /// Whether where it looks from moves with its subject.
    var isFollowing: Bool { key.kind == .tip }
    /// How much of a way of this length has gone by, from 0 to 1, as it feels: near something small a short stretch counts as much
    /// as a long one far out, for it takes as long. `from` and `to` are the distances in focus at its ends.
    static func sense(of s: Double, length: Double, from: Double, to: Double) -> Double {
        let rise = 0.6, (first, second, middle) = halves(length, from, to, rise)
        guard first + second > 1e-9 else { return length > 0 ? s / length : 1 }
        return s < middle ? log(1 + rise * max(s, 0) / from) / (first + second) : 1 - log(1 + rise * max(length - s, 0) / to) / (first + second)
    }

    /// The other way round: where on the way that is.
    static func place(at sense: Double, length: Double, from: Double, to: Double) -> Double {
        let rise = 0.6, (first, second, _) = halves(length, from, to, rise), all = first + second
        guard all > 1e-9 else { return sense * length }
        let s = sense * all < first ? from / rise * (exp(sense * all) - 1) : length - to / rise * (exp((1 - sense) * all) - 1)
        return min(max(s, 0), length)
    }

    private static func halves(_ length: Double, _ from: Double, _ to: Double, _ rise: Double) -> (first: Double, second: Double, middle: Double) {
        let middle = min(max((length + (to - from) / rise) / 2, 0), length)
        return (log(1 + rise * middle / from), log(1 + rise * (length - middle) / to), middle)
    }

    /// How much of the travel has gone by, as it feels.
    func sense(at progress: Double) -> Double {
        guard let first = looks.first, let last = looks.last else { return progress }
        return Self.sense(of: progress * travel.length, length: travel.length, from: exp(first.w), to: exp(last.w))
    }

    /// How long it can move along a stay, so far from its subject, before all seems to stand still.
    static func longestStay(on way: Route, at distance: Double) -> Double { max(way.length / max(distance, 1e-6) / 0.009, 10) }

    /// Between the looks, without corners.
    func look(at progress: Double) -> (way: SIMD3<Double>, distance: Double)? {
        guard looks.count > 1 else { return nil }
        let place = min(max(sense(at: progress), 0), 1) * Double(looks.count - 1), index = min(Int(place), looks.count - 2), t = place - Double(index)
        let a = looks[max(index - 1, 0)], b = looks[index], c = looks[index + 1], d = looks[min(index + 2, looks.count - 1)]
        let rise: SIMD4<Double> = c - b, m0: SIMD4<Double> = 0.5 * (c - a), m1: SIMD4<Double> = 0.5 * (d - b)
        let square: SIMD4<Double> = 3 * rise - 2 * m0 - m1, cube: SIMD4<Double> = m0 + m1 - 2 * rise
        let mixed: SIMD4<Double> = b + t * (m0 + t * (square + t * cube))
        let way = SIMD3(mixed.x, mixed.y, mixed.z), length = simd_length(way)
        return length > 0.05 ? (way / length, exp(mixed.w)) : nil
    }

    var isTied: Bool { [.body, .tip, .limb, .fan, .web].contains(key.kind) }

    var isSound: Bool {
        travel.isSound && stay.isSound && looks.count <= 32 && looks.allSatisfy(Plan.isLook) && [gazeFrom, gaze, gazeEnd, anchor].allSatisfy(isPlace)
            && (1e-3...1).contains(pace) && (1...1e4).contains(stayTime) && (0.05...2.5).contains(fovY) && abs(bank) <= 1 && simd_length(place) < 3 && abs(lightFloor) <= 1
            && (0.5...1e5).contains(bodyRadius) && [berth, stayBerth].allSatisfy((0...1e5).contains) && (0...1e6).contains(room) && (0...1e7).contains(elapsed)
            && (0...(isStaying ? stay : travel).length + 1e-6).contains(along) && [wideness, wanted].allSatisfy((0.3...Self.widest).contains)
            && (0...1_000_000).contains(children) && isPlace(tipOffset) && barrier.map((0...1e7).contains) ?? true
    }
}

/// The next movement while it is being thought out, a little before each frame.
struct Plan: Codable, Equatable {
    enum Stage: String, Codable { case choose, scout, route, relax, stay, gaze, ready }

    struct Candidate: Codable, Equatable {
        var key: RegionKey, interest: Double, reason: String
        /// Size of its picture: half its height is this many radii of the region.
        var size: Double
        var turn: Double
    }

    struct Glance: Codable, Equatable {
        var look: SIMD4<Double>, worth: Double
        var way: SIMD3<Double> { SIMD3(look.x, look.y, look.z) }
    }

    struct Option: Codable, Equatable {
        var candidate: Int
        var view: ViewScout.View
    }

    /// Around what bars the way of a movement, to where that was going.
    static func detour(of shot: Shot, by shift: SIMD3<Double>) -> Plan {
        var plan = Plan()
        (plan.stage, plan.behaviour, plan.fovY, plan.isDetour) = (.route, shot.behaviour, shot.fovY, true)
        plan.candidates = [.init(key: shot.key, interest: 1, reason: shot.why, size: 1, turn: 0)]
        plan.options = [.init(candidate: 0, view: .init(eye: shot.travel.place(at: shot.travel.length).point + shift, subject: shot.gaze + shift, value: 1))]
        return plan
    }

    var stage = Stage.choose
    var behaviour = Behaviour.approach
    /// Whether the user has asked for the whole body.
    var isOrdered = false
    var candidates: [Candidate] = []
    var fovY = 0.6
    /// How many steps of the present stage are done, and which of the candidates is looked at.
    var index = 0, at = 0
    /// Whether it only leads a movement that has been barred to its goal by another way.
    var isDetour = false
    /// The best first.
    var options: [Option] = []
    var route = Route([.zero])
    var berth = 0.0, ends = SIMD2(0.0, 0.0)
    /// Length of the short way out of a cramped place, with which the route begins; 0 if there is none.
    var outlet = 0.0
    /// The best stay so far.
    var stay: [SIMD3<Double>] = [], stayGaze = SIMD3<Double>.zero, stayValue = -1.0
    var shot: Shot?
    /// For each step along the way the looks that come into question: direction, logarithm of the distance, and worth.
    var glances: [[Glance]] = [], seen: [Glance] = []
    /// While these are connected: the best sum up to each look of one step, of the next, and from which look it came.
    var sums: [Double] = [], nextSums: [Double] = [], before: [[Int]] = []
    /// A stay that is being judged.
    var trial: Trial?

    struct Trial: Codable, Equatable {
        var points: [SIMD3<Double>], goal: SIMD3<Double>, value: Double
    }
    /// Behaviours for which nothing was found.
    var failed: [Behaviour] = []
    /// The passings of the lead that it has looked for a view of. Nil too in states saved before there was this.
    var sought: [RegionKey]?

    /// Whether the looks fit together.
    private var isComposed: Bool {
        guard stage == .gaze, !glances.isEmpty else { return glances.count <= 32 }
        return (2...9).contains(glances.count) && glances.allSatisfy { (1...10).contains($0.count) } && seen.count == index && index < 10
            && (1...9).contains(before.count) && sums.count == glances[before.count - 1].count
            && (before.count == 9 || glances.count < 9 || nextSums.count < glances[before.count].count && before[before.count - 1].count == nextSums.count)
            && zip(before, glances).allSatisfy { steps, looks in steps.allSatisfy(looks.indices.contains) } && zip(before.dropLast(), glances.dropFirst()).allSatisfy { $0.count == $1.count }
    }

    static func isLook(_ look: SIMD4<Double>) -> Bool { abs(look.x) < 1.01 && abs(look.y) < 1.01 && abs(look.z) < 1.01 && abs(look.w) < 15 }

    private var areNumbersSound: Bool {
        let few = -1e6...1e6
        return (0...1000).contains(index) && (0...1000).contains(at) && candidates.count <= 8 && options.count <= 8 && failed.count <= 20 && stay.count <= 11
            && (0...1e5).contains(outlet) && (0...1e5).contains(berth) && few.contains(ends.x) && few.contains(ends.y) && few.contains(stayValue)
            && candidates.allSatisfy { (0...1e6).contains($0.interest) && (0...100).contains($0.size) && few.contains($0.turn) }
            && options.allSatisfy { isPlace($0.view.eye) && isPlace($0.view.subject) && few.contains($0.view.value) }
            && (glances.joined() + seen).allSatisfy { Self.isLook($0.look) && few.contains($0.worth) } && (sums + nextSums).allSatisfy(few.contains)
            && (stay + (trial.map { $0.points + [$0.goal] } ?? []) + [stayGaze]).allSatisfy(isPlace) && few.contains(trial?.value ?? 0)
    }

    var isSound: Bool {
        route.isSound && shot?.isSound ?? true && options.allSatisfy { candidates.indices.contains($0.candidate) } && fovY > 0.05 && fovY < 2.5
            && areNumbersSound && (stage == .choose || stage == .scout || stage == .ready || !options.isEmpty) && (stage != .ready && stage != .gaze || shot != nil) && isComposed && trial?.points.count ?? 11 == 11
    }
}
