import Foundation
import MorphoCamera
import MorphoCore
import MorphoRender

/// What there is to know about an organism at one moment, all of it counted or read from the organism itself.
public struct BodyReport: Sendable {
    /// The living limbs of one generation, and the energy that they hold together.
    public struct Share: Equatable, Sendable {
        public let generation: Int, limbs: Int, energy: Double
    }

    public let seed: UInt64, tick: Int
    public let stats: OrganismStats
    /// The generation that most of the growing tips belong to, or if nothing grows most of the living limbs.
    public let generation: Int
    /// The furthest generation of which a limb is there, dead or alive.
    public let deepest: Int
    public let shares: [Share]
    /// The latest, in the order of time.
    public let events: [BioEvent]
    /// The limbs with the most tissue, from which a trace may begin.
    public let stoutest: [BranchID]
    /// What this life was born with, where it differs from the usual.
    public let traits: [String]

    init(of organism: Organism) {
        (seed, tick, stats, events) = (organism.config.seed, organism.tick, organism.stats, organism.events.recent)
        (deepest, generation, shares) = Self.census(organism.branches.map { ($0.generation, $0.isLiving, $0.isLiving && $0.isGrowing, $0.energy) })
        stoutest = organism.branches.map { (id: $0.id, bulk: $0.radius * $0.radius * $0.length) }.sorted { ($0.bulk, $1.id) > ($1.bulk, $0.id) }.prefix(8).map(\.id)
        traits = LifeDial.all.compactMap { dial in
            let value = dial.value(in: organism.config)
            return value == dial.usual ? nil : "\(dial.title) \(dial.text(value))"
        }
    }
}

extension BodyReport {
    /// By the generations that there are, however many have been before them. The first of two that count as much is that to which most belong.
    static func census(_ limbs: [(generation: Int, isLiving: Bool, isGrowing: Bool, energy: Double)]) -> (deepest: Int, generation: Int, shares: [Share]) {
        var counts: [Int: (limbs: Int, tips: Int, energy: Double)] = [:]
        for limb in limbs where limb.isLiving {
            counts[limb.generation, default: (0, 0, 0)].limbs += 1
            counts[limb.generation]!.tips += limb.isGrowing ? 1 : 0
            counts[limb.generation]!.energy += limb.energy
        }
        let present = counts.sorted { $0.key < $1.key }, grows = present.contains { $0.value.tips > 0 }
        let most = present.max { (grows ? $0.value.tips : $0.value.limbs, $1.key) < (grows ? $1.value.tips : $1.value.limbs, $0.key) }
        return (limbs.map(\.generation).max() ?? 0, most?.key ?? 0, present.map { Share(generation: $0.key, limbs: $0.value.limbs, energy: $0.value.energy) })
    }
}

/// What there is to know about the picture and what it costs, taken where it is drawn.
public struct PictureReport: Sendable {
    /// By what frames are counted.
    public enum Basis: Sendable { case display, begun, none }

    public var isManual = false, isPaused = false
    public var behaviour = Behaviour.discover, target: RegionKey?
    public var targetWords = "", reason = ""
    /// Of the camera from the middle of the body, and the radius of the body.
    public var distance = 0.0, radius = 0.0
    /// Simulated seconds in a real one.
    public var rate = 0.0
    public var timeMode = TemporalDirector.Mode.cinematic
    public var render = RenderStats()
    public var profile = RenderProfile.Kind.interactive
    /// Of the picture as it is drawn, and of the window.
    public var size = SIMD2(0, 0), window = SIMD2(0, 0)
    public var frames = RecentFrames.Summary(), basis = Basis.none
    /// Seconds of the processor and of the GPU for a frame, on average over the same time.
    public var cpu: Double?, gpu: Double?
    /// In bytes. What the system tells about the GPU and this process.
    public var gpuInUse = 0, gpuRecommended = 0, process = 0, machine = 0
    public var gpuName = ""

    public init() {}
}

/// What the organism's queue has been busy with between two looks at its costs.
public struct Pace: Equatable, Sendable {
    /// Milliseconds: of the organism for one step, and of its queue for one update of the scene. Nil if there was none.
    public let step: Double?, update: Double?
    /// The share of the time between that its queue was busy.
    public let load: Double

    public init(from before: SimulationRunner.Costs, to after: SimulationRunner.Costs, seconds: Double) {
        func each(_ time: Double, _ count: Int) -> Double? { count > 0 ? time / Double(count) * 1e3 : nil }
        step = each(after.steps - before.steps, after.stepCount - before.stepCount)
        update = each(after.updates - before.updates, after.updateCount - before.updateCount)
        let busy = (after.steps + after.updates + after.looks + after.freezes + after.reports) - (before.steps + before.updates + before.looks + before.freezes + before.reports)
        load = seconds > 0 ? max(busy, 0) / seconds : 0
    }
}

/// The frames of the last seconds. However long it goes on, it keeps no more than these.
public struct RecentFrames: Equatable, Sendable {
    public struct Summary: Equatable, Sendable {
        public var frames = 0
        public var perSecond = 0.0
        /// Seconds.
        public var mean = 0.0, longest = 0.0
        public init() {}
    }

