import Metal

/// What it takes to draw the limbs from one place: which pieces are chosen, and memory for them.
/// The picture has one, and each map of shadows.
final class LimbView {
    /// Room for `framesInFlight` frames.
    private var pieceBuffers: [MTLBuffer]
    private(set) var culling = Culling()
    private(set) var batches: [Batch] = []
    /// Written by the GPU at the start of every frame, and only used within it. Nil if this view
    /// does without collars.
    private let collars: (columns: GPUBuffer<CollarColumn>, places: GPUBuffer<CollarPlace>)?
    private let device: MTLDevice, tally: DrawTally

    /// A draw call: which pieces, and where their collars are if they have any.
    struct Batch {
        let index: Int
        let grid: Culling.Grid
        let count: Int
        /// Into the buffer of pieces, in bytes.
        let pieces: Int
        /// Into the buffers of collars, in bytes.
        let collars: (columns: Int, places: Int)?
    }

    init(device: MTLDevice, tally: DrawTally, framesInFlight: Int, hasCollars: Bool) throws {
        (self.device, self.tally) = (device, tally)
        pieceBuffers = try (0..<framesInFlight).map { _ in try Self.pieceBuffer(device, count: 1 << 12) }
        collars = hasCollars ? (try GPUBuffer(device: device, capacity: 1 << 14, label: "columns of collars"),
                                try GPUBuffer(device: device, capacity: 1 << 17, label: "places of collars")) : nil
    }

    var bytes: Int {
        pieceBuffers.reduce(0) { $0 + $1.length } + (collars.map { $0.columns.buffer.length + $0.places.buffer.length } ?? 0)
    }

    func choose(from limbs: ContiguousArray<NodeStore.Limb>, frustum: Frustum, frame: FrameUniforms, detail: Culling.Detail) {
        culling.choose(from: limbs, frustum: frustum, frame: frame, detail: detail)
    }

    /// Decides on the draw calls and makes room for all they need.
    func prepare(slot: Int) throws {
        let needed = culling.pieceCount
        if pieceBuffers[slot].length < needed * MemoryLayout<SurfacePiece>.stride {
            pieceBuffers[slot] = try Self.pieceBuffer(device, count: needed * 3 / 2)
        }
        batches = []
        var first = 0, columnCount = 0, placeCount = 0
        for (index, grid) in Culling.grids.enumerated() where !culling.pieces[index].isEmpty {
            let count = culling.pieces[index].count, offset = first * MemoryLayout<SurfacePiece>.stride
            first += count
            let isCollar = index >= Culling.levels.count
            batches.append(Batch(index: index, grid: grid, count: count, pieces: offset,
                                 collars: isCollar ? (columnCount * MemoryLayout<CollarColumn>.stride, placeCount * MemoryLayout<CollarPlace>.stride) : nil))
            guard isCollar else { continue }
            columnCount += count << grid.level
            placeCount += count * grid.rows << grid.level
        }
        try collars?.columns.reserve(columnCount)
        try collars?.places.reserve(placeCount)
    }

    /// The memory of `slot` must be out of use.
    func fill(slot: Int) {
        for batch in batches {
            culling.pieces[batch.index].withUnsafeBytes {
                pieceBuffers[slot].contents().advanced(by: batch.pieces).copyMemory(from: $0.baseAddress!, byteCount: $0.count)
            }
        }
    }

    var hasCollarsToShape: Bool { batches.contains { $0.collars != nil } }

