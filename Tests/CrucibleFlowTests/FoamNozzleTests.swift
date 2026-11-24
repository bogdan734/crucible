import CrucibleGas
import Foundation
import Testing

@testable import CrucibleFlow

/// A Laval nozzle of revolution on rhoCentralFoam: its shape, its wedge of a mesh, how the gas comes and goes, how its sections are
/// read, and the run against the quasi-one-dimensional theory.
@Suite(.serialized) struct FoamNozzleTests {
    private func nozzle(columns: Int = 4, rows: Int = 2, back: Double? = nil, iterations: Int = 100) -> FoamNozzle {
        let shape = FoamNozzle.cosine(length: 1, throatRadius: 0.05, columns: columns)
        return FoamNozzle(.init(stations: shape.stations, radii: shape.radii, backPressure: back, radialCells: rows, iterations: iterations))
    }

    @Test func theCosineNozzleNarrowsToItsThroat() {
        // 2.5 throats at the entry, 1.75 a quarter in, one at the middle, 1.25 and 1.5 at the exit: the radii go as the roots.
        let shape = FoamNozzle.cosine(length: 1, throatRadius: 0.05, columns: 4)
        #expect(shape.stations == [0, 0.25, 0.5, 0.75, 1])
        #expect(zip(shape.radii, [2.5, 1.75, 1, 1.25, 1.5]).allSatisfy { abs($0 - 0.05 * $1.squareRoot()) < 1e-12 }, "\(shape.radii)")
    }

    @Test func theMeshIsAWedgeOfTheNozzle() throws {
        // Three points to a station, on the axis and on the wall 2.5° either side; a column of cells between each two stations, its
        // inner edge on the axis; the wedge's two faces, the wall, the axis as an edge without faces, the entry and the exit.
        let mesh = try #require(nozzle().caseFiles().files["system/blockMeshDict"])
        #expect(mesh.contains("(0 0 0) (0 0.0789816968135 -0.00344841535539) (0 0.0789816968135 0.00344841535539)"), "\(mesh)")
        #expect(mesh.contains("hex (0 3 4 1 0 3 5 2) (1 2 1) simpleGrading (1 1 1)") && mesh.contains("hex (9 12 13 10 9 12 14 11) (1 2 1) simpleGrading (1 1 1)"))
        #expect(mesh.contains("inlet { type patch; faces ((0 0 2 1)); }") && mesh.contains("outlet { type patch; faces ((12 13 14 12)); }"))
        #expect(mesh.contains("wall { type wall; faces ((1 2 5 4) (4 5 8 7) (7 8 11 10) (10 11 14 13)); }"))
        #expect(mesh.contains("axis { type empty; faces ((0 3 3 0) (3 6 6 3) (6 9 9 6) (9 12 12 9)); }"))
        #expect(mesh.contains("front { type wedge; faces ((0 1 4 3) (3 4 7 6) (6 7 10 9) (9 10 13 12)); }") && mesh.contains("back { type wedge; faces ((0 3 5 2) (3 6 8 5) (6 9 11 8) (9 12 14 11)); }"))
    }

    @Test func theGasComesFromTheTankAndLeavesAsToldTo() throws {
        // From a tank at 100 kPa and 300 K; with nothing said of the pressure behind, the exit lets the gas go into 5 kPa without
        // sending waves back; told 75 kPa, it holds that. Marched with each cell's own time step, eased over its neighbours. The start
        // is slow: Mach 0.25 in the first of four columns, 95.75 kPa, 296.3 K and 86.27 m/s.
        let files = nozzle().caseFiles().files
        let pressure = try #require(files["0/p"])
        #expect(pressure.contains("inlet { type totalPressure; p0 uniform 100000.0; gamma 1.4; psi thermo:psi; value uniform 100000.0; }"), "\(pressure)")
        #expect(pressure.contains("outlet { type waveTransmissive; field p; psi thermo:psi; gamma 1.4; fieldInf 5000; lInf 1; value uniform 5000; }"))
        #expect(pressure.contains("internalField nonuniform List<scalar> 8\n(\n95745.28327\n95745.28327\n"), "\(pressure)")
        #expect(try #require(nozzle(back: 75_000).caseFiles().files["0/p"]).contains("outlet { type fixedValue; value uniform 75000; }"))
        #expect(files["0/T"]?.contains("inlet { type totalTemperature; T0 uniform 300.0; gamma 1.4; psi thermo:psi; value uniform 300.0; }") == true)
        #expect(files["0/T"]?.contains("(\n296.2962963\n") == true && files["0/U"]?.contains("(\n(86.27499677 0 0)\n") == true, "\(files["0/U"] ?? "")")
        #expect(files["0/U"]?.contains("inlet { type zeroGradient; } outlet { type zeroGradient; } wall { type slip; }") == true)
        #expect(files["system/fvSchemes"]?.contains("ddtSchemes { default localEuler; }") == true && files["system/fvSchemes"]?.contains("fluxScheme Kurganov;") == true)
        let control = try #require(files["system/controlDict"])
        #expect(control.contains("endTime 100;") && control.contains("writeInterval 100;") && control.contains("rDeltaTSmoothingCoeff 0.5;") && control.contains("maxCo 0.2;"))
    }

