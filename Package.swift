// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Crucible",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CrucibleCore"),
        .testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore"]),
    ]
)