    func shapeCollars(_ uniforms: FrameUniforms, slot: Int, limbs: [MTLBuffer], columnPipeline: MTLComputePipelineState,
                      placePipeline: MTLComputePipelineState, with encoder: MTLComputeCommandEncoder) {
        guard let collars else { return }
        var uniforms = uniforms
        encoder.setBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in limbs.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
        for batch in batches {
            guard let offsets = batch.collars else { continue }
            var grid = PieceGrid(level: UInt32(batch.grid.level), rows: UInt32(batch.grid.rows))
            encoder.setBuffer(pieceBuffers[slot], offset: batch.pieces, index: 5)
            encoder.setBytes(&grid, length: MemoryLayout<PieceGrid>.stride, index: 6)
            encoder.setBuffer(collars.columns.buffer, offset: offsets.columns, index: 7)
            encoder.setBuffer(collars.places.buffer, offset: offsets.places, index: 8)
            encoder.setComputePipelineState(columnPipeline)
            encoder.dispatchThreads(MTLSize(width: 1 << batch.grid.level, height: batch.count, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            encoder.setComputePipelineState(placePipeline)
            encoder.dispatchThreads(MTLSize(width: 1 << batch.grid.level, height: batch.grid.rows, depth: batch.count),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
    }

    /// Draws all pieces, the largest first, since they are mostly the nearest and hide others.
    /// `pipeline` is asked for each grid; those it has none for are left out.
    func draw(_ uniforms: FrameUniforms, slot: Int, limbs: [MTLBuffer], indices: [MTLBuffer], with encoder: MTLRenderCommandEncoder,
              pipeline: (Culling.Grid) -> MTLRenderPipelineState?) {
        var uniforms = uniforms
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in limbs.enumerated() { encoder.setVertexBuffer(buffer, offset: 0, index: index + 1) }
        // Without collars nothing reads these, but the shaders name them, and Metal wants something there.
        encoder.setVertexBuffer(collars?.columns.buffer ?? pieceBuffers[slot], offset: 0, index: 7)
        encoder.setVertexBuffer(collars?.places.buffer ?? pieceBuffers[slot], offset: 0, index: 8)
        for batch in batches.sorted(by: { ($0.grid.level, $0.index) > ($1.grid.level, $1.index) }) {
            guard let state = pipeline(batch.grid) else { continue }
            var grid = PieceGrid(level: UInt32(batch.grid.level), rows: UInt32(batch.grid.rows))
            encoder.setRenderPipelineState(state)
            encoder.setVertexBuffer(pieceBuffers[slot], offset: batch.pieces, index: 5)
            encoder.setVertexBytes(&grid, length: MemoryLayout<PieceGrid>.stride, index: 6)
            if let offsets = batch.collars {
                encoder.setVertexBufferOffset(offsets.columns, index: 7)
                encoder.setVertexBufferOffset(offsets.places, index: 8)
            }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: 6 * batch.grid.rows << batch.grid.level,
                                          indexType: .uint16, indexBuffer: indices[batch.index],
                                          indexBufferOffset: 0, instanceCount: batch.count)
            tally.add(corners: 6 * batch.grid.rows << batch.grid.level, instances: batch.count)
        }
    }

    private static func pieceBuffer(_ device: MTLDevice, count: Int) throws -> MTLBuffer {
        guard let buffer = device.makeBuffer(length: count * MemoryLayout<SurfacePiece>.stride,
                                             options: [.storageModeShared, .cpuCacheModeWriteCombined]) else {
            throw RenderError.outOfMemory("pieces")
        }
        buffer.label = "pieces"
        return buffer
    }

    /// For each of `Culling.grids`: two triangles for every cell. Columns close to a ring, rows do not.
    static func indexBuffers(_ device: MTLDevice) throws -> [MTLBuffer] {
        try Culling.grids.map { grid in
            let columns = 1 << grid.level
            var indices: [UInt16] = []
            for row in 0..<grid.rows {
                for column in 0..<columns {
                    let next = (column + 1) % columns
                    let a = row * columns + column, b = row * columns + next
                    let c = a + columns, d = b + columns
                    indices += [a, b, c, b, d, c].map { UInt16($0) }
                }
            }
            guard let buffer = device.makeBuffer(bytes: indices, length: 2 * indices.count, options: .storageModeManaged) else {
                throw RenderError.outOfMemory("grids")
            }
            buffer.label = "grid \(columns) × \(grid.rows)"
            return buffer
        }
    }
}
