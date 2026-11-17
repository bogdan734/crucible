import Foundation

/// The OpenFOAM checks against measurement: a sphere at Re 100, fast, and the Ahmed body at 25° and 35°, an hour or more each.
enum FoamCases {
    /// D 0.1 m at 1 m/s in air of ν 1e-3 m²/s: Re 100, Cd 1.093 by Schiller and Naumann's fit to the standard drag curve.
    static let sphereRe100 = ValidationCase(name: "OpenFOAM sphere Re 100") { _ in
        let diameter = 0.1
        let setup = FoamExternal.Setup(
            surface: FoamSurface.sphere(radius: diameter / 2, subdivisions: 4), speed: 1, viscosity: 1e-3, flow: .laminar,
            low: [-5 * diameter, -6 * diameter, -6 * diameter], high: [15 * diameter, 6 * diameter, 6 * diameter], air: [-4 * diameter, 1e-3, 1e-3],
            cell: diameter / 3, surfaceLevel: 3, near: (low: [-diameter, -diameter, -diameter], high: [4 * diameter, diameter, diameter], level: 2), layers: 0,
            area: Double.pi / 4 * diameter * diameter, length: diameter, iterations: 600, processes: 8)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-sphere-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamExternal(setup).solve(engine: FoamEngine(), in: directory, timeout: 900)
        return [ValidationResult("cd", value: found.drag, reference: 24.0 / 100 * (1 + 0.15 * pow(100, 0.687)), rule: .relative(0.03))]
    }

    /// The Ahmed body's drag without its stilts against Ahmed 1984, within `tolerance`; the run's directory is kept in the
    /// temporary folder for a look at its logs.
    static func ahmed(degrees: Int, tolerance: Double) -> ValidationCase {
        ValidationCase(name: "OpenFOAM Ahmed body \(degrees)°") { context in
            let reference = try context.reference("ahmed1984.json")
            guard let drag = reference["drag"] as? [String: Any], let slant = drag["slant\(degrees)"] as? [String: Any], let cd = slant["cd"] as? Double else {
                throw FoamEngine.Failure("ahmed1984.json has no cd for \(degrees)°")
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-ahmed\(degrees)")
            try? FileManager.default.removeItem(at: directory)
            let found = try await FoamAhmed.drag(degrees: Double(degrees), processes: 10, iterations: 3000, in: directory)
            return [
                ValidationResult("cd", value: found.drag, reference: cd, rule: .relative(tolerance)),
                ValidationResult("cd swing over the last tenth", value: found.dragSwing, reference: 0.005, rule: .absolute(0.005)),
            ]
        }
    }
}
