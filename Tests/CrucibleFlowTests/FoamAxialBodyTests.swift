import CrucibleGas
import Foundation
import Testing

@testable import CrucibleFlow

/// A body of revolution nose-on in a supersonic stream on rhoCentralFoam: the wedge of a mesh round it, how its surface is read, and a
/// cone against Taylor and Maccoll's solution.
@Suite(.serialized) struct FoamAxialBodyTests {
    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    private func cone(columns: Int = 2, ahead: Int = 2, rows: Int = 2, iterations: Int = 100) -> FoamAxialBody {
        let shape = FoamAxialBody.cone(halfAngle: radians(10), length: 1, columns: columns)
        return FoamAxialBody(
            .init(stations: shape.stations, radii: shape.radii, mach: 2, ahead: 0.5, reach: 1, aheadCells: ahead, radialCells: rows, iterations: iterations))
    }

    @Test func theMeshRunsFromTheAxisOntoTheBody() throws {
        // Two columns ahead of the nose, their inner edge on the axis, and two along a cone of 10°: three points to a station ahead
        // and at the nose, four on the body, at 0.5 tan 10° = 0.0882 and tan 10°. The first column of the body starts on the axis and
        // ends on the cone. The stream leaves through the far end and the outer radius.
        let mesh = try #require(cone().caseFiles().files["system/blockMeshDict"])
        #expect(mesh.contains("(-0.5 0 0) (-0.5 0.999048221582 -0.0436193873653) (-0.5 0.999048221582 0.0436193873653)"), "\(mesh)")
        #expect(mesh.contains("(0.5 0.0880795782468 -0.00384563743724) (0.5 0.0880795782468 0.00384563743724) (0.5 0.999048221582 -0.0436193873653) (0.5 0.999048221582 0.0436193873653)"))
        #expect(mesh.contains("hex (0 3 4 1 0 3 5 2) (1 2 1)") && mesh.contains("hex (6 9 11 7 6 10 12 8) (1 2 1)") && mesh.contains("hex (9 13 15 11 10 14 16 12) (1 2 1)"))
        #expect(mesh.contains("inlet { type patch; faces ((0 0 2 1)); }") && mesh.contains("outlet { type patch; faces ((13 15 16 14) (1 2 5 4) (4 5 8 7) (7 8 12 11) (11 12 16 15)); }"))
        #expect(mesh.contains("body { type wall; faces ((6 9 10 6) (9 13 14 10)); }") && mesh.contains("axis { type empty; faces ((0 3 3 0) (3 6 6 3)); }"))
        #expect(mesh.contains("front { type wedge; faces ((0 1 4 3) (3 4 7 6) (6 7 11 9) (9 11 15 13)); }") && mesh.contains("back { type wedge; faces ((0 3 5 2) (3 6 8 5) (6 10 12 8) (10 14 16 12)); }"))
    }

    @Test func theStreamComesAtItsMachNumber() throws {
        // Mach 2 in air at 300 K is 694.5 m/s; the gas slips along the body; each cell marches at its own time step.
        let files = cone().caseFiles().files
        #expect(files["0/U"]?.contains("internalField uniform (694.500327119 0 0);") == true && files["0/U"]?.contains("body { type slip; }") == true, "\(files["0/U"] ?? "")")
        #expect(files["0/U"]?.contains("inlet { type fixedValue; value uniform (694.500327119 0 0); } outlet { type zeroGradient; }") == true)
        #expect(files["0/p"]?.contains("inlet { type fixedValue; value uniform 100000; } outlet { type zeroGradient; } body { type zeroGradient; }") == true)
        #expect(files["0/T"]?.contains("internalField uniform 300;") == true && files["system/fvSchemes"]?.contains("default localEuler;") == true)
        #expect(files["system/controlDict"]?.contains("endTime 100;") == true && files["system/controlDict"]?.contains("rDeltaTSmoothingCoeff 0.5;") == true)
    }

