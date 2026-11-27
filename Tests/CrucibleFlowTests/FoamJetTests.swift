import Foundation
import Testing

@testable import CrucibleFlow

/// A round jet out of a wall on simpleFoam and k-ω SST: its mesh, the case, how its axis speed and half-width are read, the two
/// constants fitted to them, and the run against the measured jet.
@Suite(.serialized) struct FoamJetTests {
    private let jet = FoamJet(.init(diameter: 0.1, speed: 20, cellsPerRadius: 4))

    @Test func theCellsAreFineWhereTheJetStarts() {
        // A nozzle of 0.1 m on four cells to its radius: columns of 25 mm to 10 diameters, growing by 2 % each to 60; from the axis
        // eight cells to a diameter, sixteen more growing to 20 diameters.
        let stations = jet.stations
        #expect(stations.first == 0 && abs(stations[40] - 1) < 1e-12 && stations.last == 6 && zip(stations, stations.dropFirst()).allSatisfy { $0 < $1 })
        #expect((0..<40).allSatisfy { abs(stations[$0 + 1] - stations[$0] - 0.025) < 1e-12 })
        #expect(abs(stations[41] - stations[40] - 0.025) < 1e-12 && abs(stations[42] - stations[41] - 0.0255) < 1e-12)
        #expect(jet.radial == FoamAxialMesh.Radial(band: 0.1, near: 8, reach: 2, far: 16))
    }

    @Test func theJetComesOutOfAWallIntoStillAir() throws {
        let files = jet.caseFiles().files
        let mesh = try #require(files["system/blockMeshDict"])
        // The wall is a wall to the solver, which measures its model's two halves by the distance from it.
        #expect(mesh.contains("inlet { type wall; faces (") && mesh.contains("outer { type patch; faces (") && mesh.contains("(1 24 1) simpleGrading (1 ((0.05 8 1) (0.95 16 32.2013189605)) 1)"), "\(mesh.prefix(2500))")
        // The first four faces of the wall, to 50 mm, are the nozzle: 20 m/s there and none on the rest.
        let velocity = try #require(files["0/U"])
        let still = [String](repeating: "(0 0 0)", count: 20).joined(separator: " ")
        #expect(velocity.contains("inlet { type fixedValue; value nonuniform List<vector> 24 ((20 0 0) (20 0 0) (20 0 0) (20 0 0) \(still)); }"), "\(velocity)")
        #expect(velocity.contains("outer { type pressureInletOutletVelocity; value uniform (0 0 0); }") && velocity.contains("internalField uniform (0 0 0);"))
        #expect(files["0/p"]?.contains("outer { type totalPressure; p0 uniform 0; value uniform 0; }") == true && files["0/p"]?.contains("outlet { type fixedValue; value uniform 0; }") == true)
        // 1 % of turbulence in the jet, k = 1.5 (0.2)² = 0.06, in eddies of 7 mm: ω = √k / (0.09^¼ · 0.007) = 63.89 1/s. The still
        // air: k of 1e-6 and an eddy viscosity of the air's own, ω = 1e-6 / 1.5e-5.
        let energy = try #require(files["0/k"]), rate = try #require(files["0/omega"])
        let quiet = [String](repeating: "1e-06", count: 20).joined(separator: " "), slow = [String](repeating: "0.06666666667", count: 20).joined(separator: " ")
        #expect(energy.contains("inlet { type fixedValue; value nonuniform List<scalar> 24 (0.06 0.06 0.06 0.06 \(quiet)); }"), "\(energy)")
        #expect(energy.contains("internalField uniform 1e-06;") && energy.contains("outer { type inletOutlet; inletValue uniform 1e-06; value uniform 1e-06; }"))
        #expect(rate.contains("inlet { type fixedValue; value nonuniform List<scalar> 24 (63.8876565 63.8876565 63.8876565 63.8876565 \(slow)); }"), "\(rate)")
        #expect(rate.contains("dimensions [0 0 -1 0 0 0 0];") && rate.contains("internalField uniform 0.06666666667;"))
        #expect(files["constant/turbulenceProperties"]?.contains("RASModel kOmegaSST;") == true && files["0/nut"]?.contains("inlet { type calculated; value uniform 0; }") == true)
        // Set going gently: the jet starts in air that stands still.
        #expect(files["system/fvSolution"]?.contains("consistent no;") == true && files["system/fvSchemes"]?.contains("div(phi,omega) bounded Gauss limitedLinear 1;") == true)
        #expect(files["system/controlDict"]?.contains("endTime 8000;") == true)
    }

