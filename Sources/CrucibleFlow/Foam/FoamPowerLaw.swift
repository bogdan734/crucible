import Foundation

/// A power-law fluid, its viscosity k γ̇^(n − 1), driven between two plates 1 m apart by a pressure gradient and solved by OpenFOAM's
/// nonNewtonianIcoFoam from rest to its steady state: the profile across the channel against the exact one.
public enum FoamPowerLaw {
    /// k, the viscosity in m²/s at a shear rate of 1/s, and G, the pressure gradient in m/s² (pressure over density, per metre).
    static let consistency = 0.01
    static let drive = 1e-3

    /// u at the centres of the `cells` cells across the channel, from the plate at y = 0 to the one at y = 1 m, of the fluid whose flow
    /// behaviour index is `index`.
    public static func solve(engine: FoamEngine, index: Double, cells: Int, in directory: URL) async throws -> [(y: Double, u: Double)] {
        try caseFiles(index: index, cells: cells).write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("nonNewtonianIcoFoam", in: directory, timeout: 3600)
        let text = try String(contentsOf: FoamCase.latestTime(in: directory).appendingPathComponent("U"), encoding: .utf8)
        let along = try velocities(text, count: 2 * cells)
        return (0..<cells).map { row in ((Double(row) + 0.5) / Double(cells), along[2 * row]) }
    }

    /// The exact u at `y`: the shear stress grows from the centre line as G |y − ½| and is k γ̇ⁿ, so the shear rate is (G |y − ½| / k)^(1/n),
    /// and its integral from the plate is n / (n + 1) (G / k)^(1/n) (½^((n + 1)/n) − |y − ½|^((n + 1)/n)).
    public static func exact(y: Double, index: Double) -> Double {
        let power = (index + 1) / index
        return index / (index + 1) * pow(drive / consistency, 1 / index) * (pow(0.5, power) - pow(abs(y - 0.5), power))
    }

    /// The case: two cells along the channel and `cells` across, between empty faces, so the flow is two-dimensional, with the pressure
    /// held at both ends and the velocity free there. The viscosity is taken from the step before, which is stable as explicit
    /// diffusion is: the step is a quarter of dy² over the viscosity at the plates, and the run lasts ten times h² over it.
    static func caseFiles(index: Double, cells: Int) -> FoamCase {
        let wallShear = pow(drive * 0.5 / consistency, 1 / index), wallViscosity = consistency * pow(wallShear, index - 1)
        let size = 1 / Double(cells), step = 0.25 * size * size / wallViscosity, end = 10 * 0.25 / wallViscosity
        let length = 0.1
        var files = FoamCase()
        files.add("system/blockMeshDict", """
            scale 1;
            vertices ((0 0 0) (\(length) 0 0) (\(length) 1 0) (0 1 0) (0 0 0.1) (\(length) 0 0.1) (\(length) 1 0.1) (0 1 0.1));
            blocks (hex (0 1 2 3 4 5 6 7) (2 \(cells) 1) simpleGrading (1 1 1));
            boundary
            (
                inlet { type patch; faces ((0 4 7 3)); }
                outlet { type patch; faces ((2 6 5 1)); }
                plates { type wall; faces ((3 7 6 2) (1 5 4 0)); }
                frontAndBack { type empty; faces ((0 3 2 1) (4 5 6 7)); }
            );
            """)
        files.add("system/controlDict", String(format: """
            application nonNewtonianIcoFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime %.12g;
            deltaT %.12g;
            writeControl runTime;
            writeInterval %.12g;
            writeFormat ascii;
            writePrecision 12;
            runTimeModifiable false;
            """, end, step, end))
        files.add("system/fvSchemes", """
            ddtSchemes { default Euler; }
            gradSchemes { default Gauss linear; }
            divSchemes { default none; div(phi,U) Gauss linear; }
            laplacianSchemes { default Gauss linear corrected; }
            interpolationSchemes { default linear; }
            snGradSchemes { default corrected; }
            """)
        files.add("system/fvSolution", """
            solvers
            {
                p { solver PCG; preconditioner DIC; tolerance 1e-12; relTol 0.01; }
                pFinal { $p; relTol 0; }
                U { solver PBiCGStab; preconditioner DILU; tolerance 1e-12; relTol 0; }
            }
            PISO { nCorrectors 2; nNonOrthogonalCorrectors 0; }
            """)
        files.add("constant/transportProperties", String(
            format: "transportModel powerLaw;\npowerLawCoeffs\n{\n    k %.12g;\n    n %.12g;\n    nuMin 1e-12;\n    nuMax 1e6;\n}", consistency, index))
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (0 0 0);
            boundaryField { "(inlet|outlet)" { type zeroGradient; } plates { type noSlip; } frontAndBack { type empty; } }
            """)
        files.add("0/p", kind: "volScalarField", String(format: """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField
            {
                inlet { type fixedValue; value uniform %.12g; }
                outlet { type fixedValue; value uniform 0; }
                plates { type zeroGradient; }
                frontAndBack { type empty; }
            }
            """, drive * length))
        return files
    }

    /// The x components of the `count` cells' velocities in a U file OpenFOAM wrote.
    static func velocities(_ text: String, count: Int) throws -> [Double] {
        guard let start = text.range(of: "internalField"), let end = text.range(of: "boundaryField", range: start.upperBound..<text.endIndex) else {
            throw FoamEngine.Failure("U has no list of cell values")
        }
        let along = text[start.upperBound..<end.lowerBound].split(separator: ")").compactMap { piece -> Double? in
            guard let open = piece.lastIndex(of: "(") else { return nil }
            let numbers = piece[piece.index(after: open)...].split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            return numbers.count == 3 ? numbers[0] : nil
        }
        guard along.count == count else { throw FoamEngine.Failure("U holds \(along.count) cell velocities, not \(count)") }
        return along
    }
}
