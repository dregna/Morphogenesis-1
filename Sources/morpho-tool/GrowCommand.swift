import Darwin
import Foundation
import MorphoCore
import simd

/// `grow`: one organism, and a table of its populations by age.
struct GrowCommand {
    private var seed: UInt64 = 1
    private var duration = 3600.0
    private var rows = 20
    private var config = SimConfig.standard
    private var destination: URL?

    init(arguments: [String]) throws {
        var rest = arguments[...]
        while let option = rest.popFirst() {
            guard let value = rest.popFirst() else { throw UsageError(description: "\(option) needs a value") }
            switch option {
            case "--seed":
                guard let number = UInt64(value) else { throw UsageError(description: "invalid seed \(value)") }
                seed = number
            case "--duration":
                guard let number = Double(value), number > 0, number.isFinite else {
                    throw UsageError(description: "invalid duration \(value)")
                }
                duration = number
            case "--rows":
                guard let number = Int(value), number > 0 else { throw UsageError(description: "invalid rows \(value)") }
                rows = number
            case "--config":
                config = try SimConfig.load(from: URL(fileURLWithPath: value))
            case "--save":
                destination = URL(fileURLWithPath: value)
            default:
                throw UsageError(description: "unknown option \(option)")
            }
        }
    }

    func run() throws {
        let organism = Organism(seed: seed, config: config)
        let baseline = Self.footprint()
        let ticks = Int((duration / config.timeStep).rounded())
        print("seed \(seed), \(duration) s simulated; births, deaths and regenerations are per row, "
            + "births include regenerations")
        print(Self.line(["age", "births", "deaths", "regen", "collapse", "living", "active", "dormant", "dead",
                         "retained", "engulf%", "extent", "trunkL", "trunkR", "energy", "income", "vigor", "membr", "fans",
                         "ms/step", "max ms", "MB"]))
        var before = organism.stats
        for row in 1...rows {
            let target = ticks * row / rows
            let steps = target - organism.tick
            guard steps > 0 else { continue }
            var slowest = 0.0, total = 0.0
            for _ in 0..<steps {
                let start = DispatchTime.now().uptimeNanoseconds
                organism.step()
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                slowest = max(slowest, elapsed)
                total += elapsed
            }
            _ = organism.drainArchive()
            let now = organism.stats
            func whole(_ value: Int) -> String { String(value) }
            func decimal(_ value: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", value) }
            print(Self.line([
                decimal(now.age, 0), whole(now.births - before.births), whole(now.deaths - before.deaths),
                whole(now.regenerations - before.regenerations), whole(now.collapses - before.collapses),
                whole(now.living), whole(now.active), whole(now.dormant), whole(now.dead), whole(now.retained),
                decimal(100 * Double(now.engulfed) / Double(max(now.living, 1)), 0), decimal(Self.extent(organism), 1),
                decimal(organism.root.length, 1), decimal(organism.root.radius, 2), decimal(now.totalEnergy, 0),
                decimal(now.income, 1), decimal(now.meanVigor, 2), whole(now.membranes), whole(now.fans),
                decimal(total / Double(steps), 2), decimal(slowest, 1), decimal(Double(Self.footprint() - baseline) / 1_048_576, 0),
            ]))
            fflush(stdout)
            before = now
        }
        print("in all: \(before.milestones) milestone births, \(before.regenerations) regenerations, "
            + "\(before.deaths) deaths, \(before.collapses) collapses, \(before.fused) fused now, "
            + "generation \(before.deepestLivingGeneration), \(before.activeLineages) lineages, "
            + "digest \(String(organism.stateDigest(), radix: 16))")
        if let destination { try SaveFile(organism: organism, life: UUID()).encode().write(to: destination) }
    }

    /// Largest distance of any tip from the origin.
    private static func extent(_ organism: Organism) -> Double {
        organism.branches.map { simd_length($0.sample(at: $0.length).position) }.max() ?? 0
    }

    private static func line(_ cells: [String]) -> String {
        cells.map { String(repeating: " ", count: max(0, 8 - $0.count)) + $0 }.joined(separator: " ")
    }

    /// Memory the system charges to this process, in bytes.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
