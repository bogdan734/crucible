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
        // On a moving road the floor goes with the air; told the road's own velocity, as under a wind at an angle, with that.
        let ball = FoamCases.heatedBall(speed: 0.075, power: 0.01, level: 4)
        var road = ball.setup
        road.floor = .moving
        #expect(try #require(FoamHeatedBodies(road, bodies: ball.bodies, air: ball.air).regionFiles().files["0/domain0/U"]).contains("floor { type fixedValue; value uniform (0.075 0 0); }"))
        road.roadVelocity = [0.05, -0.02, 0]
        #expect(try #require(FoamHeatedBodies(road, bodies: ball.bodies, air: ball.air).regionFiles().files["0/domain0/U"]).contains("floor { type fixedValue; value uniform (0.05 -0.02 0.0); }"))
    }

    @Test func inTurbulentAirTheBodysFacesGetFlatCellsThinEnoughForTheHeat() throws {
        // The ball of 20 mm at Re 50 000 (36.5 m/s), surface cells of 0.3125 mm (level 5): the laminar layer the heat crosses is some
        // L / √Re, so the first cell is L / (10 √Re) = 8.9 µm; cells 1.3 times thicker each fill one surface cell: 9 of them, the
        // outermost 0.233 of a surface cell. At level 4 (0.625 mm) a face snapped to the ball bulges h² / (4 L) = 4.9 µm, and the first
        // cell is three bulges, 14.6 µm, in 10 layers; at Re 100 000 on level 3 it is no flatter than 1 to 100; and a first cell that
        // would be thick is 0.3 of a surface cell in the least number of layers, 3.
        func layers(_ reynolds: Double, _ level: Int) -> (count: Int, expansion: Double, outermost: Double)? {
            FoamHeatedBodies.wallLayers(
                FoamCases.heatedBall(speed: reynolds * 1.789e-5 / 1.225 / 0.02, power: 1, level: level, flow: .turbulent(intensity: 0.002, viscosityRatio: 10)).setup)
        }
        let fine = try #require(layers(5e4, 5)), coarse = try #require(layers(5e4, 4))
        #expect(fine.count == 9 && fine.expansion == 1.3 && abs(fine.outermost - 0.2334) < 5e-4, "\(fine)")
        #expect(coarse.count == 10 && abs(coarse.outermost * 0.625e-3 / pow(1.3, 9) - 14.65e-6) < 0.05e-6, "\(coarse)")
        let flat = try #require(layers(1e5, 3))
        #expect(abs(flat.outermost * 1.25e-3 / pow(1.3, Double(flat.count - 1)) - 0.75 * 1.25e-3 * 1.25e-3 / 0.02) < 1e-9, "the bulge rules at level 3: \(flat)")
        // At Re 4 000 000 on level 6 (0.156 mm) the heat's layer would ask for 1 µm: the first cell is a hundredth of a surface cell.
        let thin = try #require(layers(4e6, 6))
        #expect(abs(thin.outermost / pow(1.3, Double(thin.count - 1)) - 0.01) < 1e-12, "no flatter than 1 to 100: \(thin)")
        let slow = try #require(layers(50, 5))
        #expect(slow.count == 3 && abs(slow.outermost - 0.3 * 1.69) < 1e-9, "\(slow)")
        // In laminar air there are none, and the mesh is checked as before.
        let laminar = FoamCases.heatedBall(speed: 0.075, power: 0.01, level: 4)
        #expect(FoamHeatedBodies.wallLayers(laminar.setup) == nil && laminar.zoneLayers.isEmpty)
        let plain = try #require(laminar.caseFiles().files["system/snappyHexMeshDict"])
        #expect(plain.contains("addLayers false;") && plain.contains("minTetQuality 1e-15;") && plain.contains("minVol 1e-13;"))
    }

    @Test func theLayersAreLaidOnBothSidesOfTheBodysFaces() throws {
        // The same layers under the zone's name (one side of its faces) and with _slave (the other): on the air's side alone
        // snappyHexMesh gives them all up. The check of the cells' tetrahedra is off for them: a cell as thin as its face is warped
        // fails it, and with it on two fifths of the faces kept their layers.
        let ball = FoamCases.heatedBall(speed: 36.5, power: 1, level: 5, flow: .turbulent(intensity: 0.002, viscosityRatio: 10))
        let snappy = try #require(ball.caseFiles().files["system/snappyHexMeshDict"])
        let entry = "{ nSurfaceLayers 9; expansionRatio 1.3; finalLayerThickness "
        #expect(snappy.contains("ball \(entry)") && snappy.contains("ball_slave \(entry)") && snappy.contains("addLayers true;"), "\(ball.zoneLayers)")
        #expect(snappy.contains("minTetQuality -1e30;") && snappy.contains("minVol 1e-20;") && !snappy.contains("body { nSurfaceLayers"))
        // The air's temperature is held within half and ten times the far air's while the flow starts.
        let limits = try #require(ball.caseFiles().files["system/domain0/fvOptions"])
        #expect(limits.contains("type limitTemperature;") && limits.contains("min 144.075; max 2881.5;"), "\(limits)")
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
