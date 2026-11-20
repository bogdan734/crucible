import Foundation
import Testing
import simd

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// Air past heated bodies, each a region of its own solved with the air by OpenFOAM's chtMultiRegionSimpleFoam: the files, the tables
/// read back, and a heated ball against the heat Yuge measured in air; the run waits for `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized) struct FoamHeatedBodiesTests {
    @Test func eachHeatedBodyIsAZoneAndARegionOfItsOwn() throws {
        let files = FoamCases.heatedBall(speed: 0.075, power: 0.01, level: 4).caseFiles().files
        let snappy = try #require(files["system/snappyHexMeshDict"])
        #expect(snappy.contains("ball { level (4 4); faceZone ball; cellZone ball; cellZoneInside inside; }"))
        #expect(snappy.contains("ball.stl { type triSurfaceMesh; name ball; }") && !snappy.contains("body.stl"), "no plain walls, so no body surface")
        #expect(files["constant/triSurface/ball.stl"] != nil && files["constant/triSurface/body.stl"] == nil)
        #expect(try #require(files["constant/regionProperties"]).contains("fluid (domain0) solid (ball)"))
        #expect(try #require(files["system/ball/fvOptions"]).contains("volumeMode absolute; sources { h (0.01 0); }"))
        #expect(try #require(files["constant/ball/thermophysicalProperties"]).contains("kappa 200.0;"))
        // The air keeps its density and has the setup's viscosity: μ = ν ρ.
        let air = try #require(files["constant/domain0/thermophysicalProperties"])
        #expect(air.contains("equationOfState rhoConst;") && air.contains("rho 1.225;") && air.contains("Pr 0.71;") && air.contains("Cp 1005.0;"))
        let controls = try #require(files["system/controlDict"])
        #expect(controls.contains("region domain0; patches (domain0_to_ball);") && controls.contains("region ball; regionType patch; name ball_to_domain0;"))
        // The surface's temperature weighted by area, and the body's hottest cell.
        #expect(controls.contains("fields (T); operation areaAverage;") && controls.contains("fields (T); operation max;"))
    }

    @Test func theAirMeetsEachBodyAtAJoint() throws {
        let laminar = FoamCases.heatedBall(speed: 0.075, power: 0.01, level: 4).regionFiles().files
        let joint = "type compressible::turbulentTemperatureCoupledBaffleMixed; Tnbr T; kappaMethod"
        #expect(try #require(laminar["0/domain0/T"]).contains("\"domain0_to_.*\" { \(joint) fluidThermo;"))
        // The air comes in at its own temperature: before the body nothing warms it, so a free inlet would pass every run here.
        #expect(try #require(laminar["0/domain0/T"]).contains("inlet { type fixedValue; value uniform 288.15; }"))
        #expect(try #require(laminar["0/ball/T"]).contains("ball_to_domain0 { \(joint) solidThermo;"))
        #expect(try #require(laminar["0/domain0/U"]).contains("\"(body|domain0_to_.*)\" { type noSlip; }"))
        #expect(laminar["0/domain0/alphat"] == nil && laminar["0/domain0/k"] == nil)
        // Turbulent air carries k, ω and the eddy viscosity, and its heat through the walls' layer by Jayatilleke's wall function.
        let turbulent = FoamCases.heatedBall(speed: 7.3, power: 0.5, level: 5, flow: .turbulent(intensity: 0.002, viscosityRatio: 10)).regionFiles().files
        #expect(try #require(turbulent["0/domain0/alphat"]).contains("compressible::alphatJayatillekeWallFunction; Prt 0.85;"))
        #expect(turbulent["0/domain0/k"] != nil && turbulent["0/domain0/omega"] != nil && turbulent["0/domain0/nut"] != nil)
    }

    @Test func threeSetsOfMeasurementsMeetInTheirMean() {
        // At Re 10 000: Yuge 59.16, Raithby and Eckert 59.84, Will, Kruyt and Venner 62.40, so 60.47; at 50 000: 145.1, 156.4 and 167.7,
        // so 156.4.
        #expect(abs(FoamCases.measuredBallNusselt(reynolds: 1e4) / 60.47 - 1) < 1e-3, "\(FoamCases.measuredBallNusselt(reynolds: 1e4))")
        #expect(abs(FoamCases.measuredBallNusselt(reynolds: 5e4) / 156.39 - 1) < 1e-3, "\(FoamCases.measuredBallNusselt(reynolds: 5e4))")
    }

    @Test func aTablesLastNumberIsRead() throws {
        #expect(try FoamHeatedBodies.last("# Time max(T)\n100 300.5\n600 301.25\n") == 301.25)
        #expect(try FoamHeatedBodies.last("# Time patch min max integral\n600\tdomain0_to_ball\t2.08\t15.1\t0.0099978\n") == 0.0099978)
        #expect(throws: FoamEngine.Failure.self) { try FoamHeatedBodies.last("# Time max(T)\n") }
    }

    @Test(.enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) func aHeatedBallPassesYugesHeat() async throws {
        // Re 102.7: Yuge measured Nu = 2 + 0.493 √Re in air (1960, as Will, Kruyt and Venner 2017 give it, their eq. 5), 7.00 here; on
        // cubes of a 32nd of the diameter at the surface the prototype gave 6.976 (−0.3 %) after 600 iterations, 6.980 after 300. All
        // 10 mW leave through the surface.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-ball-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamCases.heatedBall(speed: 0.075, power: 0.01, level: 4, processes: 2, iterations: 300).solve(engine: FoamEngine(), in: directory, timeout: 1800)
        let heat = try #require(found.heat["ball"])
        let conductivity = 1.789e-5 * 1005 / 0.71, reynolds = 0.075 * 0.02 * 1.225 / 1.789e-5
        let nusselt = 0.01 / (Double.pi * 0.02 * conductivity * (heat.surface - 288.15))
        #expect(abs(heat.toAir / 0.01 - 1) < 0.01, "\(heat)")
        #expect(abs(nusselt / (2 + 0.493 * reynolds.squareRoot()) - 1) < 0.05, "Nu \(nusselt), \(heat)")
        #expect(heat.hottest > heat.surface, "\(heat)")
    }
}
