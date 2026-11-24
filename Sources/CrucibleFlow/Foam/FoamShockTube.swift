import CrucibleGas
import Foundation

/// Sod's shock tube (1978): air at 1 kg/m³ and 100 kPa against air at 0.125 kg/m³ and 10 kPa, at rest in a tube of 10 m, let go
/// from its middle and followed by OpenFOAM's rhoCentralFoam for Sod's time 0.2, 6.32 ms; the density then against the exact
/// solution (`GasRiemann`).
public enum FoamShockTube {
    static let length = 10.0
    static let left = GasRiemann.State(density: 1, velocity: 0, pressure: 1e5), right = GasRiemann.State(density: 0.125, velocity: 0, pressure: 1e4)
    static let gamma = 1.4, molarMass = 28.96

    /// s: 0.2 of the tube's length over √(p / ρ) of the left gas.
    static var end: Double { 0.2 * length / (left.pressure / left.density).squareRoot() }

    /// The density in each of the `cells` cells along the tube at the end, kg/m³.
    public static func solve(engine: FoamEngine, cells: Int, in directory: URL) async throws -> [Double] {
        try caseFiles(cells: cells).write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("rhoCentralFoam", in: directory, timeout: 1800)
        let text = try String(contentsOf: try FoamCase.latestTime(in: directory).appendingPathComponent("rho"), encoding: .utf8)
        return try FoamCase.cellValues(text, count: cells)
    }

    /// The exact density at the end at the middle of each of `cells` cells.
    static func exact(cells: Int) throws -> [Double] {
        let tube = try GasRiemann(left: left, right: right, gamma: gamma)
        return (0..<cells).map { cell in tube.state(at: ((Double(cell) + 0.5) / Double(cells) - 0.5) * length / end).density }
    }

    /// How far `density` is from the exact one: the mean over the cells of the difference, over the left gas's density.
    static func error(_ density: [Double]) throws -> Double {
        zip(density, try exact(cells: density.count)).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(density.count) / left.density
    }

    /// m from the tube's left end to the shock: where the density, going right, falls through the middle of the shock's jump.
    static func shockPlace(_ density: [Double]) throws -> Double? {
        let tube = try GasRiemann(left: left, right: right, gamma: gamma)
        let middle = (tube.state(at: tube.velocity + 1).density + right.density) / 2
        guard let last = density.indices.dropLast().last(where: { density[$0] >= middle && density[$0 + 1] < middle }) else { return nil }
        return (Double(last) + 0.5 + (density[last] - middle) / (density[last] - density[last + 1])) * length / Double(density.count)
    }

    /// The case: one row of cells between empty faces, the ends open; the time step keeps the Courant number at 0.2.
    static func caseFiles(cells: Int) -> FoamCase {
        let gas = FoamCompressible.gasConstant(molarMass: molarMass)
        var files = FoamCase()
        files.add("system/blockMeshDict", String(format: """
            scale 1;
            vertices ((0 0 0) (%1$.12g 0 0) (%1$.12g 1 0) (0 1 0) (0 0 1) (%1$.12g 0 1) (%1$.12g 1 1) (0 1 1));
            blocks (hex (0 1 2 3 4 5 6 7) (%2$d 1 1) simpleGrading (1 1 1));
            boundary
            (
                ends { type patch; faces ((0 4 7 3) (2 6 5 1)); }
                sides { type empty; faces ((1 5 4 0) (3 7 6 2) (0 3 2 1) (4 5 6 7)); }
            );
            """, length, cells))
        files.add("system/controlDict", String(format: """
            application rhoCentralFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime %1$.12g;
            deltaT 1e-7;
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
        // Each half of the tube at its own state, x fastest.
        func field(_ name: String, _ dimensions: String, _ value: (GasRiemann.State) -> Double) {
            let values = (0..<cells).map { String(format: "%.12g", value($0 < cells / 2 ? left : right)) }
            files.add("0/\(name)", kind: "volScalarField", """
                dimensions \(dimensions);
                internalField nonuniform List<scalar> \(cells)
                (
                \(values.joined(separator: "\n"))
                );
                boundaryField { ends { type zeroGradient; } sides { type empty; } }
                """)
        }
        field("p", "[1 -1 -2 0 0 0 0]") { $0.pressure }
        field("T", "[0 0 0 1 0 0 0]") { $0.pressure / ($0.density * gas) }
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (0 0 0);
            boundaryField { ends { type zeroGradient; } sides { type empty; } }
            """)
        return files
    }
}
