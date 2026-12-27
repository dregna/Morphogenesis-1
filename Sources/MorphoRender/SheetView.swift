import Metal

/// The programs that shape and draw sheets and strands.
struct SheetPipelines {
    let posts, edges, places, normals, strands: MTLComputePipelineState
    let sheetDepth, strandDepth, beadDepth, budDepth: MTLRenderPipelineState
    let sheetShadow, strandShadow: MTLRenderPipelineState
    /// Two triangles for every cell of a grid. Sheets are open on all sides, strands close to a ring.
    let sheetIndices: [MTLBuffer], strandIndices: [MTLBuffer]
    /// For shadows every other row will do.
    let sheetShadowIndices: [MTLBuffer], strandShadowIndices: [MTLBuffer]

    /// Those that give material, which depend on the profile.
    struct Surface {
        let sheet, strand, bead, bud, film: MTLRenderPipelineState
    }

    init(device: MTLDevice, library: MTLLibrary) throws {
        func kernel(_ name: String) throws -> MTLComputePipelineState { try device.makeComputePipelineState(function: library.makeFunction(name: name)!) }
        (posts, edges, places, normals, strands) = (try kernel("sheetPosts"), try kernel("sheetEdges"), try kernel("sheetPlaces"), try kernel("sheetNormals"), try kernel("strandPoints"))
        func depth(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
            try Renderer.limbPipeline(device, library, library.makeFunction(name: fragment), vertex: vertex)
        }
        sheetDepth = try depth("sheetVertex", "sheetDepthFragment")
        strandDepth = try depth("strandVertex", "strandDepthFragment")
        beadDepth = try depth("beadVertex", "beadDepthFragment")
        budDepth = try depth("budVertex", "beadDepthFragment")
        func shadow(_ vertex: String, _ fragment: String?) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "shadows of \(vertex)"
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
            descriptor.depthAttachmentPixelFormat = Renderer.depthFormat
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        sheetShadow = try shadow("sheetVertex", "sheetShadowFragment")
        strandShadow = try shadow("strandVertex", nil)
        sheetIndices = try SheetChoice.grids.map { try Self.indices(device, columns: Int($0.columns), rows: Int($0.rows), closes: false) }
        strandIndices = try SheetChoice.strandGrids.map { try Self.indices(device, columns: Int($0.sides), rows: Int($0.points), closes: true) }
        sheetShadowIndices = try SheetChoice.grids.map { try Self.indices(device, columns: Int($0.columns), rows: Int($0.rows), every: 2, closes: false) }
        strandShadowIndices = try SheetChoice.strandGrids.map { try Self.indices(device, columns: Int($0.sides), rows: Int($0.points), every: 2, closes: true) }
    }

    static func surface(_ device: MTLDevice, _ library: MTLLibrary, _ constants: MTLFunctionConstantValues) throws -> Surface {
        func make(_ vertex: String, _ fragment: String, blends: Renderer.Blending = .none) throws -> MTLRenderPipelineState {
            try Renderer.limbPipeline(device, library, library.makeFunction(name: fragment, constantValues: constants), vertex: vertex, hasColor: true, blending: blends)
        }
        return Surface(sheet: try make("sheetVertex", "sheetFirmFragment"), strand: try make("strandVertex", "strandFragment"),
                       bead: try make("beadVertex", "beadFragment"), bud: try make("budVertex", "beadFragment"),
                       film: try make("sheetVertex", "sheetFilmFragment", blends: .filters))
    }

    var bytes: Int { (sheetIndices + strandIndices + sheetShadowIndices + strandShadowIndices).reduce(0) { $0 + $1.length } }

    private static func indices(_ device: MTLDevice, columns: Int, rows: Int, every stride: Int = 1, closes: Bool) throws -> MTLBuffer {
        let wide = closes ? columns : columns + 1
        var indices: [UInt16] = []
        indices.reserveCapacity(6 * rows / stride * columns)
        for row in Swift.stride(from: 0, to: rows, by: stride) {
            for column in 0..<columns {
                let a = row * wide + column, b = row * wide + (column + 1) % wide, on = stride * wide
                indices += [a, b, a + on, b, b + on, a + on].map { UInt16($0) }
            }
        }
        guard let buffer = device.makeBuffer(bytes: indices, length: 2 * indices.count, options: .storageModeManaged) else { throw RenderError.outOfMemory("grids of sheets") }
        buffer.label = "grid \(columns) × \(rows)"
        return buffer
    }
}

