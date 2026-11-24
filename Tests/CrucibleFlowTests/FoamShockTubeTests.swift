import Foundation
import Testing

@testable import CrucibleFlow

/// Sod's shock tube on rhoCentralFoam: the case, how its answer is measured against the exact solution, and the run itself.
@Suite(.serialized) struct FoamShockTubeTests {
    @Test func theCaseIsSodsTube() throws {
        // 100 cells along 10 m, followed for 0.2 · 10 / √(1e5) s; air of 28.96 kg/kmol with γ 1.4, so cp 3.5 R = 1004.86 J/(kg K);
        // the left half at 100 kPa and 348.31 K (1 kg/m³), the right at 10 kPa and 278.65 K (0.125 kg/m³); Kurganov's fluxes.
        let files = FoamShockTube.caseFiles(cells: 100).files
        #expect(files["system/blockMeshDict"]?.contains("vertices ((0 0 0) (10 0 0) (10 1 0) (0 1 0) (0 0 1) (10 0 1) (10 1 1) (0 1 1));") == true)
        #expect(files["system/blockMeshDict"]?.contains("blocks (hex (0 1 2 3 4 5 6 7) (100 1 1) simpleGrading (1 1 1));") == true)
        let control = try #require(files["system/controlDict"])
        #expect(control.contains("application rhoCentralFoam;") && control.contains("endTime 0.00632455532034;") && control.contains("writeInterval 0.00632455532034;") && control.contains("maxCo 0.2;"))
        let thermo = try #require(files["constant/thermophysicalProperties"])
        #expect(thermo.contains("specie { molWeight 28.96; }") && thermo.contains("thermodynamics { Cp 1004.8556341; Hf 0; }") && thermo.contains("transport { mu 0; Pr 1; }"))
        #expect(files["system/fvSchemes"]?.contains("fluxScheme Kurganov;") == true && files["system/fvSchemes"]?.contains("reconstruct(rho) vanLeer;") == true)
        let pressure = try FoamCase.cellValues(try #require(files["0/p"]), count: 100), temperature = try FoamCase.cellValues(try #require(files["0/T"]), count: 100)
        #expect(pressure[..<50].allSatisfy { $0 == 100_000 } && pressure[50...].allSatisfy { $0 == 10_000 })
        #expect(temperature[..<50].allSatisfy { abs($0 - 348.308740204) < 1e-9 } && temperature[50...].allSatisfy { abs($0 - 278.646992163) < 1e-9 }, "\(temperature[49]) \(temperature[50])")
    }

    @Test func theAnswerIsMeasuredAgainstTheExactTube() throws {
        // The exact density on 400 cells: untouched at the ends, 0.42632 behind the fan and 0.26557 behind the shock; no error against
        // itself, and its shock 8.504 m from the left end, found within a cell. A tube still as it began is 0.158 of the left
        // density off on average (the fan, the gas behind it and the gas behind the shock have all moved), and its only step down
        // is where the gases met, at 5 m; a tube of one gas has none.
        let exact = try FoamShockTube.exact(cells: 400)
        #expect(exact[0] == 1 && exact[399] == 0.125 && abs(exact[240] - 0.426319) < 1e-6 && abs(exact[300] - 0.265574) < 1e-6)
        let (none, place) = (try FoamShockTube.error(exact), try #require(try FoamShockTube.shockPlace(exact)))
        #expect(none == 0 && abs(place - 8.50431) < 0.025, "\(none) \(place)")
        let untouched = (0..<400).map { $0 < 200 ? 1.0 : 0.125 }
        let (off, shock) = (try FoamShockTube.error(untouched), try FoamShockTube.shockPlace(untouched))
        #expect(abs(off - 0.15802) < 0.0001 && abs((shock ?? 0) - 5) < 0.02, "\(off) \(shock ?? 0)")
        #expect(try FoamShockTube.shockPlace([Double](repeating: 1, count: 400)) == nil)
        // A dip on the way does not count: the shock is the last fall through the middle of its jump, here between cells 6 and 7 of 10.
        let dipped = try #require(try FoamShockTube.shockPlace([1, 1, 0.1, 0.4, 0.4, 0.3, 0.3, 0.125, 0.125, 0.125]))
        #expect(dipped > 6.5 && dipped < 7.5, "\(dipped)")
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func sodsTubeRunsAsTheExactSolutionSays() async throws {
        // On 100 cells the density is 0.52 % of the left gas's off on average (the prototype; the contact smears, the shock stays
        // sharp): within 0.8 %; the shock within a cell and a half of 8.504 m.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-shocktube-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let density = try await FoamShockTube.solve(engine: FoamEngine(), cells: 100, in: directory)
        let error = try FoamShockTube.error(density)
        #expect(error < 0.008 && error > 0.001, "\(error)")
        let place = try #require(try FoamShockTube.shockPlace(density))
        #expect(abs(place - 8.50431) < 0.15, "\(place) m")
    }
}
