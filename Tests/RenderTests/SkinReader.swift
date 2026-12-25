import Metal
import MorphoCamera
import simd
@testable import MorphoCore
@testable import MorphoRender

/// Lets the GPU work out the surface just as for a picture, and reads it back.
final class SkinReader {
    struct Vertex {
        var x: Float, y: Float, z: Float
        var normalX: Float, normalY: Float, normalZ: Float
        /// Of the limb's own skin, and of the host's: cosine and sine about it, arc length, radius.
        var skin: (Float, Float, Float, Float)
        var hostSkin: (Float, Float, Float, Float)
        var hostShare: Float
        var place: SIMD3<Float> { SIMD3(x, y, z) }
        var normal: SIMD3<Float> { SIMD3(normalX, normalY, normalZ) }
    }

    /// One piece: a grid of `rows + 1` rings of `columns` vertices. Places are relative to `eye`.
    struct Skin {
        let limb: NodeStore.Limb
        let piece: SurfacePiece
        let columns: Int, rows: Int
        let vertices: ArraySlice<Vertex>
        subscript(row: Int, column: Int) -> Vertex { vertices[vertices.startIndex + row * columns + column % columns] }
    }

    static let kernel = """

        struct ReadVertex { packed_float3 place, normal; packed_float4 skin, hostSkin; float hostShare; };

        kernel void readSkin(uint3 id [[thread_position_in_grid]],
                             constant FrameUniforms &frame [[buffer(0)]],
                             const device LimbRecord *records [[buffer(1)]],
                             const device NodeShape *shapes [[buffer(2)]],
                             const device NodeGirth *girths [[buffer(3)]],
                             const device float4 *origins [[buffer(4)]],
                             const device SurfacePiece *pieces [[buffer(5)]],
                             constant PieceGrid &grid [[buffer(6)]],
                             const device CollarColumn *columns [[buffer(7)]],
                             const device CollarPlace *places [[buffer(8)]],
                             device ReadVertex *result [[buffer(9)]], const device NodeGirth *rest [[buffer(10)]]) {
            Limbs limbs = { records, shapes, girths, origins, frame };
            Collar collar = { columns + (id.z << grid.level), places + ((id.z * grid.rows) << grid.level) };
            SurfacePoint point = surfacePoint(limbs, rest, pieces[id.z], collar, id.y, id.x, grid);
            result[((id.z * (grid.rows + 1) + id.y) << grid.level) + id.x] = {
                point.place, point.normal, float4(point.skin.bearing, point.skin.along, point.skin.radius),
                float4(point.hostSkin.bearing, point.hostSkin.along, point.hostSkin.radius), point.hostShare
            };
        }
        """

    let renderer: Renderer
    private let columns: MTLComputePipelineState, places: MTLComputePipelineState, skin: MTLComputePipelineState

    init(device: MTLDevice) throws {
        renderer = try Renderer(device: device)
        let library = try ShaderLibrary.make(device: device, appending: Self.kernel)
        columns = try device.makeComputePipelineState(function: library.makeFunction(name: "collarColumn")!)
        places = try device.makeComputePipelineState(function: library.makeFunction(name: "collarPlaces")!)
        skin = try device.makeComputePipelineState(function: library.makeFunction(name: "readSkin")!)
    }

