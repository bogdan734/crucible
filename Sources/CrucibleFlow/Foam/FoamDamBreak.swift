import Foundation

/// Martin and Moyce's collapse of a column of water (1952, their table 2): a column a wide and 2a high, a 2¼ in., against the wall of a
/// tank 10a long and 4a high, open above, falls under gravity; OpenFOAM's interFoam carries water and air, laminar, with surface
/// tension. The surge front against time, against theirs.
public enum FoamDamBreak {
    /// a, metres, and the acceleration of gravity, m/s².
    static let column = 0.05715
    static let gravity = 9.81

    /// The front's distance from the wall in widths of the column, Z, at each time written, in seconds from the release, from Z 1 at
    /// nought; `cellsPerA` cells to a width of the column.
    public static func solve(engine: FoamEngine, cellsPerA: Int, in directory: URL) async throws -> [(t: Double, z: Double)] {
        try caseFiles(cellsPerA: cellsPerA).write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("interFoam", in: directory, timeout: 3600)
        let count = 40 * cellsPerA * cellsPerA
        return try [(0, 1)] + FoamCase.times(in: directory).map { written in
            let text = try String(contentsOf: written.folder.appendingPathComponent("alpha.water"), encoding: .utf8)
            return (written.time, front(try FoamCase.cellValues(text, count: count), cellsPerA: cellsPerA))
        }
    }

    /// Z of the nose of the surge: the farthest point where the water's fraction falls through ½, between two cells of a row, in the rows
    /// within a quarter of a of the floor. On the floor itself the water clings, and higher up what runs ahead is spray.
    static func front(_ alpha: [Double], cellsPerA: Int) -> Double {
        let wide = 10 * cellsPerA
        return (0..<max(1, cellsPerA / 4)).compactMap { row -> Double? in
            let cells = Array(alpha[row * wide..<(row + 1) * wide])
            guard let last = cells.lastIndex(where: { $0 >= 0.5 }) else { return nil }
            let past = last + 1 < wide ? (cells[last] - 0.5) / (cells[last] - cells[last + 1]) : 0
            return (Double(last) + 0.5 + past) / Double(cellsPerA)
        }.max() ?? 0
    }

    /// T = t √(2g/a) where the front of `curve` reaches each Z of `zs` that it reaches, the times shifted as Martin and Moyce shifted
    /// theirs, to T 1.19 at Z 1.44: when their column started to fall was not known closely enough.
    static func normalized(_ curve: [(t: Double, z: Double)], at zs: [Double]) -> [(z: Double, time: Double)] {
        let scale = (2 * gravity / column).squareRoot()
        func time(at z: Double) -> Double? {
            zip(curve, curve.dropFirst()).first { $0.z < z && z <= $1.z }.map { $0.t + ($1.t - $0.t) * (z - $0.z) / ($1.z - $0.z) }
        }
        guard let start = time(at: 1.44) else { return [] }
        return zs.compactMap { z in time(at: z).map { (z, ($0 - start) * scale + 1.19) } }
    }

    /// How interFoam carries a liquid under air, here and in the tank (`FoamTank`): the liquid's share by van Leer's scheme with the
    /// interface's compression, the momentum upwind to second order, Euler in time.
    static let schemes = """
        ddtSchemes { default Euler; }
        gradSchemes { default Gauss linear; }
        divSchemes
        {
            div(rhoPhi,U) Gauss linearUpwind grad(U);
            div(phi,alpha) Gauss vanLeer;
            div(phirb,alpha) Gauss linear;
            div(((rho*nuEff)*dev2(T(grad(U))))) Gauss linear;
        }
        laplacianSchemes { default Gauss linear corrected; }
        interpolationSchemes { default linear; }
        snGradSchemes { default corrected; }
        """

