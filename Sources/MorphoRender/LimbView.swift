import Metal

/// Works out the form of collars.
struct CollarPipelines {
    typealias Span = (buffer: MTLBuffer, offset: Int)
    /// Collars that share a grid, and where they are and go.
    struct Work {
        let count: Int, grid: Culling.Grid
        let pieces: Span, columns: Span, restColumns: Span, places: Span
    }

    private let columns: MTLComputePipelineState, skins: MTLComputePipelineState, places: MTLComputePipelineState

    init(device: MTLDevice, library: MTLLibrary) throws {
        columns = try device.makeComputePipelineState(function: library.makeFunction(name: "collarColumn")!)
        skins = try device.makeComputePipelineState(function: library.makeFunction(name: "collarSkins")!)
        places = try device.makeComputePipelineState(function: library.makeFunction(name: "collarPlaces")!)
    }

    /// Collars as they are at rest, for what is drawn on them, and as they are drawn. `encoder` has all else that the shaders ask for, and is a
    /// concurrent one: each step is a long chain of reads, so that it takes hardly longer for all grids at once than for a single one.
    func shape(_ work: [Work], girths: MTLBuffer, rest: MTLBuffer, with encoder: MTLComputeCommandEncoder) {
        for step in 0..<2 {
            if step == 1 { encoder.memoryBarrier(scope: .buffers) }
            for one in work {
                var grid = PieceGrid(level: UInt32(one.grid.level), rows: UInt32(one.grid.rows))
                encoder.setBuffer(one.pieces.buffer, offset: one.pieces.offset, index: 5)
                encoder.setBytes(&grid, length: MemoryLayout<PieceGrid>.stride, index: 6)
                encoder.setBuffer(one.places.buffer, offset: one.places.offset, index: 8)
                let size = step == 0 ? MTLSize(width: 1 << one.grid.level, height: one.count, depth: 1) : MTLSize(width: 1 << one.grid.level, height: one.grid.rows, depth: one.count)
                // Skins and places write different parts of the same `CollarPlace`s.
                for (girths, lines, pipeline) in [(rest, one.restColumns, skins), (girths, one.columns, places)] {
                    encoder.setBuffer(girths, offset: 0, index: 3)
                    encoder.setBuffer(lines.buffer, offset: lines.offset, index: 7)
                    encoder.setComputePipelineState(step == 0 ? columns : pipeline)
                    encoder.dispatchThreads(size, threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                }
            }
        }
    }
}

/// What it takes to draw the limbs from one place: which pieces are chosen, and memory for them.
/// The picture has one, and each map of shadows.
final class LimbView {
    /// Room for `framesInFlight` frames.
    private var pieceBuffers: [MTLBuffer]
    private(set) var culling = Culling()
    private(set) var batches: [Batch] = []
    /// Written by the GPU at the start of every frame, and only used within it. Nil if this view
    /// does without collars.
    private let collars: (columns: GPUBuffer<CollarColumn>, restColumns: GPUBuffer<CollarColumn>, places: GPUBuffer<CollarPlace>)?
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
                                try GPUBuffer(device: device, capacity: 1 << 14, label: "columns of collars at rest"),
                                try GPUBuffer(device: device, capacity: 1 << 17, label: "places of collars")) : nil
    }

    var bytes: Int {
        pieceBuffers.reduce(0) { $0 + $1.length } + (collars.map { $0.columns.buffer.length + $0.restColumns.buffer.length + $0.places.buffer.length } ?? 0)
    }

    func choose(from limbs: ContiguousArray<NodeStore.Limb>, frustum: Frustum, frame: FrameUniforms, detail: Culling.Detail, departed: Departed = Departed()) {
        culling.choose(from: limbs, frustum: frustum, frame: frame, detail: detail, departed: departed)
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
        try collars?.restColumns.reserve(columnCount)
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

    /// `limbs` are as they are drawn, and `rest` are their girths before they breathe. `encoder` must be a concurrent one.
    func shapeCollars(_ uniforms: FrameUniforms, slot: Int, limbs: [MTLBuffer], rest: MTLBuffer, pipelines: CollarPipelines, with encoder: MTLComputeCommandEncoder) {
        guard let collars else { return }
        var uniforms = uniforms
        encoder.setBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in limbs.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
        pipelines.shape(batches.compactMap { batch in
            batch.collars.map {
                CollarPipelines.Work(count: batch.count, grid: batch.grid, pieces: (pieceBuffers[slot], batch.pieces), columns: (collars.columns.buffer, $0.columns),
                                     restColumns: (collars.restColumns.buffer, $0.columns), places: (collars.places.buffer, $0.places))
            }
        }, girths: limbs[2], rest: rest, with: encoder)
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
