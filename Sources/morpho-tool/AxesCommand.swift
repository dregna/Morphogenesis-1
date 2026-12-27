import Foundation
import MorphoCore
import simd

/// `axes`: how the substance of a life is spread over its limbs. `--at` gives the ages at which to look.
struct AxesCommand {
    private var seed: UInt64 = 1, ages: [Double] = [], config = SimConfig.endless, source: URL?, prefix: String?, each = false

    static let usage = """
        morpho-tool axes [--seed N | --load FILE] [--config FILE.json] --at SECONDS,SECONDS,... [--save PREFIX] [--write FILE.json] [--each yes|no]
                         [--leaders N] [--girth SHARE] [--dusk SECONDS] [--span SECONDS] [--foresight SECONDS] [--outward SHARE] [--family N]
                         [--reach LENGTH] [--axis LENGTH] [--stride SHARE] [--curve FACTOR] [--living N] [--supply RATE]
        The settings of today unless a file is given. --save writes the life at each age, --write the settings.
        """

    init(arguments: [String]) throws {
        var rest = arguments[...]
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw UsageError(description: "\(option) needs a value") }
            switch option {
            case "--seed": seed = UInt64(value) ?? 1
            case "--at": ages = value.split(separator: ",").compactMap { Double($0) }
            case "--config": config = try SimConfig.load(from: URL(fileURLWithPath: value))
            case "--girth": config.succession?.girth = Double(value)
            case "--leaders": config.succession?.leaders = Int(value) ?? 3
            case "--dusk": config.succession?.dusk = Double(value)
            case "--outward": config.succession?.outward = Double(value)
            case "--family": config.succession?.family = Int(value)
            case "--reach": config.succession?.reach = Double(value)
            case "--stride": config.succession?.stride = Double(value)!
            case "--curve": config.spiralCurvature = Double(value)!
            case "--each": each = value == "yes"
            case "--axis": config.succession?.axisReach = Double(value)
            case "--span": config.succession?.span = Double(value)!
            case "--foresight": config.succession?.foresight = Double(value)!
            case "--living": config.maxLiving = Int(value)!; config.maxRetained = 2 * config.maxLiving
            case "--supply": config.environmentSupply = Double(value)!
            case "--load": source = URL(fileURLWithPath: value)
            case "--write": try config.save(to: URL(fileURLWithPath: value))
            case "--save": prefix = value
            default: throw UsageError(description: "unknown option \(option)")
            }
        }
    }

    func run() throws {
        let organism = try source.map { try SaveFile.decode(Data(contentsOf: $0)).organism } ?? Organism(seed: seed, config: config)
        let c = organism.config
        print("seed \(c.seed) growth \(c.growthVelocity) thickness \(c.structuralThickness) curvature \(c.spiralCurvature) torsion \(c.torsion) span \(c.succession?.span ?? 0) leaders \(c.succession?.leaders ?? 0)")
        look(organism)
        for age in ages {
            while organism.time < age { organism.step() }
            _ = organism.drainArchive()
            look(organism)
            if let prefix { try SaveFile(organism: organism, life: UUID()).encode().write(to: URL(fileURLWithPath: "\(prefix)-\(Int(age)).morpho")) }
        }
    }

    private func look(_ organism: Organism) {
        var volumes: [(id: Int, volume: Double, length: Double, most: Double, scale: Double, leads: Bool, living: Bool)] = []
        for branch in organism.branches where branch.length > 0 {
            var s = max(branch.rear, 0), volume = 0.0, most = 0.0
            let from = s
            while s < branch.length { let r = branch.sample(at: s).radius; volume += .pi * r * r * 0.5; most = max(most, r); s += 0.5 }
            if volume > 0 { volumes.append((branch.id, volume, branch.length - from, most, branch.scale, branch.isLeading, branch.isLiving)) }
        }
        var low = SIMD3(repeating: Double.infinity), high = -low
        for branch in organism.branches { let p = branch.sample(at: branch.length).position; low = simd_min(low, p); high = simd_max(high, p) }
        let whole = volumes.reduce(0) { $0 + $1.volume }
        volumes.sort { $0.volume > $1.volume }
        let extent = high - low
        print(String(format: "t %.0f living %d all %d tips %d births %d webs %d fans %d size %.0f %.0f %.0f", organism.time, volumes.filter(\.living).count, organism.branches.count, organism.branches.filter { $0.velocity > 0 }.count, organism.branches.last?.id ?? 0, organism.membranes.count, organism.fans.count, extent.x, extent.y, extent.z) + volumes.prefix(6).map {
            String(format: " | %d%@%@ %.0f%% L%.0f r%.2f", $0.id, $0.leads ? "*" : "", $0.living ? "" : "+", 100 * $0.volume / whole, $0.length, $0.most)
        }.joined())
        if each {
            let front = organism.nightfall(on: organism.branches[0]) ?? 0
            print("  root \(organism.branches[0].id) night \(Int(front))")
            for axis in organism.branches where axis.isLeading {
                var limbs = 0, dark = 0
                for branch in organism.branches where branch.parent == axis.id { limbs += 1; if branch.dusk > 0 { dark += 1 } }
                print(String(format: "  axis %d of %d at %.0f length %.0f rear %.0f dusk %.2f growing %d state %@ limbs %d (%d dark) vigor %.2f", axis.id, axis.parent ?? -1, axis.attachS, axis.length, axis.rear, axis.dusk, axis.velocity > 0 ? 1 : 0, "\(axis.state)", limbs, dark, axis.vigor))
            }
        }
        fflush(stdout)
    }
}
