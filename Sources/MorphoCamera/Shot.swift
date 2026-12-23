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
    /// at even steps along the way, the first at its beginning and the last at its end.
    var looks: [SIMD4<Double>] = []
    /// To be kept free around the way and around the stay.
    var berth: Double, stayBerth: Double
    /// How much of that there was where the way began.
    var room = 1e6
    var isRare = false

    // How far it has come.
    var isStaying = false
    /// Units along the present way, and seconds on it.
    var along = 0.0, elapsed = 0.0
    /// By how much a stay has moved back to take in a new child.
    var wideness = 1.0, wanted = 1.0
    var isLost = false

    /// Whether where it looks from moves with its subject.
    var isFollowing: Bool { key.kind == .tip }
    /// Between the looks, without corners.
    func look(at progress: Double) -> (way: SIMD3<Double>, distance: Double)? {
        guard looks.count > 1 else { return nil }
        let place = min(max(progress, 0), 1) * Double(looks.count - 1), index = min(Int(place), looks.count - 2), t = place - Double(index)
        let a = looks[max(index - 1, 0)], b = looks[index], c = looks[index + 1], d = looks[min(index + 2, looks.count - 1)]
        let rise: SIMD4<Double> = c - b, m0: SIMD4<Double> = 0.5 * (c - a), m1: SIMD4<Double> = 0.5 * (d - b)
        let square: SIMD4<Double> = 3 * rise - 2 * m0 - m1, cube: SIMD4<Double> = m0 + m1 - 2 * rise
        let mixed: SIMD4<Double> = b + t * (m0 + t * (square + t * cube))
        let way = SIMD3(mixed.x, mixed.y, mixed.z), length = simd_length(way)
        return length > 0.05 ? (way / length, exp(mixed.w)) : nil
    }

    var isTied: Bool { [.body, .tip, .limb, .fan, .web].contains(key.kind) }

    var isSound: Bool {
        travel.isSound && stay.isSound && looks.count <= 32 && looks.allSatisfy { simd_length($0) < 1e3 } && [gazeFrom, gaze, gazeEnd, anchor].allSatisfy { simd_length($0) < 1e9 }
            && [pace, stayTime, fovY, bank, place.x, place.y, lightFloor, bodyRadius, berth, stayBerth, room, along, elapsed, wideness, wanted].allSatisfy(\.isFinite)
            && (0.05...2.5).contains(fovY) && bodyRadius > 0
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

    var stage = Stage.choose
    var behaviour = Behaviour.approach
    /// Whether the user has asked for the whole body.
    var isOrdered = false
    var candidates: [Candidate] = []
    var fovY = 0.6
    /// How many steps of the present stage are done.
    var index = 0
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

    /// Whether the looks fit together.
    private var isComposed: Bool {
        guard stage == .gaze, !glances.isEmpty else { return glances.count <= 32 }
        return (2...9).contains(glances.count) && glances.allSatisfy { (1...8).contains($0.count) } && seen.count == index && index < 8
            && (1...9).contains(before.count) && sums.count == glances[before.count - 1].count
            && (before.count == 9 || glances.count < 9 || nextSums.count < glances[before.count].count && before[before.count - 1].count == nextSums.count)
            && zip(before, glances).allSatisfy { steps, looks in steps.allSatisfy(looks.indices.contains) } && zip(before.dropLast(), glances.dropFirst()).allSatisfy { $0.count == $1.count }
    }

    var isSound: Bool {
        route.isSound && shot?.isSound ?? true && options.allSatisfy { candidates.indices.contains($0.candidate) } && fovY > 0.05 && fovY < 2.5
            && (stage == .choose || stage == .scout || stage == .ready || !options.isEmpty) && (stage != .ready && stage != .gaze || shot != nil) && isComposed && trial?.points.count ?? 11 == 11 && index >= 0 && outlet >= 0
    }
}