    @Test func theAxisAndTheHalfWidthAreReadColumnByColumn() {
        // Every column the same: the speed falls in a straight line from 10 m/s on the axis to nothing 0.1 m out. The first cell's
        // middle, 6.25 mm out, has 9.375 m/s; half of that is where the line passes 53.125 mm, between the fifth and sixth cells.
        let rows = jet.radial.cells, faces = jet.radial.faces, columns = jet.stations.count - 1
        let column: [Double] = (0..<rows).map { row in
            let middle: Double = (faces[row] + faces[row + 1]) / 2
            return max(0, 10 - 100 * middle)
        }
        let found = jet.read(velocity: (0..<columns).flatMap { _ in column })
        #expect(found.x.count == columns && abs(found.x[0] - 0.0125) < 1e-12 && abs(found.x[40] - 1.0125) < 1e-12)
        #expect(found.axis.allSatisfy { abs($0 - 9.375) < 1e-12 } && found.halfWidth.allSatisfy { abs(($0 ?? 0) - 0.053125) < 1e-12 }, "\(found.halfWidth.prefix(2))")
        // A column where the air nowhere falls to half the axis's speed has no half-width.
        let flat = jet.read(velocity: [Double](repeating: 3, count: columns * rows))
        #expect(flat.halfWidth.allSatisfy { $0 == nil } && flat.axis.allSatisfy { $0 == 3 })
    }

    @Test func theConstantsAreTheSlopesOfTwoLines() throws {
        // A jet of 0.1 m at 20 m/s whose axis speed is 20 · 5 d / (x − 2 d) and whose half-width is 0.1 (x − 2 d): B is 5, S is 0.1,
        // wherever the lines are fitted. Columns without a half-width are left out; fewer than three give nothing.
        let x = (10...50).map { 0.1 * Double($0) }
        var result = FoamJet.Result(x: x, axis: x.map { 20 * 5 * 0.1 / ($0 - 0.2) }, halfWidth: x.map { 0.1 * ($0 - 0.2) })
        let fitted = try #require(jet.constants(result, from: 20, to: 40))
        #expect(abs(fitted.decay - 5) < 1e-9 && abs(fitted.spread - 0.1) < 1e-9, "\(fitted)")
        (result.axis[25], result.halfWidth[25]) = (1e9, nil)
        let without = try #require(jet.constants(result, from: 20, to: 40))
        #expect(abs(without.decay - 5) < 1e-9 && abs(without.spread - 0.1) < 1e-9)
        #expect(jet.constants(result, from: 20, to: 20.15) == nil && jet.constants(result, from: 60, to: 80) == nil)
        // Two columns are a line through two points: nothing is fitted.
        #expect(jet.constants(result, from: 20, to: 21) == nil && jet.constants(result, from: 20, to: 22) != nil)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func theJetSlowsAndWidensNearlyAsMeasured() async throws {
        // On eight cells to the nozzle's radius: between 15 and 30 diameters the axis speed falls as 1/x with a constant within 25 %
        // of the measured 5.8, and the half-width grows within 45 % of the measured 0.094 — too fast, as this family of models does.
        let coarse = FoamJet(.init(diameter: 0.1, speed: 20, cellsPerRadius: 8, iterations: 3000))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-jet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await coarse.solve(engine: FoamEngine(), in: directory, timeout: 900)
        let fitted = try #require(coarse.constants(found, from: 15, to: 30))
        #expect(abs(fitted.decay / RoundJet.decay - 1) < 0.25, "B \(fitted.decay)")
        #expect(fitted.spread > RoundJet.spread && fitted.spread < 1.45 * RoundJet.spread, "S \(fitted.spread)")
    }
}
