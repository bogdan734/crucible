import Foundation
import Testing

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// A power-law fluid driven between two plates by a pressure gradient, solved by OpenFOAM's nonNewtonianIcoFoam, against the exact
/// profile; the runs wait for `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized) struct FoamPowerLawTests {
    @Test func aNewtonianFluidFlowsInPoiseuillesParabola() {
        // n 1 is a fluid of viscosity k: u = G / (2 k) (1/4 - (y - 1/2)²), 0.0125 m/s on the centre line.
        for y in stride(from: 0.0, through: 1, by: 0.125) {
            let parabola = FoamPowerLaw.drive / (2 * FoamPowerLaw.consistency) * (0.25 - (y - 0.5) * (y - 0.5))
            #expect(abs(FoamPowerLaw.exact(y: y, index: 1) - parabola) < 1e-15, "y \(y)")
        }
        #expect(abs(FoamPowerLaw.exact(y: 0.5, index: 1) - 0.0125) < 1e-15)
        // Shear-thinning flattens the profile: its mean is (n + 1) / (2 n + 1) of the centre line's, 3/4 at n 0.5 against 2/3 at n 1.
        let thin = stride(from: 0.0005, to: 1, by: 0.001).map { FoamPowerLaw.exact(y: $0, index: 0.5) }.reduce(0, +) / 1000
        #expect(abs(thin / FoamPowerLaw.exact(y: 0.5, index: 0.5) - 0.75) < 1e-5)
    }

    @Test func theTimeStepFollowsTheViscosityAtTheWall() throws {
        // The viscosity is taken from the step before, which is stable as explicit diffusion is: a quarter of dy² over the wall's
        // viscosity. At n 0.5 the wall shears at (G h / k)² = 0.0025 1/s, where the viscosity is 0.01 / √0.0025 = 0.2 m²/s.
        let files = FoamPowerLaw.caseFiles(index: 0.5, cells: 80).files
        let control = try #require(files["system/controlDict"]), turbulence = try #require(files["constant/transportProperties"])
        let step = try #require(control.split(separator: "\n").first { $0.hasPrefix("deltaT ") }.flatMap { Double($0.dropFirst(7).dropLast()) })
        #expect(abs(step / (0.25 / 6400 / 0.2) - 1) < 1e-9, "deltaT \(step)")
        #expect(turbulence.contains("transportModel powerLaw;") && turbulence.contains("n 0.5;") && turbulence.contains("k 0.01;"))
    }

    @Test(.enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) func thinningAndThickeningFluidsFlowAsTheExactProfile() async throws {
        // On 40 cells across: 0.19 % of the centre line's speed at worst for n 0.5 and 0.17 % for n 1.5, some 4 s each.
        for index in [0.5, 1.5] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-power-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let profile = try await FoamPowerLaw.solve(engine: FoamEngine(), index: index, cells: 40, in: directory)
            let top = FoamPowerLaw.exact(y: 0.5, index: index)
            let worst = profile.map { abs($0.u - FoamPowerLaw.exact(y: $0.y, index: index)) / top }.max() ?? .infinity
            #expect(profile.count == 40 && worst < 0.005, "n \(index): worst \(worst)")
        }
    }
}
