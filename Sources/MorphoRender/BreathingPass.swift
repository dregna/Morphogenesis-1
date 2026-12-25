import Metal

/// Limbs swell a little as they breathe. That is only drawn, the organism itself does not change: before anything else is done
/// with a frame the radii of all nodes are copied, and those of the limbs that swell now are written anew. All passes go by the copy,
/// so that shadows, occlusion, collars, sheets and the picture agree on the form.
final class BreathingPass {
    private let swell: MTLComputePipelineState
    private let girths: GPUBuffer<NodeGirth>

    init(device: MTLDevice, library: MTLLibrary) throws {
        swell = try device.makeComputePipelineState(function: library.makeFunction(name: "swellGirths")!)
        girths = try GPUBuffer(device: device, capacity: NodeStore.nodesPerPage, label: "swollen girths")
    }

    var bytes: Int { girths.buffer.length }

    /// Makes room for `store`, if any limb swells.
    func prepare(_ store: NodeStore, flows: [LimbFlow]) throws {
        if flows.contains(where: { $0.stir > 0 }) { try girths.reserve(store.girths.capacity) }
    }

    /// The girths to draw a frame with. `flowBuffer` holds `flows`.
    func encode(_ frame: FrameUniforms, store: NodeStore, flows: [LimbFlow], flowBuffer: MTLBuffer, look: LookUniforms, into commands: MTLCommandBuffer,
                timer: PassTimer?) -> MTLBuffer {
        let limbs = store.limbs.filter { flows[$0.index].stir > 0 }
        guard !limbs.isEmpty else { return store.girths.buffer }
        let blit = commands.makeBlitCommandEncoder()!
        blit.label = "girths"
        blit.copy(from: store.girths.buffer, sourceOffset: 0, to: girths.buffer, destinationOffset: 0, size: store.girths.buffer.length)
        blit.endEncoding()
        let encoder = commands.makeComputeCommandEncoder()!
        encoder.label = "breathing"
        timer?.start("breathing", encoder)
        var frame = frame, look = look
        encoder.setComputePipelineState(swell)
        encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setBuffer(store.records.buffer, offset: 0, index: 1)
        encoder.setBuffer(flowBuffer, offset: 0, index: 2)
        encoder.setBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 3)
        encoder.setBuffer(store.girths.buffer, offset: 0, index: 4)
        encoder.setBuffer(girths.buffer, offset: 0, index: 5)
        encoder.setBuffer(store.shapes.buffer, offset: 0, index: 7)
        encoder.setBuffer(store.origins.buffer, offset: 0, index: 8)
        for limb in limbs {
            var index = UInt32(limb.index)
            encoder.setBytes(&index, length: 4, index: 6)
            // With the node before the first and the two after the last, see `LimbRecord.firstNode`.
            encoder.dispatchThreads(MTLSize(width: Int(limb.record.nodeCount) + 3, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        }
        timer?.stop(encoder)
        encoder.endEncoding()
        return girths.buffer
    }
}
