import Foundation
import Testing

@testable import CrucibleFlow

/// The wind over empty ground on simpleFoam and k-ε: the cells that grow from the ground, the case with the atmosphere's own
/// conditions, how the profile is read, and the run that must still have the wind it was given.
@Suite(.serialized) struct FoamWindFetchTests {
    private let wind = WindProfile(speed: 10, height: 6, roughness: 0.01)

    @Test func theCellsGrowFromTheGround() {
        // Five rows from a first cell of a metre to 31 m: 1 + 2 + 4 + 8 + 16, each twice the one under it; their middles follow.
        let small = FoamWindFetch(.init(wind: wind, length: 40, height: 31, columns: 4, rows: 5))
        #expect(abs(small.growth - 2) < 1e-9 && zip(small.heights, [0.5, 2, 5, 11, 23]).allSatisfy { abs($0 - $1) < 1e-8 }, "\(small.heights)")
        // From a first cell of half a metre the same five rows fill 15.5 m.
        let low = FoamWindFetch(.init(wind: wind, length: 40, height: 15.5, columns: 4, rows: 5, firstCell: 0.5))
        #expect(abs(low.growth - 2) < 1e-9 && zip(low.heights, [0.25, 1, 2.5, 5.5, 11.5]).allSatisfy { abs($0 - $1) < 1e-8 }, "\(low.heights)")
        // Hargreaves and Wright's mesh: 50 rows from a metre to 500 m grow by 7.6 % each.
        #expect(abs(FoamWindFetch(.init(wind: wind)).growth - 1.0760308637925085) < 1e-9)
    }

    @Test func theCaseIsTheWindOverRoughGround() throws {
        let files = FoamWindFetch(.init(wind: wind, length: 40, height: 31, columns: 4, rows: 5, iterations: 300)).caseFiles().files
        let mesh = try #require(files["system/blockMeshDict"])
        #expect(mesh.contains("vertices ((0 0 0) (40.0 0 0) (40.0 1 0) (0 1 0) (0 0 31.0) (40.0 0 31.0) (40.0 1 31.0) (0 1 31.0));"), "\(mesh)")
        #expect(mesh.contains("blocks (hex (0 1 2 3 4 5 6 7) (4 1 5) simpleGrading (1 1 16));") && mesh.contains("ground { type wall; faces ((0 3 2 1)); }"))
        #expect(mesh.contains("top { type patch; faces ((4 5 6 7)); }") && mesh.contains("sides { type empty; faces ((0 1 5 4) (3 7 6 2)); }"))
        // The wind by OpenFOAM's atmosphere: 10 m/s at 6 m over a roughness of 0.01 m, κ 0.4 and Cμ 0.09 as the formulas have them.
        let profile = "flowDir (1 0 0); zDir (0 0 1); Uref 10; Zref 6; z0 uniform 0.01; d uniform 0; kappa 0.4; Cmu 0.09;"
        let velocity = try #require(files["0/U"]), energy = try #require(files["0/k"]), dissipation = try #require(files["0/epsilon"])
        #expect(velocity.contains("inlet { type atmBoundaryLayerInletVelocity; \(profile) value uniform (0 0 0); }"), "\(velocity)")
        // The top is pulled with the stress the wind carries, u*² = 0.3908 m²/s²; the ground holds the air.
        #expect(velocity.contains("top { type fixedShearStress; tau (0.3907965733 0 0); value uniform (0 0 0); }") && velocity.contains("ground { type noSlip; }"))
        #expect(velocity.contains("internalField uniform (10 0 0);") && velocity.contains("outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform (0 0 0); }"))
        #expect(energy.contains("inlet { type atmBoundaryLayerInletK; \(profile) value uniform 0; }") && energy.contains("internalField uniform 1.302655244;"))
        #expect(energy.contains("ground { type kqRWallFunction; value uniform 0; }") && energy.contains("top { type zeroGradient; }"))
        #expect(dissipation.contains("inlet { type atmBoundaryLayerInletEpsilon; \(profile) value uniform 0; }") && dissipation.contains("internalField uniform 0.1016229171;"))
        #expect(dissipation.contains("ground { type epsilonWallFunction; Cmu 0.09; kappa 0.4; value uniform 0.1016229171; }"))
        #expect(files["0/nut"]?.contains("ground { type atmNutkWallFunction; kappa 0.4; Cmu 0.09; z0 uniform 0.01; value uniform 0; }") == true)
        #expect(files["0/p"]?.contains("outlet { type fixedValue; value uniform 0; }") == true)
        // k-ε with σ_ε of 1.11, with which the profile solves the model; the atmosphere's library; 300 iterations.
        #expect(files["constant/turbulenceProperties"]?.contains("RASModel kEpsilon;") == true)
        #expect(files["constant/turbulenceProperties"]?.contains("kEpsilonCoeffs { Cmu 0.09; C1 1.44; C2 1.92; sigmaEps 1.11; }") == true)
        let control = try #require(files["system/controlDict"])
        #expect(control.contains("libs (atmosphericModels);") && control.contains("endTime 300;"))
    }

    @Test func theProfileIsReadBeforeTheEnd() {
        // 200 columns of two rows: the profile is the 198th column's, a hundredth of the fetch before its end.
        let fetch = FoamWindFetch(.init(wind: wind, length: 2000, height: 3, columns: 200, rows: 2))
        var velocity = [Double](repeating: 1, count: 400), energy = [Double](repeating: 2, count: 400)
        (velocity[197], velocity[397], energy[197], energy[397]) = (6, 8, 1.2, 1.4)
        let found = fetch.read(velocity: velocity, energy: energy)
        #expect(found.speeds == [6, 8] && found.energies == [1.2, 1.4] && found.heights == fetch.heights && found.heights.count == 2)
    }

    @Test func theWorstErrorIsTheLargestUpToAHeight() {
        // Speeds 1 %, 3 % and 2 % off the profile at 0.5, 2 and 5 m, and 9 % off at 11 m: up to 6 m the worst is 3 %, up to 11 m 9 %.
        let fetch = FoamWindFetch(.init(wind: wind, length: 40, height: 31, columns: 4, rows: 5))
        let heights = [0.5, 2, 5, 11, 23], off = [1.01, 0.97, 1.02, 1.09, 1]
        let result = FoamWindFetch.Result(heights: heights, speeds: zip(heights, off).map { wind.speed(at: $0) * $1 }, energies: [])
        #expect(abs(fetch.worstSpeedError(result, below: 6) - 0.03) < 1e-12 && abs(fetch.worstSpeedError(result, below: 11) - 0.09) < 1e-12)
        #expect(fetch.worstSpeedError(result, below: 0.1) == 0)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func theWindIsStillThereAKilometreOn() async throws {
        // A kilometre of Hargreaves and Wright's fetch on 100 columns: near its end the speeds up to 100 m are the profile's within
        // 5 %, and the turbulence has not died: within 15 % of u*² / √Cμ.
        let fetch = FoamWindFetch(.init(wind: wind, length: 1000, columns: 100, iterations: 2000))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fetch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await fetch.solve(engine: FoamEngine(), in: directory, timeout: 600)
        #expect(fetch.worstSpeedError(found, below: 100) < 0.05, "\(fetch.worstSpeedError(found, below: 100))")
        let energies = zip(found.heights, found.energies).filter { $0.0 <= 100 }.map(\.1)
        #expect(energies.allSatisfy { abs($0 / wind.energy - 1) < 0.15 }, "\(energies)")
    }
}
