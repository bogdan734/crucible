import Foundation

/// The supersonic checks: OpenFOAM's rhoCentralFoam against the exact relations of a perfect gas (S15).
enum GasCases {
    /// The cosine nozzle of revolution, a metre long with a throat of 0.05 m, on 100 columns of 12 cells, fed from 100 kPa and 300 K,
    /// against the quasi-one-dimensional flow (`GasNozzle`). Drawn for: away from the throat every section's mean Mach number within
    /// 1 % of its area's, and the choked flow within 1 %. With `back` of the tank's pressure behind it, 0.75, a shock stands inside:
    /// the area where it stands and the Mach number in the exit within 1 %.
    static func nozzle(back: Double?) -> ValidationCase {
        ValidationCase(name: back == nil ? "OpenFOAM Laval nozzle as drawn" : "OpenFOAM Laval nozzle with a shock inside") { _ in
            let shape = FoamNozzle.cosine(length: 1, throatRadius: 0.05, columns: 100), gamma = FoamNozzle.gamma
            let nozzle = FoamNozzle(
                .init(stations: shape.stations, radii: shape.radii, backPressure: back.map { $0 * 1e5 }, radialCells: 12, iterations: back == nil ? 12_000 : 20_000))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-nozzle-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await nozzle.solve(engine: FoamEngine(), in: directory, timeout: 3600)
            let theory = try GasNozzle.flow(areaRatio: 1.5, backPressure: back ?? 0.05, gamma: gamma)
            if back != nil {
                guard let place = nozzle.shockPlace(found), let shock = theory.shock else { throw FoamEngine.Failure("no shock stands in the nozzle") }
                return [
                    ValidationResult("shock's area, throats", value: FoamNozzle.cosineArea(at: place), reference: shock.areaRatio, rule: .relative(0.01)),
                    ValidationResult("exit Mach", value: found.mach[found.mach.count - 1], reference: theory.exitMach, rule: .relative(0.01)),
                ]
            }
            var worst = 0.0
            for (x, mach) in zip(found.x, found.mach) where abs(x - 0.5) > 0.05 {
                worst = max(worst, abs(mach / (try GasDynamics.mach(areaRatio: FoamNozzle.cosineArea(at: x), gamma: gamma, supersonic: x > 0.5)) - 1))
            }
            let choked = theory.flowFunction * 1e5 * Double.pi * 0.05 * 0.05 / (FoamCompressible.gasConstant(molarMass: FoamNozzle.molarMass) * 300).squareRoot()
            return [
                ValidationResult("worst section's Mach error", value: worst, reference: 0, rule: .absolute(0.01)),
                ValidationResult("mass flow, kg/s", value: found.massFlow, reference: choked, rule: .relative(0.01)),
            ]
        }
    }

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
