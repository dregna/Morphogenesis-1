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
        // The infinite world: lines by one law at every size. Needs none of the above.
        .executableTarget(name: "Infinity", resources: [.copy("Shaders")]),
        // Lives that several of the test targets watch.
        .target(name: "TestLives", dependencies: ["MorphoCore"], path: "Tests/TestLives"),
        .testTarget(name: "MorphoCoreTests", dependencies: ["MorphoCore", "TestLives"], resources: [.copy("Fixtures")]),
        .testTarget(name: "CameraTests", dependencies: ["MorphoCore", "MorphoCamera", "TestLives"]),
        .testTarget(name: "RenderTests", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender", "TestLives"]),
        .testTarget(name: "LiveTests", dependencies: ["MorphoCore", "MorphoCamera", "MorphoRender", "MorphoLive", "TestLives"]),
    ]
)
