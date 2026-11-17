import Foundation

/// The lid-driven square cavity at Re 100 solved by OpenFOAM's icoFoam on `cells` × `cells` cells: a side of 1 m, the lid at 1 m/s,
/// ν 0.01 m²/s, run 15 s to its steady state; the check against Ghia 1982 that the LBM's own cavity takes too.
public enum FoamCavity {
    /// u along the vertical centre line, 129 points from the floor to the lid.
    public static func solve(engine: FoamEngine, cells: Int, in directory: URL) async throws -> [(y: Double, u: Double)] {
        try caseFiles(cells: cells).write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("icoFoam", in: directory, timeout: 600)
        let sampled = directory.appendingPathComponent("postProcessing/centreline/15/centreline_U.xy")
        return try centreline(String(contentsOf: sampled, encoding: .utf8))
    }

    /// The case: one layer of cells between empty faces, so the flow is two-dimensional; the time step keeps the Courant number at
    /// 0.64 of a cell's crossing.
    static func caseFiles(cells: Int) -> FoamCase {
        var files = FoamCase()
        files.add("system/blockMeshDict", """
            scale 1;
            vertices ((0 0 0) (1 0 0) (1 1 0) (0 1 0) (0 0 0.1) (1 0 0.1) (1 1 0.1) (0 1 0.1));
            blocks (hex (0 1 2 3 4 5 6 7) (\(cells) \(cells) 1) simpleGrading (1 1 1));
            boundary
            (
                movingWall { type wall; faces ((3 7 6 2)); }
                fixedWalls { type wall; faces ((0 4 7 3) (2 6 5 1) (1 5 4 0)); }
                frontAndBack { type empty; faces ((0 3 2 1) (4 5 6 7)); }
            );
            """)
        files.add("system/controlDict", """
            application icoFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime 15;
            deltaT \(0.64 / Double(cells));
            writeControl runTime;
            writeInterval 15;
            writeFormat ascii;
            writePrecision 10;
            runTimeModifiable false;
            functions
            {
                centreline
                {
                    type sets;
                    libs (sampling);
                    writeControl writeTime;
                    interpolationScheme cellPoint;
                    setFormat raw;
                    fields (U);
                    sets
                    {
                        centreline { type uniform; axis y; start (0.5 0 0.05); end (0.5 1 0.05); nPoints 129; }
                    }
                }
            }
            """)
        files.add("system/fvSchemes", """
            ddtSchemes { default Euler; }
            gradSchemes { default Gauss linear; }
            divSchemes { default none; div(phi,U) Gauss linear; }
            laplacianSchemes { default Gauss linear orthogonal; }
            interpolationSchemes { default linear; }
            snGradSchemes { default orthogonal; }
            """)
        files.add("system/fvSolution", """
            solvers
            {
                p { solver PCG; preconditioner DIC; tolerance 1e-07; relTol 0.05; }
                pFinal { $p; relTol 0; }
                U { solver smoothSolver; smoother symGaussSeidel; tolerance 1e-07; relTol 0; }
            }
            PISO { nCorrectors 2; nNonOrthogonalCorrectors 0; pRefCell 0; pRefValue 0; }
            """)
        files.add("constant/transportProperties", "nu 0.01;")
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (0 0 0);
            boundaryField
            {
                movingWall { type fixedValue; value uniform (1 0 0); }
                fixedWalls { type noSlip; }
                frontAndBack { type empty; }
            }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField
            {
                movingWall { type zeroGradient; }
                fixedWalls { type zeroGradient; }
                frontAndBack { type empty; }
            }
            """)
        return files
    }

    /// The raw sample's rows, y then the three components of U, apart by spaces and tabs.
    static func centreline(_ text: String) -> [(y: Double, u: Double)] {
        text.split(separator: "\n").compactMap { line in
            let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            return numbers.count >= 2 ? (numbers[0], numbers[1]) : nil
        }
    }
}
