import Foundation
import Testing

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// Air in a square cavity heated on one side and cooled on the other, solved by OpenFOAM's buoyantBoussinesqSimpleFoam, against de Vahl
/// Davis's benchmark; the run waits for `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized) struct FoamConvectionTests {
    @Test func aWallsGradientIsReadToSecondOrder() {
        // Conduction alone, T = 1 - x: each wall passes the heat of a plain slab, Nu 1. T = (1 - x)² is read exactly too: Nu 2 at the hot
        // wall and nought at the cold one, from the two cells next to each wall.
        let cells = 8
        func field(_ temperature: (Double) -> Double) -> [Double] {
            (0..<cells * cells).map { index in temperature((Double(index % cells) + 0.5) / Double(cells)) }
        }
        let slab = FoamConvection.nusselt(field { 1 - $0 }, cells: cells)
        let curved = FoamConvection.nusselt(field { (1 - $0) * (1 - $0) }, cells: cells)
        #expect(abs(slab.hot - 1) < 1e-12 && abs(slab.cold - 1) < 1e-12, "\(slab)")
        #expect(abs(curved.hot - 2) < 1e-12 && abs(curved.cold) < 1e-12, "\(curved)")
    }

    @Test func theCavityIsHotOnTheLeftColdOnTheRightAndShutAboveAndBelow() throws {
        let files = FoamConvection.caseFiles(rayleigh: 1e6, cells: 16).files
        let temperature = try #require(files["0/T"]), transport = try #require(files["constant/transportProperties"])
        #expect(temperature.contains("hot { type fixedValue; value uniform 1; }") && temperature.contains("cold { type fixedValue; value uniform 0; }"))
        #expect(temperature.contains("sides { type zeroGradient; }"))
        // Ra = g β ΔT L³ Pr / ν² with g 9.81, β 0.001, ΔT 1 K, L 1 m and Pr 0.71.
        let line = try #require(transport.split(separator: "\n").first { $0.hasPrefix("nu ") })
        let viscosity = try #require(Double(line.dropFirst(3).dropLast()))
        #expect(abs(9.81 * 1e-3 * 0.71 / (viscosity * viscosity) / 1e6 - 1) < 1e-9, "nu \(viscosity)")
        #expect(transport.contains("Pr 0.71;") && transport.contains("beta 0.001;"))
    }

    @Test(.enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) func aCavityAtRa1e4PassesDeVahlDavissHeat() async throws {
        // 2.243 by de Vahl Davis; 2.2595 on 40 × 40 cells (+0.7 %), in some 3 s, where upwind differences give 2.2723 (+1.3 %). What the
        // hot wall takes in, the cold wall gives out.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-convection-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamConvection.solve(engine: FoamEngine(), rayleigh: 1e4, cells: 40, in: directory)
        #expect(abs(found.hot / 2.243 - 1) < 0.01 && abs(found.cold / found.hot - 1) < 1e-3, "\(found)")
    }
}