    /// `frame` is what a picture would be drawn with. `level` is that of the grid. `girths` are those that `swollen` gives, or else those at rest.
    func read(_ pieces: [(limb: NodeStore.Limb, piece: SurfacePiece)], level: Int, rows: Int, frame: FrameUniforms, girths: MTLBuffer? = nil) throws -> [Skin] {
        guard !pieces.isEmpty else { return [] }
        let device = renderer.device, columns = 1 << level, size = columns * (rows + 1)
        var frame = frame, grid = PieceGrid(level: UInt32(level), rows: UInt32(rows))
        let commands = renderer.queue.makeCommandBuffer()!
        renderer.store.staging.flush(into: commands)
        let input = device.makeBuffer(bytes: pieces.map(\.piece), length: pieces.count * MemoryLayout<SurfacePiece>.stride)!
        let curves = device.makeBuffer(length: pieces.count * columns * MemoryLayout<CollarColumn>.stride, options: .storageModePrivate)!
        let spots = device.makeBuffer(length: pieces.count * columns * rows * MemoryLayout<CollarPlace>.stride, options: .storageModePrivate)!
        let output = device.makeBuffer(length: pieces.count * size * MemoryLayout<Vertex>.stride, options: .storageModeShared)!
        let encoder = commands.makeComputeCommandEncoder()!
        encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for (index, buffer) in renderer.limbBuffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index + 1) }
        encoder.setBuffer(renderer.limbBuffers[2], offset: 0, index: 10)
        if let girths { encoder.setBuffer(girths, offset: 0, index: 3) }
        encoder.setBuffer(input, offset: 0, index: 5)
        encoder.setBytes(&grid, length: MemoryLayout<PieceGrid>.stride, index: 6)
        encoder.setBuffer(curves, offset: 0, index: 7)
        encoder.setBuffer(spots, offset: 0, index: 8)
        encoder.setBuffer(output, offset: 0, index: 9)
        let group = MTLSize(width: 4, height: 4, depth: 4)
        if pieces.allSatisfy({ $0.piece.kind == SurfacePiece.collar }) {
            encoder.setComputePipelineState(self.columns)
            encoder.dispatchThreads(MTLSize(width: columns, height: pieces.count, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            encoder.setComputePipelineState(places)
            encoder.dispatchThreads(MTLSize(width: columns, height: rows, depth: pieces.count), threadsPerThreadgroup: group)
        }
        encoder.setComputePipelineState(skin)
        encoder.dispatchThreads(MTLSize(width: columns, height: rows + 1, depth: pieces.count), threadsPerThreadgroup: group)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        let all = Array(UnsafeBufferPointer(start: output.contents().bindMemory(to: Vertex.self, capacity: pieces.count * size),
                                            count: pieces.count * size))
        return pieces.enumerated().map { index, item in
            Skin(limb: item.limb, piece: item.piece, columns: columns, rows: rows, vertices: all[(index * size)..<((index + 1) * size)])
        }
    }

    /// All collars there are, whatever their size on screen.
    func collars(level: Int, rows: Int, frame: FrameUniforms, girths: MTLBuffer? = nil) throws -> [Skin] {
        try read(renderer.store.limbs.compactMap { limb in
            Culling.collar(of: limb, frame: frame).map { (limb, $0) }
        }, level: level, rows: rows, frame: frame, girths: girths)
    }

    /// See `Renderer.swollen`.
    func swollen(_ frame: FrameUniforms) throws -> MTLBuffer { try renderer.swollen(frame) }
}

extension Renderer {
    /// All girths as they are drawn while limbs breathe, for the processor to read as well.
    func swollen(_ frame: FrameUniforms) throws -> MTLBuffer {
        let look = LookUniforms(LookConfig()), flows = store.flows(at: frame, look: look)
        let pass = try BreathingPass(device: device, library: ShaderLibrary.make(device: device)), commands = queue.makeCommandBuffer()!
        store.staging.flush(into: commands)
        try pass.prepare(store, flows: flows)
        let source = pass.encode(frame, store: store, flows: flows, flowBuffer: device.makeBuffer(bytes: flows, length: flows.count * MemoryLayout<LimbFlow>.stride)!,
                                 look: look, into: commands, timer: nil)
        let copy = device.makeBuffer(length: store.girths.buffer.length, options: .storageModeShared)!, blit = commands.makeBlitCommandEncoder()!
        blit.copy(from: source, sourceOffset: 0, to: copy, destinationOffset: 0, size: copy.length)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return copy
    }
}