    @Test func theSectionsAreReadFromTheCells() throws {
        // Two cells from the axis to the wall stand for a quarter and three quarters of the section. Air at 300 K everywhere, 100 kPa
        // and 100 m/s by the axis, 80 kPa and 200 m/s by the wall: the section's Mach number is ¼ · 0.2880 + ¾ · 0.5760, its pressure
        // 85 kPa, and through the exit, π · (0.05 · (√1.25 + √1.5) / 2)² wide, go ρu = ¼ · 116.1 + ¾ · 185.8 kg/(m² s).
        let reader = nozzle()
        let found = reader.read(
            pressure: [Double](repeating: 0, count: 8).indices.map { $0 % 2 == 0 ? 100_000 : 80_000 }, temperature: [Double](repeating: 300, count: 8),
            velocity: [Double](repeating: 0, count: 8).indices.map { $0 % 2 == 0 ? 100 : 200 })
        let sound = (1.4 * 8314.46261815324 / 28.96 * 300).squareRoot(), gas = 8314.46261815324 / 28.96
        #expect(found.x == [0.125, 0.375, 0.625, 0.875] && found.mach.allSatisfy { abs($0 - (0.25 * 100 + 0.75 * 200) / sound) < 1e-12 }, "\(found)")
        #expect(found.pressure.allSatisfy { abs($0 - 85_000) < 1e-9 })
        let radius = 0.05 * (1.25.squareRoot() + 1.5.squareRoot()) / 2
        let flux = 0.25 * 100_000 / (gas * 300) * 100 + 0.75 * 80_000 / (gas * 300) * 200
        #expect(abs(found.massFlow / (flux * .pi * radius * radius) - 1) < 1e-12, "\(found.massFlow)")
    }

    @Test func aShockInsideIsWhereTheGasGoesSubsonicPastTheThroat() {
        // Sections at Mach 0.3, 0.8, 1.4, 0.6: past the throat, at the middle, the Mach number falls through 1 between the third
        // and the fourth, half way: at 0.75. A flow that stays supersonic, or one that never passes 1, has no shock; a fall through 1
        // ahead of the throat is not one.
        let reader = nozzle()
        func result(_ mach: [Double]) -> FoamNozzle.Result { .init(x: [0.125, 0.375, 0.625, 0.875], mach: mach, pressure: [0, 0, 0, 0], massFlow: 0) }
        #expect(abs((reader.shockPlace(result([0.3, 0.8, 1.4, 0.6])) ?? 0) - 0.75) < 1e-12)
        #expect(reader.shockPlace(result([0.3, 0.8, 1.4, 1.8])) == nil && reader.shockPlace(result([0.3, 0.5, 0.4, 0.3])) == nil)
        #expect(reader.shockPlace(result([1.2, 0.8, 0.9, 0.7])) == nil)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func theNozzleFlowsAsTheAreaSays() async throws {
        // The cosine nozzle on 40 columns of 6 cells, left to settle: away from the throat each section's mean Mach number is the one
        // its area gives, before the throat and beyond, within 2 %; and 1.832 kg/s leave, the choked flow of a tank at 100 kPa and
        // 300 K through a throat of 0.05 m, within 2 %.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-nozzle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await nozzle(columns: 40, rows: 6, iterations: 8000).solve(engine: FoamEngine(), in: directory, timeout: 900)
        var worst = 0.0
        for (x, mach) in zip(found.x, found.mach) where abs(x - 0.5) > 0.05 {
            let exact = try GasDynamics.mach(areaRatio: FoamNozzle.cosineArea(at: x), gamma: 1.4, supersonic: x > 0.5)
            worst = max(worst, abs(mach / exact - 1))
        }
        #expect(worst < 0.02, "worst \(worst)")
        #expect(abs(found.massFlow / 1.83245 - 1) < 0.02, "\(found.massFlow) kg/s")
    }
}