    @Test func theBodysPressureAndItsDragAreReadFromTheCells() throws {
        // Two columns ahead and two over the cone, two cells out: the pressure on the body is each body column's inner cell, 130 and
        // 120 kPa. The drag: the first column's surface shows the stream the ring from 0 to 0.0882 m, the second from there to 0.1763;
        // (30 · 0.0882² + 20 · (0.1763² − 0.0882²)) kPa over the dynamic pressure 0.7 · 100 kPa · 4 and 0.1763².
        let body = cone()
        let found = body.read(pressure: [1e5, 1e5, 1e5, 1e5, 1.3e5, 1.1e5, 1.2e5, 1e5])
        #expect(found.x == [0.25, 0.75] && found.surfacePressure == [1.3e5, 1.2e5] && found.pressure == [[1.3e5, 1.1e5], [1.2e5, 1e5]])
        let (near, far) = (0.5 * tan(radians(10)), tan(radians(10)))
        #expect(abs(found.pressureDrag - (3e4 * near * near + 2e4 * (far * far - near * near)) / (2.8e5 * far * far)) < 1e-12, "\(found.pressureDrag)")
        // A cone under one pressure all over has that pressure's coefficient for its drag.
        #expect(abs(body.read(pressure: [1e5, 1e5, 1e5, 1e5, 1.28e5, 1e5, 1.28e5, 1e5]).pressureDrag - 0.1) < 1e-12)
    }

    @Test func theShockIsReadOffThePressureRoundTheBody() throws {
        // A field with a shock drawn at 31.2° from the nose of the 10° cone on 40 columns of 40 cells: 129 kPa inside it, 100 outside,
        // each cell the mean of what it holds. Read back within 0.3 %; no shock, no answer.
        let body = cone(columns: 40, ahead: 10, rows: 40), angle = radians(31.2)
        var field = [Double](repeating: 1e5, count: 50 * 40)
        for column in 0..<40 {
            let x = (Double(column) + 0.5) / 40, inside = x * tan(radians(10))
            for row in 0..<40 {
                let (low, high) = (inside + Double(row) / 40 * (1 - inside), inside + Double(row + 1) / 40 * (1 - inside))
                field[(10 + column) * 40 + row] = 1e5 + 0.29e5 * min(max((x * tan(angle) - low) / (high - low), 0), 1)
            }
        }
        let found = try #require(body.shockAngle(body.read(pressure: field), middle: 1.145e5))
        #expect(abs(found / angle - 1) < 0.003, "\(found / angle - 1)")
        #expect(body.shockAngle(body.read(pressure: [Double](repeating: 1e5, count: 2000)), middle: 1.145e5) == nil)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aConesShockAndDragAreTaylorAndMaccolls() async throws {
        // A cone of 10° at Mach 2 on 30 columns of 30 cells: the shock at 31.21° within 2 %, and the pressure drag coefficient the
        // surface pressure's own, (1.2925 − 1) / 2.8 = 0.1045, within 4 %.
        let shape = FoamAxialBody.cone(halfAngle: radians(10), length: 1, columns: 30)
        let body = FoamAxialBody(.init(stations: shape.stations, radii: shape.radii, mach: 2, ahead: 0.25, reach: 1, aheadCells: 8, radialCells: 30, iterations: 3000))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await body.solve(engine: FoamEngine(), in: directory, timeout: 900)
        let exact = try GasDynamics.cone(mach: 2, halfAngle: radians(10), gamma: 1.4)
        let behind = try GasDynamics.normalShock(mach: 2 * sin(exact.shockAngle), gamma: 1.4).pressure
        let shock = try #require(body.shockAngle(found, middle: 1e5 * (1 + behind) / 2))
        #expect(abs(shock / exact.shockAngle - 1) < 0.02, "shock \(shock * 180 / .pi)°")
        #expect(abs(found.pressureDrag / ((exact.surfacePressure - 1) / 2.8) - 1) < 0.04, "drag \(found.pressureDrag)")
    }
}