    static let solution = """
        solvers
        {
            "alpha.water.*" { nAlphaCorr 2; nAlphaSubCycles 1; cAlpha 1; MULESCorr yes; nLimiterIter 5; solver smoothSolver; smoother symGaussSeidel; tolerance 1e-8; relTol 0; }
            "pcorr.*" { solver PCG; preconditioner DIC; tolerance 1e-5; relTol 0; }
            p_rgh { solver PCG; preconditioner DIC; tolerance 1e-7; relTol 0.05; }
            p_rghFinal { $p_rgh; relTol 0; }
            U { solver smoothSolver; smoother symGaussSeidel; tolerance 1e-6; relTol 0; }
        }
        PIMPLE { momentumPredictor no; nOuterCorrectors 1; nCorrectors 3; nNonOrthogonalCorrectors 0; }
        relaxationFactors { equations { ".*" 1; } }
        """

    /// The case: one layer of cells between empty faces, so the flow is two-dimensional; walls at the sides and the floor, the
    /// atmosphere above. The run lasts to T 5.5, the front then past Z 7, with a time step at a Courant number of ½, written 90 times.
    static func caseFiles(cellsPerA: Int) -> FoamCase {
        let (wide, high) = (10 * cellsPerA, 4 * cellsPerA)
        let (length, height) = (10 * column, 4 * column)
        let end = 5.5 / (2 * gravity / column).squareRoot()
        var files = FoamCase()
        files.add("system/blockMeshDict", String(format: """
            scale 1;
            vertices ((0 0 0) (%.12g 0 0) (%.12g %.12g 0) (0 %.12g 0) (0 0 0.01) (%.12g 0 0.01) (%.12g %.12g 0.01) (0 %.12g 0.01));
            blocks (hex (0 1 2 3 4 5 6 7) (%d %d 1) simpleGrading (1 1 1));
            boundary
            (
                walls { type wall; faces ((0 4 7 3) (2 6 5 1) (1 5 4 0)); }
                atmosphere { type patch; faces ((3 7 6 2)); }
                frontAndBack { type empty; faces ((0 3 2 1) (4 5 6 7)); }
            );
            """, length, length, height, height, length, length, height, height, wide, high))
        files.add("system/controlDict", String(format: """
            application interFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime %.12g;
            deltaT 1e-5;
            writeControl adjustable;
            writeInterval %.12g;
            writeFormat ascii;
            writePrecision 8;
            timeFormat general;
            timePrecision 8;
            runTimeModifiable false;
            adjustTimeStep yes;
            maxCo 0.5;
            maxAlphaCo 0.5;
            maxDeltaT 1;
            """, end, end / 90))
        files.add("system/fvSchemes", schemes)
        files.add("system/fvSolution", solution)
        files.add("constant/transportProperties", """
            phases (water air);
            water { transportModel Newtonian; nu 1e-06; rho 1000; }
            air { transportModel Newtonian; nu 1.48e-05; rho 1; }
            sigma 0.07;
            """)
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        files.add("constant/g", kind: "uniformDimensionedVectorField", String(format: "dimensions [0 1 -2 0 0 0 0];\nvalue (0 -%.12g 0);", gravity))
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (0 0 0);
            boundaryField { walls { type noSlip; } atmosphere { type pressureInletOutletVelocity; value uniform (0 0 0); } frontAndBack { type empty; } }
            """)
        files.add("0/p_rgh", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField { walls { type fixedFluxPressure; value uniform 0; } atmosphere { type totalPressure; p0 uniform 0; } frontAndBack { type empty; } }
            """)
        // The column: the cells whose centres are within a of the wall and 2a of the floor, x fastest.
        let water = (0..<wide * high).map { cell in cell % wide < cellsPerA && cell / wide < 2 * cellsPerA ? "1" : "0" }
        files.add("0/alpha.water", kind: "volScalarField", """
            dimensions [0 0 0 0 0 0 0];
            internalField nonuniform List<scalar> \(water.count)
            (
            \(water.joined(separator: "\n"))
            );
            boundaryField { walls { type zeroGradient; } atmosphere { type inletOutlet; inletValue uniform 0; value uniform 0; } frontAndBack { type empty; } }
            """)
        return files
    }
}
