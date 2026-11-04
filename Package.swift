// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Crucible",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CrucibleCore"),
        .target(name: "CrucibleGPU"),
        .target(name: "CrucibleFlow", dependencies: ["CrucibleCore", "CrucibleGPU"]),
        .target(name: "CrucibleUI", dependencies: ["CrucibleCore", "CrucibleGPU", "CrucibleFlow"]),
        .executableTarget(name: "CrucibleApp", dependencies: ["CrucibleUI", "CrucibleFlow", "CrucibleCore"]),
        .executableTarget(name: "crucible", dependencies: ["CrucibleCore", "CrucibleFlow"]),
        .testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore"]),
        .testTarget(name: "CrucibleGPUTests", dependencies: ["CrucibleGPU"]),
        .testTarget(name: "CrucibleFlowTests", dependencies: ["CrucibleFlow", "CrucibleCore", "CrucibleGPU"]),
        .testTarget(name: "CrucibleUITests", dependencies: ["CrucibleUI", "CrucibleFlow", "CrucibleCore"]),
    ]
)
