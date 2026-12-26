import Foundation
import MorphoCore
import simd

/// How much a region deserves to be looked at now, and why (SPEC §21).
struct InterestModel {
    let world: WorldView
    let memory: CameraMemory
    let time: Double

    struct Interest: Codable, Equatable {
        var value: Double
        /// What speaks for it most.
        var reason: String
    }

    /// Kinds of region that suit a behaviour, and how well.
    static func suits(_ kind: RegionKey.Kind, _ behaviour: Behaviour) -> Double {
        switch (behaviour, kind) {
        case (.establish, .body): return 1
        case (.approach, .limb), (.approach, .joint): return 0.8
        case (.approach, .fan), (.approach, .web): return 1
        case (.traverse, .limb), (.traverse, .joint), (.traverse, .fan), (.traverse, .web): return 1
        case (.follow, .tip): return 1
        case (.observe, .event): return 1
        case (.observe, .web), (.observe, .fan): return 0.35
        case (.observe, .joint): return 0.25
        case (.microscopic, .margin): return 1
        case (.microscopic, .skin): return 1.1
        case (.microscopic, .curl): return 0.75
        case (.microscopic, .tip): return 0.7
        // Halls and curls are what it goes in for.
        case (.traverse, .vault): return 5
        case (.traverse, .coil): return 2.6
        case (.approach, .coil): return 1
        case (.approach, .vault): return 2.5
        case (.microscopic, .coil): return 0.9
        case (.reveal, .body): return 1
        case (.circumnavigate, .body): return 0.7
        case (.circumnavigate, .limb): return 1
        default: return 0
        }
    }

    /// `near` is where the camera is at present, for behaviours that stay thereabouts, and `reach` how far that extends.
    func interest(in region: Region, for behaviour: Behaviour, near: (point: SIMD3<Double>, reach: Double)?) -> Interest {
        // A great web that has not been seen yet is an event, however old it is: worth a journey. And so is a passing of the lead.
        let isNews = (region.isGreatWeb || region.isPassing) && memory.visit(region.key) == nil, suits = isNews && behaviour == .observe ? 1 : Self.suits(region.key.kind, behaviour)
        guard suits > 0 else { return Interest(value: 0, reason: "") }
        let visit = memory.visit(region.key)
        let growth = visit.map { max(region.size / max($0.size, 1e-9), $0.size / max(region.size, 1e-9)) } ?? 1
        let changed = min(max((growth - 1.12) / 0.5, 0), 1)
        // A small one of old that has become great.
        let isRisen = visit.map { region.size > 2 * $0.firstSize && region.key.kind == .limb } ?? false
        var parts: [(String, Double)] = [
            ("growing", 0.9 * region.activity), ("full of energy", 0.5 * region.energy), ("young", 0.4 * region.youth),
            ("rare", 1.1 * region.rarity), ("great among its kind", 0.7 * region.rank), ("in open water", 0.6 * region.openness),
            ("in a part not seen lately", 0.6 * memory.isUnexplored(region.center, at: time)),
            ("changed since it was last seen", 1.2 * changed), ("small once and great now", isRisen ? 0.8 : 0),
        ]
        if visit == nil { parts.append(("not seen before", 0.4)) }
        if let event = region.event { parts.append((Self.name(of: event), 1.2)) }
        var value = parts.reduce(0) { $0 + $1.1 } * suits
        // Sheets behind sheets, to look through them all.
        if region.layers > 1 { value *= 2.2 }
        if let visit {
            // What was seen lately has to wait, unless it has become something else.
            let wait = region.event == nil ? 1000.0 : 1e5
            value *= 1 - 0.97 * exp(-(time - visit.lastTime) / wait) * (1 - 0.6 * changed)
        }
        if region.key.kind != .body {
            let family = memory.share(ofFamily: region.family) / 0.10, lineage = memory.share(ofLineage: region.lineage)
            value /= 1 + family * family
            // Most of a young organism is of one lineage, so this must not be decisive.
            value *= 1 - 0.4 * lineage
        }
        if let near, !isNews {
            let distance = simd_distance(region.center, near.point) / near.reach
            value *= 0.02 + 1 / (1 + distance * distance)
        }
        let best = parts.sorted { ($0.1, $1.0) > ($1.1, $0.0) }.prefix(2).filter { $0.1 > 0.15 }.map(\.0)
        return Interest(value: value, reason: best.joined(separator: ", "))
    }

    static func name(of event: BioEvent) -> String {
        switch event.kind {
        case .branch: return "a limb has branched"
        case .mutation: return "a mutation"
        case .regeneration: return "regeneration"
        case .collapse: return "a limb has collapsed"
        case .lineage: return "a new lineage"
        case .dormancy: return "a limb has come to rest"
        case .awakening: return "a limb has awoken"
        case .fusion: return "two limbs have joined"
        case .membrane:
            return event.membrane?.change == .formed ? "a web is forming" : event.membrane?.change == .torn ? "a web has torn" : "a web is lost"
        case .fan: return event.fan?.change == .formed ? "a fan is opening" : event.fan?.change == .torn ? "a fan has torn" : "a fan is lost"
        case .death: return "a limb has died"
        case .passing: return "the lead has passed on"
        }
    }
}
