// swift-tools-version: 6.2
import PackageDescription

/// The numeric kernels run optimised in debug builds too: a bench of an engine is thousands of equilibrium solves and crank steps,
/// and the tests that time it measure what the app does.
let optimised: [SwiftSetting] = [.unsafeFlags(["-O"], .when(configuration: .debug))]

let package = Package(
    name: "Crucible",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "CrucibleCore"),
        .target(name: "CrucibleGPU"),
        .target(name: "CrucibleGeometry", dependencies: ["CrucibleCore", "CrucibleGPU"]),
        .target(name: "CrucibleGas", swiftSettings: optimised),
        .target(name: "CrucibleCircuit", swiftSettings: optimised),
        .target(name: "CrucibleAudio", dependencies: ["CrucibleEngine"], swiftSettings: optimised),
        .target(name: "CrucibleDrone", dependencies: ["CrucibleWorld"], swiftSettings: optimised),
        .target(name: "CrucibleFlow", dependencies: ["CrucibleCore", "CrucibleGPU", "CrucibleGeometry", "CrucibleEngine", "CrucibleRocket", "CrucibleWorld", "CrucibleCAD", "CrucibleStudy", "CrucibleGas"]),
        .target(name: "CrucibleChem", dependencies: ["CrucibleCore"], resources: [.copy("Resources/gri30.json"), .copy("Resources/monchick_mason.json")], swiftSettings: optimised),
        .target(name: "CrucibleEngine", dependencies: ["CrucibleCore", "CrucibleChem", "CrucibleWorld"], swiftSettings: optimised),
        .target(name: "CrucibleRocket", dependencies: ["CrucibleCore", "CrucibleChem", "CrucibleWorld", "CrucibleGas"], swiftSettings: optimised),
        .target(name: "CrucibleWorld", dependencies: ["CrucibleCore"], swiftSettings: optimised),
        .target(name: "CrucibleVehicle", dependencies: ["CrucibleCore", "CrucibleWorld"], swiftSettings: optimised),
        .target(name: "CrucibleStudy", dependencies: ["CrucibleCore"], swiftSettings: optimised),
        .target(name: "CrucibleCAD", dependencies: ["CrucibleCore", "CrucibleGeometry"], resources: [.copy("Resources/cad_bridge.py")]),
        .target(name: "CrucibleAssistant", dependencies: ["CrucibleCore", "CrucibleDrone", "CrucibleGeometry", "CrucibleCAD", "CrucibleChem", "CrucibleEngine", "CrucibleRocket", "CrucibleWorld", "CrucibleVehicle", "CrucibleStudy", "CrucibleFlow", "CrucibleGas", "CrucibleCircuit", "CrucibleAudio"]),
        .target(name: "CrucibleUI", dependencies: ["CrucibleCore", "CrucibleGPU", "CrucibleGeometry", "CrucibleFlow", "CrucibleAssistant", "CrucibleCAD", "CrucibleChem", "CrucibleAudio", "CrucibleVehicle"]),
        .executableTarget(name: "CrucibleApp", dependencies: ["CrucibleUI", "CrucibleFlow", "CrucibleCore"]),
        .executableTarget(name: "crucible", dependencies: ["CrucibleCore", "CrucibleFlow", "CrucibleGeometry", "CrucibleAssistant", "CrucibleCAD", "CrucibleEngine", "CrucibleRocket", "CrucibleCircuit"]),
        .testTarget(name: "CrucibleCoreTests", dependencies: ["CrucibleCore"]),
        .testTarget(name: "CrucibleGPUTests", dependencies: ["CrucibleGPU"]),
        .testTarget(name: "CrucibleGeometryTests", dependencies: ["CrucibleGeometry", "CrucibleCore", "CrucibleGPU"]),
        .testTarget(name: "CrucibleGasTests", dependencies: ["CrucibleGas"]),
        .testTarget(name: "CrucibleCircuitTests", dependencies: ["CrucibleCircuit"]),
        .testTarget(name: "CrucibleAudioTests", dependencies: ["CrucibleAudio", "CrucibleEngine", "CrucibleChem"]),
        .testTarget(name: "CrucibleDroneTests", dependencies: ["CrucibleDrone", "CrucibleWorld"]),
        .testTarget(name: "CrucibleFlowTests", dependencies: ["CrucibleFlow", "CrucibleCore", "CrucibleGPU", "CrucibleGeometry", "CrucibleGas"]),
        .testTarget(name: "CrucibleChemTests", dependencies: ["CrucibleChem", "CrucibleCore"]),
        .testTarget(name: "CrucibleEngineTests", dependencies: ["CrucibleEngine", "CrucibleChem", "CrucibleCore", "CrucibleWorld"]),
        .testTarget(name: "CrucibleRocketTests", dependencies: ["CrucibleRocket", "CrucibleChem", "CrucibleCore", "CrucibleWorld", "CrucibleGas"]),
        .testTarget(name: "CrucibleWorldTests", dependencies: ["CrucibleWorld"]),
        .testTarget(name: "CrucibleVehicleTests", dependencies: ["CrucibleVehicle", "CrucibleWorld"]),
        .testTarget(name: "CrucibleStudyTests", dependencies: ["CrucibleStudy", "CrucibleCore"]),
        .testTarget(name: "CrucibleCADTests", dependencies: ["CrucibleCAD", "CrucibleCore", "CrucibleGPU", "CrucibleGeometry", "CrucibleFlow"]),
        .testTarget(name: "CrucibleUITests", dependencies: ["CrucibleUI", "CrucibleFlow", "CrucibleCore", "CrucibleGeometry", "CrucibleAssistant", "CrucibleCAD", "CrucibleVehicle"]),
        .testTarget(name: "CrucibleAssistantTests", dependencies: ["CrucibleAssistant", "CrucibleCore", "CrucibleGeometry", "CrucibleFlow", "CrucibleCAD", "CrucibleChem", "CrucibleEngine", "CrucibleRocket", "CrucibleWorld", "CrucibleVehicle", "CrucibleCircuit", "CrucibleAudio"]),
    ]
)
