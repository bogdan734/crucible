// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Crucible",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CrucibleCore"),
        .target(name: "CrucibleGPU"),
        .target(name: "CrucibleGeometry", dependencies: ["CrucibleCore", "CrucibleGPU"]),
        .target(name: "CrucibleFlow", dependencies: ["CrucibleCore", "CrucibleGPU", "CrucibleGeometry"]),
        .target(name: "CrucibleChem"),
        .target(name: "CrucibleEngine"),
        .target(name: "CrucibleCAD", dependencies: ["CrucibleCore", "CrucibleGeometry"], resources: [.copy("Resources/cad_bridge.py")]),
        .target(name: "CrucibleAssistant", dependencies: ["CrucibleCore", "CrucibleGeometry", "CrucibleCAD"]),
        .target(name: "CrucibleUI", dependencies: ["CrucibleCore", "CrucibleGPU", "CrucibleGeometry", "CrucibleFlow", "CrucibleAssistant", "CrucibleCAD"]),
        .executableTarget(name: "CrucibleApp", dependencies: ["CrucibleUI", "CrucibleFlow", "CrucibleCore"]),
        .executableTarget(name: "crucible", dependencies: ["CrucibleCore", "CrucibleFlow", "CrucibleGeometry", "CrucibleAssistant", "CrucibleCAD"]),
        .testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore"]),
        .testTarget(name: "CrucibleGPUTests", dependencies: ["CrucibleGPU"]),
        .testTarget(name: "CrucibleGeometryTests", dependencies: ["CrucibleGeometry", "CrucibleCore", "CrucibleGPU"]),
        .testTarget(name: "CrucibleFlowTests", dependencies: ["CrucibleFlow", "CrucibleCore", "CrucibleGPU", "CrucibleGeometry"]),
        .testTarget(name: "CrucibleChemTests", dependencies: ["CrucibleChem"]),
        .testTarget(name: "CrucibleEngineTests", dependencies: ["CrucibleEngine"]),
        .testTarget(name: "CrucibleCADTests", dependencies: ["CrucibleCAD", "CrucibleCore", "CrucibleGPU", "CrucibleGeometry", "CrucibleFlow"]),
        .testTarget(name: "CrucibleUITests", dependencies: ["CrucibleUI", "CrucibleFlow", "CrucibleCore", "CrucibleGeometry", "CrucibleAssistant", "CrucibleCAD"]),
        .testTarget(name: "CrucibleAssistantTests", dependencies: ["CrucibleAssistant", "CrucibleCore", "CrucibleGeometry", "CrucibleFlow", "CrucibleCAD"]),
    ]
)