    private var times: [Double] = [], first = 0
    private let span: Double

    public init(over span: Double = 2) { self.span = span }

    /// A frame came at `time`, in seconds of any clock.
    public mutating func add(at time: Double) {
        if let last = times.last, !(time > last) { return }
        times.append(time)
        while times[first] < time - span { first += 1 }
        if first > 512 { (times, first) = (Array(times[first...]), 0) }
    }

    public mutating func clear() { (times, first) = ([], 0) }

    /// Nothing if the last frame is long ago.
    public func summary(at now: Double) -> Summary {
        var summary = Summary()
        let recent = times[first...].filter { $0 >= now - span }
        guard recent.count > 1, let start = recent.first, let end = recent.last else { return summary }
        summary.frames = recent.count - 1
        summary.mean = (end - start) / Double(summary.frames)
        summary.perSecond = 1 / summary.mean
        summary.longest = zip(recent.dropFirst(), recent).map { $0 - $1 }.max() ?? 0
        return summary
    }
}

/// The diagnostics of SPEC §27 in words and numbers.
public struct ResearchText: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let name: String, value: String
        /// A share from 0 to 1 that may be drawn beside it.
        public var share: Double?
        init(_ name: String, _ value: String, share: Double? = nil) { (self.name, self.value, self.share) = (name, value, share) }
    }

    public struct Section: Equatable, Sendable {
        public let title: String, rows: [Row]
    }

    public let sections: [Section]

    /// What cannot be known is said to be so.
    static let untold = "not told by the system"

    /// `elapsed` is the real time since this start of the application, in seconds.
    public init(body: BodyReport, picture: PictureReport, pace: Pace?, elapsed: Double) {
        let stats = body.stats, number = Self.number
        func ms(_ seconds: Double?) -> String { seconds.map { String(format: "%.1f ms", $0 * 1e3) } ?? "none yet" }
        func size(_ size: SIMD2<Int>) -> String { "\(size.x) × \(size.y)" }

        let life = Section(title: "Life", rows: [
            Row("Seed", "\(body.seed)"),
            Row("Simulated age", Self.duration(stats.age)),
            Row("Real time since the start", Self.duration(elapsed)),
            Row("Pace", picture.isPaused ? "held" : String(format: "× %.2f, ", picture.rate) + (picture.timeMode == .cinematic ? "cinematic" : "real time")),
            Row("Current generation", "\(body.generation)"),
            Row("Generational depth", "\(stats.deepestLivingGeneration) living, \(body.deepest) present"),
            Row("Born with", body.traits.isEmpty ? "the usual" : body.traits.joined(separator: ", ")),
        ])
        let structures = Section(title: "Structures", rows: [
            Row("Branches ever", number(stats.historical)),
            Row("Living", number(stats.living)),
            Row("Growing tips", number(stats.active)),
            Row("Dormant", number(stats.dormant)),
            Row("Senescent", number(stats.senescent)),
            Row("Dead, still present", number(stats.dead)),
            Row("Retired", number(stats.archived)),
            Row("Regenerating", number(stats.regenerating)),
            Row("Webs", number(stats.membranes)),
            Row("Fans", number(stats.fans)),
            Row("Active lineages", number(stats.activeLineages)),
        ])
        let history = Section(title: "Since the Beginning", rows: [
            Row("Fibonacci milestones", number(stats.milestones)),
            Row("Mutations", number(stats.mutations)),
            Row("Regenerations", number(stats.regenerations)),
            Row("Deaths", number(stats.deaths)),
            Row("Collapses", number(stats.collapses)),
        ])
        let most = body.shares.map(\.energy).max() ?? 0
        let energy = Section(title: "Energy", rows: [
            Row("In living tissue", String(format: "%.1f", stats.totalEnergy)),
            Row("Collected per second", String(format: "%.2f", stats.income)),
            Row("Left in the seed", String(format: "%.1f", stats.yolk)),
        ] + body.shares.map { Row("Generation \($0.generation)", String(format: "%.1f in %d", $0.energy, $0.limbs), share: most > 0 ? $0.energy / most : 0) })
        let camera = Section(title: "Camera", rows: [
            Row("Behavior", picture.isManual ? "in your hand" : picture.behaviour.rawValue),
            Row("Target", picture.isManual ? "yours to choose" : picture.targetWords.isEmpty ? "none yet" : picture.targetWords),
            Row("Chosen because", picture.isManual ? "you lead" : picture.reason.isEmpty ? "nothing is chosen yet" : picture.reason),
            Row("Distance", picture.radius > 0 ? String(format: "%.1f from the middle, %.1f × the body", picture.distance, picture.distance / picture.radius) : "none yet"),
        ])
        let frames = picture.frames, basis = picture.basis == .display ? "" : picture.basis == .begun ? ", drawn unseen" : ""
        let drawing = Section(title: "Picture", rows: [
            Row("Profile", picture.profile.rawValue),
            Row("Drawn at", "\(size(picture.size)) for \(size(picture.window))"),
            Row("Frame rate", frames.frames > 0 ? String(format: "%.1f per second", frames.perSecond) + basis : "no frames now"),
            Row("Frame time", frames.frames > 0 ? String(format: "%.1f ms, longest %.1f", frames.mean * 1e3, frames.longest * 1e3) : "no frames now"),
            Row("Drawing, processor", ms(picture.cpu)),
            Row("Drawing, GPU", ms(picture.gpu)),
            Row("Triangles", number(picture.render.allTriangles) + " in all passes"),
            Row("Draw calls", number(picture.render.allDrawCalls)),
            Row("Limbs in view", "\(number(picture.render.visibleLimbs)) of \(number(picture.render.limbs))"),
            Row("Webs and fans in view", number(picture.render.visibleSheets)),
        ])
        let work = Section(title: "Simulation", rows: [
            Row("One step", pace?.step.map { String(format: "%.2f ms", $0) } ?? "none lately"),
            Row("One update of the scene", pace?.update.map { String(format: "%.2f ms", $0) } ?? "none lately"),
            Row("Its processor is busy", pace.map { String(format: "%.0f%% of the time", $0.load * 100) } ?? "not measured yet"),
        ])
        func megabytes(_ bytes: Int) -> String { bytes > 0 ? "\(number(bytes >> 20)) MB" : Self.untold }
        let memory = Section(title: "Memory", rows: [
            Row("Graphics card", picture.gpuName.isEmpty ? Self.untold : picture.gpuName),
            Row("In use on it by this", megabytes(picture.gpuInUse)),
            Row("Advised at most", megabytes(picture.gpuRecommended)),
            Row("For pictures", megabytes(picture.render.targetBytes)),
            Row("For geometry", megabytes(picture.render.geometryBytes)),
            Row("Free on it", Self.untold),
            Row("This process", megabytes(picture.process)),
            Row("The computer has", megabytes(picture.machine)),
        ])
        sections = [life, structures, history, energy, camera, drawing, work, memory]
    }

    public func value(_ name: String) -> String? { sections.lazy.flatMap(\.rows).first { $0.name == name }?.value }

    // MARK: Words

    static func number(_ value: Int) -> String {
        let digits = String(abs(value)), groups = stride(from: digits.count, to: 0, by: -3).map { end in String(digits.prefix(end).suffix(3)) }
        return (value < 0 ? "-" : "") + groups.reversed().joined(separator: "\u{202F}")
    }

    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1e15 else { return "unknown" }
        let whole = Int(seconds), (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? "\(number(hours)) h \(minutes) min \(rest) s" : minutes > 0 ? "\(minutes) min \(rest) s" : String(format: "%.1f s", seconds)
    }

    /// From a name in the code, such as "thresholdScale".
    static func words(_ name: String) -> String { name.reduce(into: "") { $0 += $1.isUppercase ? " " + $1.lowercased() : String($1) } }

    /// One line of the log.
    public static func line(for event: BioEvent) -> (id: String, time: String, what: String) {
        let limb = "limb \(event.branch)"
        let what: String
        switch event.kind {
        case .branch: what = "\(limb) is born"
        case .mutation: what = String(format: "\(limb) changes by up to %.0f%%", event.magnitude * 100)
        case .regeneration: what = "\(limb) begins again"
        case .collapse: what = "\(limb) falls"
        case .lineage: what = "\(limb) founds a lineage"
        case .dormancy: what = "\(limb) comes to rest"
        case .awakening: what = "\(limb) wakes"
        case .fusion: what = "\(limb) joins another"
        case .death: what = "\(limb) dies"
        case .passing: what = "\(limb) takes over the lead"
        case .membrane: what = "web \(event.membrane?.id ?? 0) \(change(event.membrane)) at \(limb)"
        case .fan: what = "fan \(event.fan?.id ?? 0) \(change(event.fan)) on \(limb)"
        }
        return (event.id, duration(event.time), what)
    }

    private static func change(_ change: BioEvent.MembraneChange?) -> String {
        switch change?.change {
        case .formed: return "forms"
        case .torn: return "tears"
        case .lost: return "is lost"
        case nil: return "changes"
        }
    }

    /// One step of a trace.
    public static func line(for limb: Ancestor) -> (id: String, what: String, details: String) {
        let place = limb.parent.map { "\(limb.isRegeneration ? "grown anew from" : "child \(limb.childOrdinal + 1) of") limb \($0), \(String(format: "%.1f", limb.attachedAt)) along" } ?? "the seed's own"
        var details = String(format: "%.1f long, %.2f thick, \(limb.milestones) milestones, ", limb.length, 2 * limb.radius) + limb.state + ", born at " + duration(limb.bornAt)
        if let died = limb.diedAt { details += ", died at " + duration(died) }
        if !limb.changes.isEmpty { details += "; " + limb.changes.joined(separator: ", ") }
        return ("Limb \(limb.id), generation \(limb.generation)", place, details)
    }
}
