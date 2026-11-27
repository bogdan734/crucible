import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// A fan by its curve in a duct on simpleFoam: where the fan and the screen stand, the case, and the run against the crossing of the
/// fan's curve with the duct's losses.
@Suite(.serialized) struct FoamFanDuctTests {
    private func duct(columns: Int = 40, rows: Int = 4, screen: Double = 4, iterations: Int = 2000) throws -> FoamFanDuct {
        FoamFanDuct(
            .init(radius: 0.06, length: 1.2, curve: try FanCurve.linear(freeFlow: 0.03, shutOff: 30), screenLoss: screen, columns: columns, radialCells: rows, iterations: iterations))
    }

    @Test func theFanStandsAQuarterInAndTheScreenHalfWay() throws {
        // A duct of 1.2 m on 40 columns of 3 cm: the fan is four of them from 0.3 m, the screen two from 0.6 m; the duct loses the
        // screen's four dynamic pressures and the one the air leaves with.
        let duct = try duct()
        #expect(abs(duct.step - 0.03) < 1e-12 && abs(duct.fanSpan.from - 0.3) < 1e-12 && abs(duct.fanSpan.to - 0.42) < 1e-12)
        #expect(abs(duct.screenSpan.from - 0.6) < 1e-12 && abs(duct.screenSpan.to - 0.66) < 1e-12 && duct.loss == 5)
        // The wedge passes a 72nd of the circle's flow, so the fan's curve is told to it with its flows divided so.
        let fan = duct.fan
        #expect(fan.name == "fan" && fan.direction == SIMD3(1, 0, 0) && abs(fan.thickness - 0.12) < 1e-12 && fan.density == 1.2)
        #expect(fan.curve.count == 2 && fan.curve[0] == .init(flow: 0, pressure: 30) && abs(fan.curve[1].flow - 0.03 / 72) < 1e-15 && fan.curve[1].pressure == 0)
    }

    @Test func theCaseIsADuctBetweenStillAirAndStillAir() throws {
        let files = try duct().caseFiles().files
        let mesh = try #require(files["system/blockMeshDict"])
        #expect(mesh.contains("(1 4 1) simpleGrading (1 1 1)") && mesh.contains("wall { type wall; faces (") && mesh.contains("(1.2 0 0) (1.2 0.0599428932949"), "\(mesh.suffix(900))")
        let sets = try #require(files["system/topoSetDict"])
        #expect(sets.contains("{ name fan; type cellSet; action new; source cylinderToCell; p1 (0.3 0 0); p2 (0.42 0 0); radius 0.12; }"), "\(sets)")
        #expect(sets.contains("{ name fanFaces; type faceSet; action new; source cylinderToFace; p1 (0.2925 0 0); p2 (0.3075 0 0); radius 0.12; }"))
        #expect(sets.contains("{ name screen; type cellSet; action new; source cylinderToCell; p1 (0.6 0 0); p2 (0.66 0 0); radius 0.12; }"))
        // The fan by its curve; the screen takes 4 dynamic pressures over its 6 cm: 66.67 of them a metre, along the duct only.
        let options = try #require(files["constant/fvOptions"])
        #expect(options.contains("type fanMomentumSource;") && options.contains("fanCurve table ((0 30) (0.000416666666667 0));") && options.contains("thickness 0.12;"), "\(options)")
        #expect(options.contains("type explicitPorositySource;") && options.contains("cellZone screen;") && options.contains("type DarcyForchheimer;"))
        #expect(options.contains("d (0 0 0);") && options.contains("f (66.6666666667 0 0);") && options.contains("coordinateSystem { origin (0 0 0); e1 (1 0 0); e2 (0 1 0); }"))
        // The air comes from still air, at the total pressure of nought, and leaves at the still air's own; the wall slips. It starts
        // at half the fan's free flow: 0.015 m³/s over π 0.06² is 1.326 m/s.
        let velocity = try #require(files["0/U"]), pressure = try #require(files["0/p"])
        #expect(velocity.contains("internalField uniform (1.32629119243 0 0);") && velocity.contains("inlet { type pressureInletVelocity; value uniform (1.32629119243 0 0); }"), "\(velocity)")
        #expect(velocity.contains("outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform (1.32629119243 0 0); } wall { type slip; }"))
        #expect(pressure.contains("inlet { type totalPressure; p0 uniform 0; value uniform 0; } outlet { type fixedValue; value uniform 0; } wall { type zeroGradient; }"))
        #expect(files["system/controlDict"]?.contains("endTime 2000;") == true && files["constant/turbulenceProperties"]?.contains("simulationType laminar;") == true)
        #expect(files["system/fvSolution"]?.contains("consistent yes;") == true && files["constant/transportProperties"]?.contains("nu 1.5e-05;") == true)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func theFanSettlesWhereItsCurveMeetsTheDucts() async throws {
        // The fan of 120 mm, 30 Pa shut off and 0.03 m³/s free, behind a screen of four dynamic pressures: 0.02032 m³/s at 9.68 Pa by
        // the formula, and the run's on 200 columns of 10 cells within 1 %.
        let duct = try duct(columns: 200, rows: 10)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fanduct-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await duct.solve(engine: FoamEngine(), in: directory, timeout: 600)
        let theory = try duct.setup.curve.operatingPoint(loss: duct.loss, area: .pi * 0.06 * 0.06, density: 1.2)
        #expect(abs(theory.flow - 0.02031784770951895) < 1e-9)
        #expect(abs(found.flow / theory.flow - 1) < 0.01, "\(found.flow) m³/s")
        #expect(abs(found.pressure / theory.pressure - 1) < 0.02, "\(found.pressure) Pa")
    }
}
