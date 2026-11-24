import Foundation

/// The supersonic checks: OpenFOAM's rhoCentralFoam against the exact relations of a perfect gas (S15).
enum GasCases {
    /// A ramp that turns a stream at `mach` through `degrees`, on a hundred cells to the metre: the shock's angle and the pressure on
    /// the ramp within 1 % of the oblique shock relation's.
    static func wedge(mach: Double, degrees: Double) -> ValidationCase {
        ValidationCase(name: "OpenFOAM ramp of \(Int(degrees))° at Mach \(Int(mach))") { _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-wedge-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let deflection = degrees * .pi / 180
            let found = try await FoamWedge.solve(engine: FoamEngine(), mach: mach, deflection: deflection, cells: 100, in: directory)
            let exact = try GasDynamics.obliqueShock(mach: mach, deflection: deflection, gamma: FoamWedge.gamma)
            return [
                ValidationResult("shock angle, °", value: found.shockAngle * 180 / .pi, reference: exact.angle * 180 / .pi, rule: .relative(0.01)),
                ValidationResult("pressure on the ramp", value: found.pressureRatio, reference: exact.jump.pressure, rule: .relative(0.01)),
            ]
        }
    }

    /// Sod's shock tube on `cells` cells against the exact solution of the Riemann problem: the density off by under 0.4 % of the left
    /// gas's on average, the shock within two cells of its place.
    static func shockTube(cells: Int) -> ValidationCase {
        ValidationCase(name: "OpenFOAM Sod's shock tube") { _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-shocktube-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let density = try await FoamShockTube.solve(engine: FoamEngine(), cells: cells, in: directory)
            guard let shock = try FoamShockTube.shockPlace(density) else { throw FoamEngine.Failure("the tube has no shock") }
            let exact = try GasRiemann(left: FoamShockTube.left, right: FoamShockTube.right, gamma: FoamShockTube.gamma)
            // The shock runs at the speed where the gas behind it gives way to the gas ahead: found on the exact rays by halving.
            let speed = GasDynamics.root(between: exact.velocity, and: exact.velocity + 10 * (FoamShockTube.gamma * FoamShockTube.right.pressure / FoamShockTube.right.density).squareRoot()) {
                exact.state(at: $0) != FoamShockTube.right
            }
            return [
                ValidationResult("mean density error", value: try FoamShockTube.error(density), reference: 0, rule: .absolute(0.004)),
                ValidationResult("shock, m", value: shock, reference: FoamShockTube.length / 2 + speed * FoamShockTube.end, rule: .absolute(2 * FoamShockTube.length / Double(cells))),
            ]
        }
    }
}
