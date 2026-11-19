import Foundation
import Testing

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// Air between plates heated evenly through a plastic wall, the air and the wall regions of their own solved together by OpenFOAM's
/// chtMultiRegionSimpleFoam: the heat the air takes against the exact Nusselt number of the fully developed flow, 140/17, and the drop
/// across the wall against q t / k; the run waits for `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized) struct FoamHeatedChannelTests {
    @Test func aPatchsValuesAreReadByItsName() throws {
        // The joint writes a list of reference values and one of weights before its values; only the values of the patch named are read.
        let text = """
            internalField nonuniform List<scalar> 2(1 2);
            boundaryField
            {
                inlet { type fixedValue; value uniform 300; }
                air_to_wall
                {
                    type compressible::turbulentTemperatureCoupledBaffleMixed;
                    refValue nonuniform List<scalar> 3(7 7 7);
                    valueFraction nonuniform List<scalar>
            3
            (
            0.5
            0.5
            0.5
            )
            ;
                    value nonuniform List<scalar>
            3
            (
            301
            302.5
            303
            )
            ;
                }
                heater { type wall; value nonuniform List<scalar> 3(9 9 9); }
            }
            """
        #expect(try FoamCase.patchValues(text, patch: "air_to_wall", count: 3) == [301, 302.5, 303])
        #expect(try FoamCase.patchValues(text, patch: "heater", count: 3) == [9, 9, 9])
        #expect(throws: FoamEngine.Failure.self) { try FoamCase.patchValues(text, patch: "air_to_wall", count: 4) }
        #expect(throws: FoamEngine.Failure.self) { try FoamCase.patchValues(text, patch: "inlet", count: 3) }
    }

    @Test func theExactProfileGivesTheExactNusseltNumber() {
        // Fully developed between plates heated evenly: u ∝ 1 − η² and T = K (η²/2 − η⁴/12) across the half gap, η = y/b; the wall is at
        // (5/12) K and the bulk, weighted by u, at (13/140) K, so the wall passes q = (2/3) k K / b and Nu on the hydraulic diameter 4b is
        // 140/17. Sampled at 400 cell centres, only the midpoint rule's error is left; the wall drops 0.4 K where the heated face is 0.4 K
        // above the joint.
        let (across, along) = (400, 3)
        let gain = 3 * FoamHeatedChannel.flux * FoamHeatedChannel.halfGap / (2 * FoamHeatedChannel.airConductivity)
        let rows = (0..<across).map { (Double($0) + 0.5) / Double(across) }
        let air = rows.flatMap { eta in Array(repeating: 300 + gain * (eta * eta / 2 - pow(eta, 4) / 12), count: along) }
        let velocity = rows.flatMap { eta in Array(repeating: 1 - eta * eta, count: along) }
        let joint = Array(repeating: 300 + gain * 5 / 12, count: along)
        let found = FoamHeatedChannel.measured(air: air, velocity: velocity, joint: joint, heater: joint.map { $0 + 0.4 }, across: across)
        #expect(abs(found.nusselt / (140.0 / 17) - 1) < 1e-4, "\(found)")
        #expect(abs(found.wallDrop - 0.4) < 1e-12, "\(found)")
    }

    @Test func theAirComesInFullyDevelopedAndTheWallTakesTheHeatFromOutside() throws {
        let files = FoamHeatedChannel.caseFiles(cellsAcross: 10).files
        let velocity = try #require(files["0/air/U"]), wall = try #require(files["0/wall/T"]), regions = try #require(files["constant/regionProperties"])
        // Poiseuille's parabola at the inlet: 1.5 times the mean speed at the axis, the mean speed giving Re 100 on the hydraulic diameter.
        let speed = 100 * 1.8e-5 / 1.2 / 0.02
        let inlet = try #require(velocity.split(separator: "\n").first { $0.contains("List<vector> 10") })
        let first = try #require(inlet.split(separator: "(").dropFirst().first?.split(separator: " ").first.flatMap { Double($0) })
        #expect(abs(first / (1.5 * speed * (1 - 0.05 * 0.05)) - 1) < 1e-9, "\(inlet)")
        #expect(wall.contains("heater { type externalWallHeatFluxTemperature; mode flux; q uniform 100;"))
        #expect(regions.contains("fluid (air)") && regions.contains("solid (wall)"))
        // Each side of the joint looks up the other's faces, and each side takes its own conductivity.
        #expect(try #require(files["system/air/blockMeshDict"]).contains("sampleRegion wall; samplePatch wall_to_air;"))
        #expect(try #require(files["system/wall/blockMeshDict"]).contains("sampleRegion air; samplePatch air_to_wall;"))
        #expect(try #require(files["0/air/T"]).contains("kappaMethod fluidThermo;") && wall.contains("kappaMethod solidThermo;"))
    }

    @Test(.enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) func aChannelTenCellsAcrossPassesTheExactHeat() async throws {
        // 8.2497 against 140/17 = 8.2353 (+0.18 %) on 10 cells across, in some 5 s; the wall drops q t / k = 0.4 K to 0.01 %.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-channel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamHeatedChannel.solve(engine: FoamEngine(), cellsAcross: 10, in: directory)
        let drop = FoamHeatedChannel.flux * FoamHeatedChannel.wallThickness / FoamHeatedChannel.wallConductivity
        #expect(abs(found.nusselt / (140.0 / 17) - 1) < 0.005, "\(found)")
        #expect(abs(found.wallDrop / drop - 1) < 1e-3, "\(found), against \(drop) K")
    }
}
