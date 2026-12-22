import Metal
import Testing
import simd
@testable import MorphoRender

/// The two definitions of every shared type, by what the compiler of the shaders says of its own.
struct GPUTypesTests {
    private struct Layout {
        let name: String, size: Int
        let offsets: [String: Int]

        init<T>(_ type: T.Type, _ members: [(String, PartialKeyPath<T>)]) {
            name = "\(type)"
            size = MemoryLayout<T>.stride
            offsets = Dictionary(uniqueKeysWithValues: members.map { ($0.0, MemoryLayout<T>.offset(of: $0.1)!) })
        }
    }

    private static var layouts: [Layout] {
        [
            Layout(NodeShape.self, [("place", \.x), ("normal", \.normal), ("birth", \.birth)]),
            Layout(NodeGirth.self, [("before", \.before), ("now", \.now)]),
            Layout(LimbRoot.self, [("exit", \.exit), ("end", \.end), ("seat", \.seat), ("width", \.width)]),
            Layout(LimbRecord.self, [
                ("firstNode", \.firstNode), ("nodeCount", \.nodeCount), ("host", \.host), ("spacing", \.spacing),
                ("lengthBefore", \.lengthBefore), ("length", \.length), ("lengthTick", \.lengthTick), ("lengthTicks", \.lengthTicks),
                ("girthTick", \.girthTick), ("girthTicks", \.girthTicks), ("rootTick", \.rootTick), ("rootTicks", \.rootTicks),
                ("rootBefore", \.rootBefore), ("root", \.root), ("endScale", \.endScale), ("endLength", \.endLength),
                ("bornAt", \.bornAt), ("pathDistance", \.pathDistance), ("scale", \.scale), ("state", \.state),
                ("glow", \.glow), ("vigor", \.vigor), ("damage", \.damage), ("porosity", \.porosity), ("decay", \.decay),
                ("generation", \.generation), ("pulsePhase", \.pulsePhase), ("pulseVelocity", \.pulseVelocity),
            ]),
            Layout(CollarColumn.self, [
                ("top", \.top), ("topHandle", \.topHandle), ("rimHandle", \.rimHandle), ("rim", \.rim),
                ("topAcross", \.topAcross), ("rimAcross", \.rimAcross), ("width", \.width), ("exit", \.exit),
            ]),
            Layout(CollarPlace.self, [("place", \.place), ("skin", \.skin)]),
            Layout(SurfacePiece.self, [("limb", \.limb), ("kind", \.kind), ("from", \.from), ("to", \.to)]),
            Layout(PieceGrid.self, [("level", \.level), ("rows", \.rows)]),
            Layout(FrameUniforms.self, [
                ("clipFromEye", \.clipFromEye), ("eyeCell", \.eyeCell), ("eyeOffset", \.eyeOffset), ("light", \.light),
                ("clay", \.clay), ("background", \.background), ("ambient", \.ambient), ("focalPixels", \.focalPixels),
                ("tolerance", \.tolerance), ("minimumRadius", \.minimumRadius), ("tick", \.tick),
                ("tickFraction", \.tickFraction), ("exposure", \.exposure), ("padding", \.padding),
            ]),
        ]
    }

    @Test(.enabled(if: hasGPU, noGPU)) func sharedTypesAgree() throws {
        let device = try #require(MTLCreateSystemDefaultDevice()), layouts = Self.layouts
        let arguments = layouts.enumerated().map { "device \($1.name) *a\($0) [[buffer(\($0))]]" }.joined(separator: ", ")
        let uses = layouts.indices.map { "a\($0)[1] = a\($0)[0];" }.joined(separator: " ")
        let library = try ShaderLibrary.make(device: device, appending: "\nkernel void useAll(\(arguments)) { \(uses) }")
        var reflection: MTLComputePipelineReflection?
        _ = try device.makeComputePipelineState(function: #require(library.makeFunction(name: "useAll")),
                                                options: [.bindingInfo, .bufferTypeInfo], reflection: &reflection)
        let bindings = try #require(reflection).bindings.compactMap { $0 as? MTLBufferBinding }
        #expect(bindings.count == layouts.count)
        for binding in bindings {
            let layout = layouts[binding.index], type = try #require(binding.bufferStructType)
            #expect(binding.bufferDataSize == layout.size, "size of \(layout.name)")
            #expect(Dictionary(uniqueKeysWithValues: type.members.map { ($0.name, $0.offset) }) == layout.offsets, "\(layout.name)")
        }
    }
}