/// What it takes to draw sheets and strands: which of them, and memory for their shape. That is worked out by
/// the GPU at the start of every frame, once for the picture and its shadows, and only used within it.
final class SheetView {
    private(set) var choice = SheetChoice()
    private var itemBuffers: [MTLBuffer]
    private let posts: GPUBuffer<SheetPosts>, columns: GPUBuffer<SheetColumn>, vertices: GPUBuffer<SheetVertex>, points: GPUBuffer<StrandPoint>
    private var batches: [Batch] = []
    private var buds: (count: Int, items: Int)?
    private let device: MTLDevice, tally: DrawTally

    private struct Batch {
        enum Kind { case sheet, strand, root, hair }
        let kind: Kind
        /// The level of detail.
        let level: Int
        let count: Int
        /// Into the buffer of items, that of vertices or points, and that of columns, in bytes.
        let items: Int, shape: Int, columns: Int
    }

    init(device: MTLDevice, tally: DrawTally, framesInFlight: Int) throws {
        (self.device, self.tally) = (device, tally)
        itemBuffers = try (0..<framesInFlight).map { _ in try Self.itemBuffer(device, count: 1 << 9) }
        posts = try GPUBuffer(device: device, capacity: 1 << 8, label: "posts of sheets")
        columns = try GPUBuffer(device: device, capacity: 1 << 10, label: "columns of sheets")
        vertices = try GPUBuffer(device: device, capacity: 1 << 12, label: "places of sheets")
        points = try GPUBuffer(device: device, capacity: 1 << 12, label: "places of strands")
    }

    var bytes: Int { itemBuffers.reduce(0) { $0 + $1.length } + posts.buffer.length + columns.buffer.length + vertices.buffer.length + points.buffer.length }
    var drawCalls: Int { batches.count }

    func choose(from sheets: [MembraneStore.Sheet], limbs: ContiguousArray<NodeStore.Limb>, departed: Departed = Departed(), frustum: Frustum, frame: FrameUniforms, look: LookUniforms,
                detail: Float, lamp: Frustum?, hasFilaments: Bool) {
        choice.choose(from: sheets, limbs: limbs, departed: departed, frustum: frustum, frame: frame, look: look, detail: detail, lamp: lamp, hasFilaments: hasFilaments)
    }

    /// Without anything to draw it needs no more memory than it has.
    func prepare(slot: Int, sheets: Int) throws {
        batches = []
        buds = nil
        let sheetStride = MemoryLayout<SheetItem>.stride, strandStride = MemoryLayout<StrandItem>.stride
        // The items of strands need to begin at multiples of their own size.
        var items = 0, vertexCount = 0, columnCount = 0, pointCount = 0
        for (level, chosen) in choice.strands.enumerated() where !chosen.isEmpty {
            batches.append(Batch(kind: .strand, level: level, count: chosen.count, items: items, shape: pointCount * MemoryLayout<StrandPoint>.stride, columns: 0))
            items += chosen.count * strandStride
            pointCount += chosen.count * (Int(SheetChoice.strandGrids[level].points) + 1)
        }
        for (level, chosen) in choice.roots.enumerated() where !chosen.isEmpty {
            batches.append(Batch(kind: .root, level: level, count: chosen.count, items: items, shape: pointCount * MemoryLayout<StrandPoint>.stride, columns: 0))
            items += chosen.count * strandStride
            pointCount += chosen.count * (Int(SheetChoice.strandGrids[level].points) + 1)
        }
        for (level, chosen) in choice.hairs.enumerated() where !chosen.isEmpty {
            batches.append(Batch(kind: .hair, level: level, count: chosen.count, items: items, shape: pointCount * MemoryLayout<StrandPoint>.stride, columns: 0))
            items += chosen.count * strandStride
            pointCount += chosen.count * (Int(SheetChoice.strandGrids[level].points) + 1)
        }
        if !choice.buds.isEmpty {
            buds = (choice.buds.count, items)
            items += choice.buds.count * strandStride
        }
        for (level, chosen) in choice.sheets.enumerated() where !chosen.isEmpty {
            let grid = SheetChoice.grids[level], wide = Int(grid.columns) + 1
            batches.append(Batch(kind: .sheet, level: level, count: chosen.count, items: items, shape: vertexCount * MemoryLayout<SheetVertex>.stride,
                                 columns: columnCount * MemoryLayout<SheetColumn>.stride))
            items += chosen.count * sheetStride
            vertexCount += chosen.count * wide * (Int(grid.rows) + 1)
            columnCount += chosen.count * wide
        }
        if itemBuffers[slot].length < items { itemBuffers[slot] = try Self.itemBuffer(device, count: items * 3 / 2 / strandStride + 1) }
        try posts.reserve(sheets)
        try columns.reserve(columnCount)
        try vertices.reserve(vertexCount)
        try points.reserve(pointCount)
    }

