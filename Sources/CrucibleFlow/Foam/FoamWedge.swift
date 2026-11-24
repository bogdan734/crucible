import CrucibleGas
import Foundation

/// A ramp in a supersonic stream of air, two-dimensional: the stream, at 100 kPa and 300 K, runs a quarter of a metre over a flat
/// floor and meets a ramp a metre long that turns it; OpenFOAM's rhoCentralFoam carries it, without viscosity, for eight passes of
/// the stream, when it stands still. The shock's angle and the pressure on the ramp, against the oblique shock (`GasDynamics`).
public enum FoamWedge {
    public struct Result: Equatable, Sendable {
        /// The angle the shock stands at to the stream, rad, and the pressure on the ramp over the stream's.
        public let shockAngle: Double
        public let pressureRatio: Double
    }

    static let ahead = 0.25, length = 1.0, height = 1.0
    static let pressure = 1e5, temperature = 300.0
    static let gamma = 1.4, molarMass = 28.96

    /// A stream at `mach` turned through `deflection` rad, on `cells` cells to the metre.
    public static func solve(engine: FoamEngine, mach: Double, deflection: Double, cells: Int, in directory: URL) async throws -> Result {
        try caseFiles(mach: mach, deflection: deflection, cells: cells).write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("rhoCentralFoam", in: directory, timeout: 3600)
        let grid = grid(cells: cells)
        let text = try String(contentsOf: try FoamCase.latestTime(in: directory).appendingPathComponent("p"), encoding: .utf8)
        let field = try FoamCase.cellValues(text, count: (grid.ahead + grid.along) * grid.up)
        let expected = try GasDynamics.obliqueShock(mach: mach, deflection: deflection, gamma: gamma).jump.pressure
        guard let found = measure(field, deflection: deflection, cells: cells, middle: pressure * (1 + expected) / 2) else {
            throw FoamEngine.Failure("no shock stands over the ramp")
        }
        return found
    }

    /// Cells along the floor ahead of the ramp, along the ramp and up.
    static func grid(cells: Int) -> (ahead: Int, along: Int, up: Int) {
        (Int((ahead * Double(cells)).rounded()), Int((length * Double(cells)).rounded()), Int((height * Double(cells)).rounded()))
    }

    /// The shock and the ramp's pressure in a field of pressures, the cells over the floor first and then those over the ramp, x
    /// fastest: in each column of cells from a quarter to seven eighths of the ramp the shock is where the pressure, going up, falls
    /// through `middle`; the line of least squares through those points is the shock, and the mean of the cells on the ramp there its
    /// pressure. Nil when fewer than two columns have a shock.
    static func measure(_ field: [Double], deflection: Double, cells: Int, middle: Double) -> Result? {
        let grid = grid(cells: cells), rise = length * tan(deflection)
        func cell(_ column: Int, _ row: Int) -> Double { field[grid.ahead * grid.up + column + grid.along * row] }
        let columns = grid.along / 4..<grid.along - grid.along / 8
        let points: [(x: Double, y: Double)] = columns.compactMap { column in
            let x = (Double(column) + 0.5) / Double(grid.along) * length, bottom = rise * x / length
            guard let row = (1..<grid.up).last(where: { cell(column, $0 - 1) >= middle && cell(column, $0) < middle }) else { return nil }
            let part = (cell(column, row - 1) - middle) / (cell(column, row - 1) - cell(column, row))
            return (x, bottom + (Double(row) - 0.5 + part) / Double(grid.up) * (height - bottom))
        }
        guard points.count >= 2 else { return nil }
        let (meanX, meanY) = (points.reduce(0) { $0 + $1.x } / Double(points.count), points.reduce(0) { $0 + $1.y } / Double(points.count))
        let slope = points.reduce(0) { $0 + ($1.x - meanX) * ($1.y - meanY) } / points.reduce(0) { $0 + ($1.x - meanX) * ($1.x - meanX) }
        let ramp = columns.reduce(0) { $0 + cell($1, 0) } / Double(columns.count)
        return Result(shockAngle: atan(slope), pressureRatio: ramp / pressure)
    }

    /// The case: one layer of cells between empty faces; the stream comes in at the left, leaves at the right and through the top;
    /// the floor ahead is a plane of symmetry, the ramp a wall the gas slips along.
    static func caseFiles(mach: Double, deflection: Double, cells: Int) -> FoamCase {
        let grid = grid(cells: cells), rise = length * tan(deflection)
        let speed = mach * (gamma * FoamCompressible.gasConstant(molarMass: molarMass) * temperature).squareRoot()
        let end = 8 * (ahead + length) / speed
        var files = FoamCase()
        files.add("system/blockMeshDict", String(format: """
            scale 1;
            vertices
            (
                (-%1$.12g 0 0) (0 0 0) (%2$.12g %3$.12g 0) (-%1$.12g %4$.12g 0) (0 %4$.12g 0) (%2$.12g %4$.12g 0)
                (-%1$.12g 0 1) (0 0 1) (%2$.12g %3$.12g 1) (-%1$.12g %4$.12g 1) (0 %4$.12g 1) (%2$.12g %4$.12g 1)
            );
            blocks
            (
                hex (0 1 4 3 6 7 10 9) (%5$d %7$d 1) simpleGrading (1 1 1)
                hex (1 2 5 4 7 8 11 10) (%6$d %7$d 1) simpleGrading (1 1 1)
            );
            boundary
            (
                inlet { type patch; faces ((0 6 9 3)); }
                outlet { type patch; faces ((2 5 11 8) (3 9 10 4) (4 10 11 5)); }
                floor { type symmetryPlane; faces ((0 1 7 6)); }
                ramp { type wall; faces ((1 2 8 7)); }
                sides { type empty; faces ((0 3 4 1) (1 4 5 2) (6 7 10 9) (7 8 11 10)); }
            );
            """, ahead, length, rise, height, grid.ahead, grid.along, grid.up))
        files.add("system/controlDict", String(format: """
            application rhoCentralFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime %1$.12g;
            deltaT 1e-8;
            writeControl adjustable;
            writeInterval %1$.12g;
            writeFormat ascii;
            writePrecision 10;
            timeFormat general;
            timePrecision 10;
            runTimeModifiable false;
            adjustTimeStep yes;
            maxCo 0.2;
            maxDeltaT 1;
            """, end))
        files.add("system/fvSchemes", FoamCompressible.schemes)
        files.add("system/fvSolution", FoamCompressible.solution)
        files.add("constant/thermophysicalProperties", FoamCompressible.thermo(molarMass: molarMass, gamma: gamma))
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        files.add("0/U", kind: "volVectorField", String(format: """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (%1$.12g 0 0);
            boundaryField { inlet { type fixedValue; value uniform (%1$.12g 0 0); } outlet { type zeroGradient; } floor { type symmetryPlane; } ramp { type slip; } sides { type empty; } }
            """, speed))
        for (name, value, dimensions) in [("p", pressure, "[1 -1 -2 0 0 0 0]"), ("T", temperature, "[0 0 0 1 0 0 0]")] {
            files.add("0/\(name)", kind: "volScalarField", String(format: """
                dimensions %2$@;
                internalField uniform %1$.12g;
                boundaryField { inlet { type fixedValue; value uniform %1$.12g; } outlet { type zeroGradient; } floor { type symmetryPlane; } ramp { type zeroGradient; } sides { type empty; } }
                """, value, dimensions))
        }
        return files
    }
}
