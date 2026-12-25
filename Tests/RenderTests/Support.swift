import Foundation
import Metal
import Testing
import simd
@testable import MorphoCore
@testable import MorphoRender

/// The tests that need a GPU are skipped, and say so, where there is none.
let hasGPU = MTLCreateSystemDefaultDevice() != nil
let noGPU: Comment = "there is no Metal device here"

/// One at a time: the GPU is one, and time on it is what some tests wait for.
@Suite(.serialized) struct RenderTests {}

/// Where the key light stands in tests.
let noon = SIMD3<Double>(-0.5, 0.8, 0.4)

/// Chance that is the same in every run.
struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = (state ^ (state >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

func grown(seed: UInt64, to age: Double, config: SimConfig = .standard) -> Organism {
    let organism = Organism(seed: seed, config: config)
    organism.advance(ticks: Int((age / organism.config.timeStep).rounded()))
    return organism
}

extension NodeStore {
    /// What a limb is when all changes are over, as it is on the GPU, without what depends on slots.
    struct Settled: Equatable {
        var record: LimbRecord
        var host: BranchID?
        var shapes: [NodeShape]
        var girths: [Float]
        var origins: [SIMD4<Float>]
        var collar: Collar

        /// Whether two agree: exactly in all geometry but the radii of what decays, and otherwise as
        /// closely as the organism reports changes. It looks only from time to time whether one has
        /// passed its step, see `Organism.changedBranches`, and by then it may have gone on as far again.
        func agrees(with other: Settled) -> Bool {
            func isNear(_ member: KeyPath<LimbRecord, Float>, _ step: Float) -> Bool {
                abs(record[keyPath: member] - other.record[keyPath: member]) <= 2 * step
            }
            guard isNear(\.life.glow, 0.05), isNear(\.life.vigor, 0.05), isNear(\.life.damage, 0.05), isNear(\.life.porosity, 0.05),
                  isNear(\.life.decay, 0.01), isNear(\.life.foot, 0.02), girths.count == other.girths.count,
                  zip(girths, other.girths).allSatisfy({ abs($0 - $1) <= 2 * 0.01 * max($0, $1) }) else { return false }
            var same = self
            same.girths = other.girths
            for member in [\LimbRecord.life.glow, \.life.vigor, \.life.damage, \.life.porosity, \.life.decay, \.life.foot] {
                same.record[keyPath: member] = other.record[keyPath: member]
            }
            return same == other
        }
    }

    func settled(on queue: MTLCommandQueue) -> [BranchID: Settled] {
        let commands = queue.makeCommandBuffer()!
        staging.flush(into: commands)
        let blit = commands.makeBlitCommandEncoder()!
        func copy(_ buffer: MTLBuffer) -> MTLBuffer {
            let result = queue.device.makeBuffer(length: buffer.length, options: .storageModeShared)!
            blit.copy(from: buffer, sourceOffset: 0, to: result, destinationOffset: 0, size: buffer.length)
            return result
        }
        let copies = [records.buffer, shapes.buffer, girths.buffer, origins.buffer].map(copy)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        func read<Element>(_ copy: MTLBuffer, _ type: Element.Type, _ range: Range<Int>) -> [Element] {
            Array(UnsafeBufferPointer(start: copy.contents().bindMemory(to: type, capacity: range.upperBound) + range.lowerBound,
                                      count: range.count))
        }
        let ids = Dictionary(uniqueKeysWithValues: limbs.map { (UInt32($0.index), $0.id) })
        return Dictionary(uniqueKeysWithValues: limbs.map { limb in
            var record = read(copies[0], LimbRecord.self, limb.index..<limb.index + 1)[0]
            let first = Int(record.firstNode), nodes = first..<first + Int(record.nodeCount) + 3
            let pages = first / Self.nodesPerPage..<(nodes.upperBound - 1) / Self.nodesPerPage + 1
            let host = record.host == LimbRecord.noLimb ? nil : ids[record.host]
            record.firstNode = 0
            record.host = 0
            // These say how it came to be so.
            record.lengthBefore = 0
            (record.lengthTick, record.girthTick, record.rootTick) = (0, 0, 0)
            (record.lengthTicks, record.girthTicks, record.rootTicks) = (0, 0, 0)
            record.rootBefore = LimbRoot()
            (record.lifeTick, record.lifeBefore) = (0, LimbLife())
            return (limb.id, Settled(record: record, host: host, shapes: read(copies[1], NodeShape.self, nodes),
                                     girths: read(copies[2], NodeGirth.self, nodes).map(\.now),
                                     origins: read(copies[3], SIMD4<Float>.self, pages), collar: limb.collar))
        })
    }
}
