import CrucibleGas
import Foundation
import Testing

@testable import CrucibleFlow

/// A ramp in a supersonic stream on rhoCentralFoam: the case, how the shock is read off the pressure, and the run against the
/// oblique shock relation.
@Suite(.serialized) struct FoamWedgeTests {
    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    @Test func theCaseIsARampInAStream() throws {
        // Mach 2 over a 10° ramp on 40 cells to the metre: 10 cells ahead of the ramp, 40 along it and 40 up; the ramp rises tan 10° =
        // 0.1763 m; the stream at 2 √(1.4 · 287.10 · 300) = 694.5 m/s, 100 kPa and 300 K, followed for eight passes of its 1.25 m.
        let files = FoamWedge.caseFiles(mach: 2, deflection: radians(10), cells: 40).files
        let mesh = try #require(files["system/blockMeshDict"])
        #expect(mesh.contains("(-0.25 0 0) (0 0 0) (1 0.176326980708 0) (-0.25 1 0) (0 1 0) (1 1 0)"), "\(mesh)")
        #expect(mesh.contains("hex (0 1 4 3 6 7 10 9) (10 40 1) simpleGrading (1 1 1)") && mesh.contains("hex (1 2 5 4 7 8 11 10) (40 40 1) simpleGrading (1 1 1)"))
        #expect(mesh.contains("ramp { type wall; faces ((1 2 8 7)); }") && mesh.contains("floor { type symmetryPlane; faces ((0 1 7 6)); }"))
        let velocity = try #require(files["0/U"])
        #expect(velocity.contains("internalField uniform (694.500327119 0 0);") && velocity.contains("ramp { type slip; }") && velocity.contains("inlet { type fixedValue; value uniform (694.500327119 0 0); }"), "\(velocity)")
        #expect(files["0/p"]?.contains("inlet { type fixedValue; value uniform 100000; }") == true && files["0/T"]?.contains("internalField uniform 300;") == true)
        #expect(files["0/p"]?.contains("dimensions [1 -1 -2 0 0 0 0];") == true && files["0/T"]?.contains("dimensions [0 0 0 1 0 0 0];") == true)
        let control = try #require(files["system/controlDict"])
        #expect(control.contains(String(format: "endTime %.12g;", 8 * 1.25 / 694.500327119)) && control.contains("maxCo 0.2;"), "\(control)")
        #expect(files["constant/thermophysicalProperties"]?.contains("Cp 1004.8556341;") == true && files["system/fvSchemes"]?.contains("fluxScheme Kurganov;") == true)
    }

    @Test func theShockIsReadOffThePressure() throws {
        // A field with the exact shock of Mach 2 over 10° drawn into it on 40 cells to the metre: 170.66 kPa under the line at 39.31°
        // from the ramp's foot, 100 kPa over it, each cell the mean of what it holds. The angle read back is within 0.2 % (0.09 %:
        // the shock is put between two cells' means by a straight line) and the ramp's pressure exact. A field with no shock has no
        // answer.
        let deflection = radians(10), cells = 40
        let shock = try GasDynamics.obliqueShock(mach: 2, deflection: deflection, gamma: 1.4)
        let grid = FoamWedge.grid(cells: cells), rise = tan(deflection)
        var field = [Double](repeating: 1e5, count: (grid.ahead + grid.along) * grid.up)
        for row in 0..<grid.up {
            for column in 0..<grid.along {
                let x = (Double(column) + 0.5) / Double(grid.along), bottom = rise * x
                // The share of the cell's height under the shock's line.
                let (low, high) = (bottom + Double(row) / Double(grid.up) * (1 - bottom), bottom + Double(row + 1) / Double(grid.up) * (1 - bottom))
                let under = min(max((x * tan(shock.angle) - low) / (high - low), 0), 1)
                field[grid.ahead * grid.up + column + grid.along * row] = 1e5 * (1 + under * (shock.jump.pressure - 1))
            }
        }
        let found = try #require(FoamWedge.measure(field, deflection: deflection, cells: cells, middle: 1e5 * (1 + shock.jump.pressure) / 2))
        #expect(abs(found.shockAngle / shock.angle - 1) < 0.002 && abs(found.pressureRatio / shock.jump.pressure - 1) < 1e-12, "\(found.shockAngle / shock.angle - 1)")
        #expect(FoamWedge.measure([Double](repeating: 1e5, count: field.count), deflection: deflection, cells: cells, middle: 1.35e5) == nil)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aRampsShockStandsWhereTheRelationSays() async throws {
        // Mach 2 over 10° on 50 cells to the metre: the shock at 39.31° within 1 % (the prototype +0.20 %), the ramp's pressure 1.7066
        // times the stream's within 0.5 % (+0.04 %).
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-wedge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamWedge.solve(engine: FoamEngine(), mach: 2, deflection: radians(10), cells: 50, in: directory)
        let exact = try GasDynamics.obliqueShock(mach: 2, deflection: radians(10), gamma: 1.4)
        #expect(abs(found.shockAngle / exact.angle - 1) < 0.01 && abs(found.pressureRatio / exact.jump.pressure - 1) < 0.005, "\(found) against \(exact)")
    }
}
