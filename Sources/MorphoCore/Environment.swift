import Foundation
import simd

/// The renewable resource around the organism: slow travelling waves of richness, with
/// periods that never line up, less what tips have recently taken from each place.
///
/// Reading and taking are local. Because emptied places recover slowly, regions fall
/// into rest and wake again out of this field, at no fixed times.
struct Environment {
    private struct Wave {
        var direction: SIMD3<Double>
        var frequency, phase, amplitude: Double
    }

    /// One collector's request in one place, in energy per second.
    struct Claim {
        /// Index of the branch.
        var collector: Int
        var place: SIMD3<Double>
        var rate: Double
    }

    private var waves: [Wave]
    private let recovery: Double
    private let capacity: Double
    /// Share of each cell's energy that has been taken, 0 to 1.
    private(set) var deficits: [Float]
    /// Energy per second that was asked of each cell in the latest turn. Collectors in
    /// one place compete, and each gets less the more there are.
    private(set) var demand: [Float]
    private let yield: Double
    /// Whether there is water everywhere. The cells then stand for places that lie 200 units apart as well, which is about as far as
    /// the body reaches, so that at most its outermost tips share their water with the other end; and long before it comes to the next of them the last one has recovered.
    private let isBoundless: Bool

    static let cellSize = 5.0
    private static let side = 40
    /// Distance from the origin beyond which there is nothing to live on.
    static let reach = 95.0

    init(config: SimConfig) {
        var random = RandomStream(seed: config.seed, label: "environment")
        waves = (0..<8).map { _ in
            var direction = SIMD3<Double>.zero
            repeat {
                direction = SIMD3(random.range(-1, 1), random.range(-1, 1), random.range(-1, 1))
            } while simd_length(direction) > 1 || simd_length(direction) < 0.1
            // Wavelengths of 25 to 60 units, periods of 7 to 30 minutes.
            return Wave(direction: simd_normalize(direction) * 2 * .pi / random.range(25, 60),
                        frequency: 2 * .pi / random.range(420, 1800), phase: random.range(0, 2 * .pi),
                        amplitude: random.range(0.6, 1))
        }
        recovery = config.environmentRecovery
        capacity = config.environmentCapacity
        deficits = Array(repeating: 0, count: Self.side * Self.side * Self.side)
        demand = deficits
        yield = config.environmentYield
        isBoundless = config.succession != nil
    }

    /// Moves the waves. The cells come again every 200 units, so by a multiple of that it is the same water elsewhere. For tests.
    mutating func move(by shift: SIMD3<Double>) {
        for index in waves.indices { waves[index].phase -= simd_dot(waves[index].direction, shift) }
    }

    /// What grows back everywhere, 0 to 1.
    func richness(at point: SIMD3<Double>, time: Double) -> Double {
        let distance = simd_length(point)
        guard distance < Self.reach || isBoundless else { return 0 }
        var sum = 0.0
        for wave in waves {
            sum += wave.amplitude * sin(simd_dot(wave.direction, point) + wave.frequency * time + wave.phase)
        }
        let x = min(max(0.5 + 0.25 * sum, 0), 1)
        let edge = isBoundless ? 1 : min(1, (Self.reach - distance) / 25)
        // Lean regions still feed what is at rest there, but not its growth.
        return (0.3 + 0.7 * x * x * (3 - 2 * x)) * edge
    }

    /// What a tip finds here now, 0 to 1.
    func availability(at point: SIMD3<Double>, time: Double) -> Double {
        guard let cell = cell(point) else { return 0 }
        return richness(at: point, time: time) * (1 - Double(deficits[cell]))
            * yield / (yield + Double(demand[cell]))
    }

    /// Replaces the demand of the latest turn by that of `claims`, in energy per second.
    mutating func compete(_ claims: [Claim]) {
        for index in demand.indices { demand[index] = 0 }
        for claim in claims {
            if let cell = cell(claim.place) { demand[cell] += Float(claim.rate) }
        }
    }

    /// The direction in which more is to be found, with a length of 0 to 1.
    func opportunity(at point: SIMD3<Double>, time: Double) -> SIMD3<Double> {
        var slope = SIMD3<Double>.zero
        for axis in 0..<3 {
            var offset = SIMD3<Double>.zero
            offset[axis] = Self.cellSize
            slope[axis] = availability(at: point + offset, time: time) - availability(at: point - offset, time: time)
        }
        let length = simd_length(slope)
        return length > 0 ? slope / length * min(1, 2 * length) : .zero
    }

    mutating func take(_ energy: Double, at point: SIMD3<Double>) {
        guard let cell = cell(point) else { return }
        deficits[cell] = min(max(deficits[cell] + Float(energy / capacity), 0), 1)
    }

    mutating func recover(for duration: Double) {
        let factor = Float(exp(-duration / recovery))
        for index in deficits.indices { deficits[index] *= factor }
    }

    private func cell(_ point: SIMD3<Double>) -> Int? {
        var cell = (point / Self.cellSize).rounded(.down) + Double(Self.side / 2)
        if isBoundless { cell -= Double(Self.side) * (cell / Double(Self.side)).rounded(.down) }
        guard cell.min() >= 0, cell.max() < Double(Self.side) else { return nil }
        return (Int(cell.x) * Self.side + Int(cell.y)) * Self.side + Int(cell.z)
    }

    func digest(into digest: inout StateDigest) {
        for (index, value) in (deficits + demand).enumerated() where value != 0 {
            digest.add(index)
            digest.add(Double(value))
        }
    }

    /// The waves follow from the seed.
    func write(to writer: inout ByteWriter) {
        deficits.forEach { writer.put($0) }
        demand.forEach { writer.put($0) }
    }

    init(reading reader: inout ByteReader, config: SimConfig) throws {
        self.init(config: config)
        for index in deficits.indices { deficits[index] = try reader.float() }
        for index in demand.indices { demand[index] = try reader.float() }
        try reader.require(deficits.allSatisfy { $0 >= 0 && $0 <= 1 } && demand.allSatisfy { $0 >= 0 }, "environment")
    }
}
