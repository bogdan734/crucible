import Foundation

/// The supersonic checks: OpenFOAM's rhoCentralFoam against the exact relations of a perfect gas (S15).
enum GasCases {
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
