// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Morphogenesis",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MorphoCore"),
        .target(name: "MorphoCamera", dependencies: ["MorphoCore"]),
        .target(name: "MorphoRender", dependencies: ["MorphoCore", "MorphoCamera"], resources: [.copy("Shaders")]),
        .target(name: "MorphoLive", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender"]),
        .executableTarget(name: "Morphogenesis", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender", "MorphoLive"]),
        .executableTarget(name: "morpho-tool", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender", "MorphoLive"]),
        .testTarget(name: "MorphoCoreTests", dependencies: ["MorphoCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "CameraTests", dependencies: ["MorphoCore", "MorphoCamera"]),
        .testTarget(name: "RenderTests", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender"]),
        .testTarget(name: "LiveTests", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender", "MorphoLive"]),
    ]
)
