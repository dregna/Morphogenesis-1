import Foundation
import Metal
import MorphoCore

/// The shaders, compiled from their sources when they are needed: there is no offline compiler.
enum ShaderLibrary {
    /// In the order in which they build on each other.
    static let files = ["Common", "Noise", "Skin", "Shadow", "Material", "Ring", "Collar", "Tube", "Hair", "Membrane", "Filament", "Occlusion", "Post", "Present"]

    struct CompileError: Error, CustomStringConvertible {
        let description: String
    }

    /// All sources as one. `#line` makes the compiler name the file and line of an error.
    static func source() throws -> String {
        var source = """
            #define nodesPerPage \(NodeStore.nodesPerPage)u
            #define nearDistance \(Frustum.near)f
            #define longestFoot \(Rooting.longestFoot)f
            #define duskReach \(Float(Branch.duskReach))f
            #define witheringReach \(Float(Branch.witheringReach))f

            """
        for file in files {
            source += "#line 1 \"\(file).metal\"\n"
            source += try String(contentsOf: directory().appendingPathComponent("\(file).metal"), encoding: .utf8)
        }
        return source
    }

    /// Within an application the resources lie beside its other ones, where the accessor that
    /// the package manager generates does not look.
    private static func directory() -> URL {
        let own = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("Morphogenesis_MorphoRender.bundle")) }
        // Newer package managers put the files into Contents/Resources of the bundle, older ones into the bundle itself. `resourceURL` knows both.
        let bundle = own ?? Bundle.module
        return (bundle.resourceURL ?? bundle.bundleURL).appendingPathComponent("Shaders")
    }

    static func make(device: MTLDevice, appending extra: String = "") throws -> MTLLibrary {
        let options = MTLCompileOptions()
        // The rings that neighbouring pieces share must come out the same to the bit.
        options.preserveInvariance = true
        do {
            return try device.makeLibrary(source: source() + extra, options: options)
        } catch let error as NSError where error.domain == MTLLibraryErrorDomain {
            throw CompileError(description: "the shaders do not compile:\n\(error.localizedDescription)")
        }
    }
}
