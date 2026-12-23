import Metal

/// How long the GPU spent on a pass.
public struct PassTime: Equatable, Sendable {
    public let name: String
    public internal(set) var seconds: Double
}

/// Measures the passes of a frame. It makes them wait for each other, so it is for measuring only.
final class PassTimer {
    private let samples: MTLCounterSampleBuffer
    private var names: [String] = []
    private var isOpen = false
    private static let capacity = 128

    /// Nil where the GPU cannot do it.
    init?(device: MTLDevice) {
        guard device.supportsCounterSampling(.atDrawBoundary), device.supportsCounterSampling(.atDispatchBoundary),
              let set = device.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue }) else { return nil }
        let descriptor = MTLCounterSampleBufferDescriptor()
        descriptor.counterSet = set
        descriptor.sampleCount = Self.capacity
        descriptor.storageMode = .shared
        guard let samples = try? device.makeCounterSampleBuffer(descriptor: descriptor) else { return nil }
        self.samples = samples
    }

    func reset() { names = [] }

    /// Several passes of one name are added up.
    func start(_ name: String, _ encoder: MTLRenderCommandEncoder) {
        guard begin(name) else { return }
        encoder.sampleCounters(sampleBuffer: samples, sampleIndex: 2 * names.count - 2, barrier: true)
    }

    func stop(_ encoder: MTLRenderCommandEncoder) {
        guard isOpen else { return }
        encoder.sampleCounters(sampleBuffer: samples, sampleIndex: 2 * names.count - 1, barrier: true)
    }

    func start(_ name: String, _ encoder: MTLComputeCommandEncoder) {
        guard begin(name) else { return }
        encoder.sampleCounters(sampleBuffer: samples, sampleIndex: 2 * names.count - 2, barrier: true)
    }

    func stop(_ encoder: MTLComputeCommandEncoder) {
        guard isOpen else { return }
        encoder.sampleCounters(sampleBuffer: samples, sampleIndex: 2 * names.count - 1, barrier: true)
    }

    private func begin(_ name: String) -> Bool {
        isOpen = 2 * names.count + 2 <= Self.capacity
        if isOpen { names.append(name) }
        return isOpen
    }

    /// Once the frame is complete. Timestamps are nanoseconds on this kind of GPU.
    func result() -> [PassTime] {
        guard !names.isEmpty, let data = try? samples.resolveCounterRange(0..<2 * names.count) else { return [] }
        let stamps = data.withUnsafeBytes { Array($0.bindMemory(to: MTLCounterResultTimestamp.self)) }
        var times: [PassTime] = []
        for (index, name) in names.enumerated() {
            let seconds = Double(stamps[2 * index + 1].timestamp &- stamps[2 * index].timestamp) / 1e9
            if let known = times.firstIndex(where: { $0.name == name }) {
                times[known].seconds += seconds
            } else {
                times.append(PassTime(name: name, seconds: seconds))
            }
        }
        return times
    }
}
