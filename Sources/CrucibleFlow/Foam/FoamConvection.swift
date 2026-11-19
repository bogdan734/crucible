import Foundation

/// Air in a square cavity of 1 m, its left wall 1 K warmer than its right one and the top and bottom shut to heat, solved steady and
/// laminar by OpenFOAM's buoyantBoussinesqSimpleFoam on `cells` × `cells` equal cells: the heat the walls pass, against de Vahl Davis's
/// benchmark (1983).
public enum FoamConvection {
    /// The mean Nusselt number of the hot wall and of the cold one at the Rayleigh number asked, the Prandtl number 0.71 of air.
    public static func solve(engine: FoamEngine, rayleigh: Double, cells: Int, in directory: URL) async throws -> (hot: Double, cold: Double) {
        try caseFiles(rayleigh: rayleigh, cells: cells).write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("buoyantBoussinesqSimpleFoam", in: directory, timeout: 3600)
        let times = try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { name in Double(name).map { (name: name, time: $0) } }
        guard let last = times.max(by: { $0.time < $1.time }), last.time > 0 else { throw FoamEngine.Failure("buoyantBoussinesqSimpleFoam wrote no time") }
        let text = try String(contentsOf: directory.appendingPathComponent("\(last.name)/T"), encoding: .utf8)
        return nusselt(try temperatures(text, count: cells * cells), cells: cells)
    }

    /// The mean Nusselt number of the hot wall (x = 0, at 1 K) and of the cold one (x = 1, at 0 K) from the cells' temperatures, x
    /// fastest: the gradient at a wall from the quadratic through it and its two nearest cells, the mean over the height.
    static func nusselt(_ temperatures: [Double], cells: Int) -> (hot: Double, cold: Double) {
        let size = 1 / Double(cells)
        var (hot, cold) = (0.0, 0.0)
        for row in stride(from: 0, to: cells * cells, by: cells) {
            hot += (8 - 9 * temperatures[row] + temperatures[row + 1]) / (3 * size)
            cold += (9 * temperatures[row + cells - 1] - temperatures[row + cells - 2]) / (3 * size)
        }
        return (hot / Double(cells), cold / Double(cells))
    }

    /// The case: one layer of cells between empty faces, so the flow is two-dimensional. Ra = g β ΔT L³ Pr / ν² with g 9.81 m/s², β
    /// 0.001 1/K, ΔT 1 K and L 1 m: the viscosity sets the Rayleigh number. Central differences; the run stops when the residuals of
    /// p_rgh, U and T are under 1e-6, or after 10 000 iterations.
    static func caseFiles(rayleigh: Double, cells: Int) -> FoamCase {
        let (gravity, expansion, prandtl) = (9.81, 1e-3, 0.71)
        let viscosity = (gravity * expansion * prandtl / rayleigh).squareRoot()
        var files = FoamCase()
        files.add("system/blockMeshDict", """
            scale 1;
            vertices ((0 0 0) (1 0 0) (1 1 0) (0 1 0) (0 0 0.1) (1 0 0.1) (1 1 0.1) (0 1 0.1));
            blocks (hex (0 1 2 3 4 5 6 7) (\(cells) \(cells) 1) simpleGrading (1 1 1));
            boundary
            (
                hot { type wall; faces ((0 4 7 3)); }
                cold { type wall; faces ((2 6 5 1)); }
                sides { type wall; faces ((3 7 6 2) (1 5 4 0)); }
                frontAndBack { type empty; faces ((0 3 2 1) (4 5 6 7)); }
            );
            """)
        files.add("system/controlDict", """
            application buoyantBoussinesqSimpleFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime 10000;
            deltaT 1;
            writeControl timeStep;
            writeInterval 10000;
            writeFormat ascii;
            writePrecision 12;
            runTimeModifiable false;
            """)
        files.add("system/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes { default Gauss linear; }
            divSchemes { default none; div(phi,U) bounded Gauss linear; div(phi,T) bounded Gauss linear; div((nuEff*dev2(T(grad(U))))) Gauss linear; }
            laplacianSchemes { default Gauss linear corrected; }
            interpolationSchemes { default linear; }
            snGradSchemes { default corrected; }
            """)
        files.add("system/fvSolution", """
            solvers
            {
                p_rgh { solver PCG; preconditioner DIC; tolerance 1e-10; relTol 0.01; }
                "(U|T)" { solver PBiCGStab; preconditioner DILU; tolerance 1e-10; relTol 0.1; }
            }
            SIMPLE { nNonOrthogonalCorrectors 0; pRefCell 0; pRefValue 0; residualControl { p_rgh 1e-6; U 1e-6; T 1e-6; } }
            relaxationFactors { fields { p_rgh 0.7; } equations { U 0.5; T 0.7; } }
            """)
        files.add("constant/transportProperties", String(
            format: "transportModel Newtonian;\nnu %.12g;\nbeta %.12g;\nTRef 0.5;\nPr %.12g;\nPrt 0.85;", viscosity, expansion, prandtl))
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        files.add("constant/g", kind: "uniformDimensionedVectorField", String(format: "dimensions [0 1 -2 0 0 0 0];\nvalue (0 -%.12g 0);", gravity))
        let walls = "\"(hot|cold|sides)\""
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (0 0 0);
            boundaryField { \(walls) { type noSlip; } frontAndBack { type empty; } }
            """)
        files.add("0/T", kind: "volScalarField", """
            dimensions [0 0 0 1 0 0 0];
            internalField uniform 0.5;
            boundaryField
            {
                hot { type fixedValue; value uniform 1; }
                cold { type fixedValue; value uniform 0; }
                sides { type zeroGradient; }
                frontAndBack { type empty; }
            }
            """)
        for (name, kind, wall) in [("p_rgh", "[0 2 -2 0 0 0 0]", "fixedFluxPressure; rho rhok"), ("p", "[0 2 -2 0 0 0 0]", "calculated"), ("alphat", "[0 2 -1 0 0 0 0]", "calculated")] {
            files.add("0/\(name)", kind: "volScalarField", """
                dimensions \(kind);
                internalField uniform 0;
                boundaryField { \(walls) { type \(wall); value uniform 0; } frontAndBack { type empty; } }
                """)
        }
        return files
    }

    /// The `count` cells' values of a scalar field file OpenFOAM wrote.
    static func temperatures(_ text: String, count: Int) throws -> [Double] {
        guard let field = text.range(of: "internalField"), let open = text[field.upperBound...].firstIndex(of: "("),
              let close = text[open...].firstIndex(of: ")")
        else { throw FoamEngine.Failure("T has no list of cell values") }
        let values = text[text.index(after: open)..<close].split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard values.count == count else { throw FoamEngine.Failure("T holds \(values.count) cell values, not \(count)") }
        return values
    }
}
