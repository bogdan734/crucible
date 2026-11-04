// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Crucible",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CrucibleCore"),
        .target(name: "CrucibleGPU"),
        .testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore"]),
        .testTarget(name: "CrucibleGPUTests", dependencies: ["CrucibleGPU"]),
    ]
)