    /// The memory of `slot` must be out of use.
    func fill(slot: Int) {
        func copy<Item>(_ items: [Item], to offset: Int) {
            items.withUnsafeBytes { itemBuffers[slot].contents().advanced(by: offset).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
        for batch in batches {
            switch batch.kind {
            case .sheet: copy(choice.sheets[batch.level], to: batch.items)
            case .strand: copy(choice.strands[batch.level], to: batch.items)
            case .root: copy(choice.roots[batch.level], to: batch.items)
            case .hair: copy(choice.hairs[batch.level], to: batch.items)
            }
        }
        if let buds { copy(choice.buds, to: buds.items) }
    }

    var hasShapes: Bool { !batches.isEmpty }

    /// `encoder` lets what follows begin before what came earlier is done, but where told not to.
    func shape(_ uniforms: FrameUniforms, slot: Int, limbs: [MTLBuffer], sheets: MTLBuffer, flows: MTLBuffer, look: LookUniforms, pipelines: SheetPipelines,
               with encoder: MTLComputeCommandEncoder) {
        var uniforms = uniforms, look = look
        encoder.setBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in limbs.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
        encoder.setBuffer(sheets, offset: 0, index: 7)
        encoder.setBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 10)
        encoder.setBuffer(flows, offset: 0, index: 11)
        encoder.setBuffer(posts.buffer, offset: 0, index: 12)
        encoder.setComputePipelineState(pipelines.posts)
        for batch in batches where batch.kind == .sheet {
            encoder.setBuffer(itemBuffers[slot], offset: batch.items, index: 5)
            encoder.dispatchThreads(MTLSize(width: batch.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        }
        encoder.memoryBarrier(scope: .buffers)
        // Strands wait for nothing else, and the steps of all sheets are taken together.
        for batch in batches where batch.kind != .sheet {
            var grid = SheetChoice.strandGrids[batch.level]
            encoder.setBuffer(itemBuffers[slot], offset: batch.items, index: 5)
            encoder.setBytes(&grid, length: MemoryLayout<StrandGrid>.stride, index: 6)
            encoder.setBuffer(points.buffer, offset: batch.shape, index: 9)
            encoder.setComputePipelineState(pipelines.strands)
            encoder.dispatchThreads(MTLSize(width: batch.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        }
        for (step, pipeline) in [pipelines.edges, pipelines.places, pipelines.normals].enumerated() {
            if step > 0 { encoder.memoryBarrier(scope: .buffers) }
            encoder.setComputePipelineState(pipeline)
            for batch in batches where batch.kind == .sheet {
                var grid = SheetChoice.grids[batch.level]
                let wide = Int(grid.columns) + 1, rows = Int(grid.rows) + 1
                encoder.setBuffer(itemBuffers[slot], offset: batch.items, index: 5)
                encoder.setBytes(&grid, length: MemoryLayout<SheetGrid>.stride, index: 6)
                encoder.setBuffer(columns.buffer, offset: batch.columns, index: 8)
                encoder.setBuffer(vertices.buffer, offset: batch.shape, index: 9)
                if step == 0 {
                    encoder.dispatchThreads(MTLSize(width: wide, height: batch.count, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 4, depth: 1))
                } else {
                    encoder.dispatchThreads(MTLSize(width: wide, height: rows, depth: batch.count), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                }
            }
        }
    }

    /// `shift` is where the eye of the picture is, as seen from that of `uniforms`.
    private func bind(_ uniforms: FrameUniforms, shift: SIMD3<Float>, with encoder: MTLRenderCommandEncoder) {
        var uniforms = uniforms, shift = SIMD4(shift, 0)
        encoder.setVertexBytes(&shift, length: MemoryLayout<SIMD4<Float>>.stride, index: 12)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setCullMode(.none)
    }

    /// The firm tissue of sheets.
    func drawSheets(_ uniforms: FrameUniforms, slot: Int, pipeline: MTLRenderPipelineState, pipelines: SheetPipelines, shift: SIMD3<Float> = .zero, isShadow: Bool = false, with encoder: MTLRenderCommandEncoder) {
        bind(uniforms, shift: shift, with: encoder)
        encoder.setRenderPipelineState(pipeline)
        for batch in batches where batch.kind == .sheet {
            let indices = (isShadow ? pipelines.sheetShadowIndices : pipelines.sheetIndices)[batch.level]
            var grid = SheetChoice.grids[batch.level]
            encoder.setVertexBuffer(itemBuffers[slot], offset: batch.items, index: 5)
            encoder.setVertexBytes(&grid, length: MemoryLayout<SheetGrid>.stride, index: 6)
            encoder.setVertexBuffer(vertices.buffer, offset: batch.shape, index: 9)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: indices.length / 2, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0, instanceCount: batch.count)
            tally.add(corners: indices.length / 2, instances: batch.count)
        }
    }

    /// The film, one sheet after another from the farthest.
    func drawFilm(_ uniforms: FrameUniforms, slot: Int, pipeline: MTLRenderPipelineState, pipelines: SheetPipelines, with encoder: MTLRenderCommandEncoder) {
        bind(uniforms, shift: .zero, with: encoder)
        encoder.setRenderPipelineState(pipeline)
        var bound: Int?
        for (level, place, _) in choice.order {
            var grid = SheetChoice.grids[level]
            if bound != level, let batch = batches.first(where: { $0.kind == .sheet && $0.level == level }) {
                encoder.setVertexBuffer(itemBuffers[slot], offset: batch.items, index: 5)
                encoder.setVertexBytes(&grid, length: MemoryLayout<SheetGrid>.stride, index: 6)
                encoder.setVertexBuffer(vertices.buffer, offset: batch.shape, index: 9)
                bound = level
            }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: 6 * Int(grid.columns * grid.rows), indexType: .uint16, indexBuffer: pipelines.sheetIndices[level],
                                          indexBufferOffset: 0, instanceCount: 1, baseVertex: 0, baseInstance: place)
            tally.add(corners: 6 * Int(grid.columns * grid.rows))
        }
    }

    /// For a shadow only those that cast one.
    func drawStrands(_ uniforms: FrameUniforms, slot: Int, pipeline: MTLRenderPipelineState, pipelines: SheetPipelines, shift: SIMD3<Float> = .zero, isShadow: Bool = false, with encoder: MTLRenderCommandEncoder) {
        bind(uniforms, shift: shift, with: encoder)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFrontFacing(.counterClockwise)
        // They are closed, so what faces away is never seen.
        encoder.setCullMode(.back)
        for batch in batches where batch.kind == .strand || !isShadow && batch.kind != .sheet {
            var grid = SheetChoice.strandGrids[batch.level]
            encoder.setVertexBuffer(itemBuffers[slot], offset: batch.items, index: 5)
            encoder.setVertexBytes(&grid, length: MemoryLayout<StrandGrid>.stride, index: 6)
            encoder.setVertexBuffer(points.buffer, offset: batch.shape, index: 9)
            let indices = (isShadow ? pipelines.strandShadowIndices : pipelines.strandIndices)[batch.level]
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: indices.length / 2, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0, instanceCount: batch.count)
            tally.add(corners: indices.length / 2, instances: batch.count)
        }
    }

    func drawBeads(_ uniforms: FrameUniforms, slot: Int, limbs: [MTLBuffer], look: LookUniforms, beads: MTLRenderPipelineState, buds budPipeline: MTLRenderPipelineState,
                   with encoder: MTLRenderCommandEncoder) {
        var look = look
        bind(uniforms, shift: .zero, with: encoder)
        encoder.setVertexBytes(&look, length: MemoryLayout<LookUniforms>.stride, index: 10)
        encoder.setRenderPipelineState(beads)
        for batch in batches where batch.kind == .hair || batch.kind == .strand {
            var grid = SheetChoice.strandGrids[batch.level]
            encoder.setVertexBuffer(itemBuffers[slot], offset: batch.items, index: 5)
            encoder.setVertexBytes(&grid, length: MemoryLayout<StrandGrid>.stride, index: 6)
            encoder.setVertexBuffer(points.buffer, offset: batch.shape, index: 9)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: batch.count)
            tally.add(triangles: 2, instances: batch.count)
        }
        guard let buds else { return }
        for (index, buffer) in limbs.enumerated() { encoder.setVertexBuffer(buffer, offset: 0, index: index + 1) }
        encoder.setVertexBuffer(itemBuffers[slot], offset: buds.items, index: 5)
        encoder.setRenderPipelineState(budPipeline)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: buds.count)
        tally.add(triangles: 2, instances: buds.count)
    }

    private static func itemBuffer(_ device: MTLDevice, count: Int) throws -> MTLBuffer {
        guard let buffer = device.makeBuffer(length: count * MemoryLayout<StrandItem>.stride, options: [.storageModeShared, .cpuCacheModeWriteCombined]) else {
            throw RenderError.outOfMemory("lists of sheets")
        }
        buffer.label = "lists of sheets"
        return buffer
    }
}
