import Foundation

/// Air between two plates heated evenly through their walls, laminar at Re 100 on the hydraulic diameter: half the channel, from its
/// axis to a plastic wall whose outer face takes a steady flux, the air and the wall regions of their own joined at their common face and
/// solved together by OpenFOAM's chtMultiRegionSimpleFoam. Half way along the flow is fully developed, and there the heat the air takes
/// has an exact Nusselt number, 140/17, and the wall drops q t / k.
public enum FoamHeatedChannel {
    /// Half the gap between the plates, the wall's thickness (m), its conductivity (W/(m K)) and the flux on its outer face (W/m²).
    static let halfGap = 0.005
    static let wallThickness = 0.002
    static let wallConductivity = 0.5
    static let flux = 100.0
    /// The air: viscosity (Pa s), heat capacity (J/(kg K)), Prandtl number and density (kg/m³), the density held so its properties are.
    static let viscosity = 1.8e-5
    static let heatCapacity = 1000.0
    static let prandtl = 0.7
    static let density = 1.2
    static var airConductivity: Double { viscosity * heatCapacity / prandtl }

    /// The Nusselt number on the hydraulic diameter, four half gaps, and the drop across the wall in K, half way along, on `cellsAcross`
    /// cells from the axis to the wall.
    public static func solve(engine: FoamEngine, cellsAcross: Int, in directory: URL) async throws -> (nusselt: Double, wallDrop: Double) {
        try caseFiles(cellsAcross: cellsAcross).write(to: directory)
        _ = try await engine.run("blockMesh", ["-region", "air"], in: directory, timeout: 120)
        _ = try await engine.run("blockMesh", ["-region", "wall"], in: directory, timeout: 120)
        _ = try await engine.run("chtMultiRegionSimpleFoam", in: directory, timeout: 3600)
        let last = try FoamCase.latestTime(in: directory)
        func field(_ path: String) throws -> String { try String(contentsOf: last.appendingPathComponent(path), encoding: .utf8) }
        let (air, wall, along) = (try field("air/T"), try field("wall/T"), cellsAlong(cellsAcross))
        return measured(
            air: try FoamCase.cellValues(air, count: along * cellsAcross),
            velocity: try FoamCase.velocities(try field("air/U"), count: along * cellsAcross),
            joint: try FoamCase.patchValues(air, patch: "air_to_wall", count: along),
            heater: try FoamCase.patchValues(wall, patch: "heater", count: along), across: cellsAcross)
    }

    /// Nu and the wall's drop in the middle column of cells, from the air's temperatures and speeds, x fastest, and the temperatures of
    /// the joint's faces and of the heated face's: the bulk temperature, weighted by the speed, against the joint's, the wall passing q.
    static func measured(air: [Double], velocity: [Double], joint: [Double], heater: [Double], across: Int) -> (nusselt: Double, wallDrop: Double) {
        let along = joint.count, middle = joint.count / 2
        let column = (0..<across).map { row in (speed: velocity[row * along + middle], temperature: air[row * along + middle]) }
        let bulk = column.map { $0.speed * $0.temperature }.reduce(0, +) / column.map(\.speed).reduce(0, +)
        return (flux * 4 * halfGap / (airConductivity * (joint[middle] - bulk)), heater[middle] - joint[middle])
    }

    /// The case: one layer of cells between empty faces, so the flow is two-dimensional; the channel 12 hydraulic diameters long, its
    /// cells four times as long as they are high, and the wall's cells as high as the air's. Poiseuille's parabola comes in at 300 K; the
    /// joint holds the temperature and the flux equal on both sides, each side with its own conductivity. Energy is solved without
    /// relaxation; the solver has no stop on its residuals, so it runs 100 iterations a cell across, twice what it needs.
    static func caseFiles(cellsAcross: Int) -> FoamCase {
        let along = cellsAlong(cellsAcross), wallCells = max(2, Int((Double(cellsAcross) * wallThickness / halfGap).rounded()))
        let speed = 100 * viscosity / density / (4 * halfGap)
        var files = FoamCase()
        let mapped = "type mappedWall; sampleMode nearestPatchFace;"
        files.add("system/air/blockMeshDict", blockMesh(from: 0, to: halfGap, cells: cellsAcross, along: along, patches: """
            inlet { type patch; faces ((0 4 7 3)); }
            outlet { type patch; faces ((1 2 6 5)); }
            axis { type symmetryPlane; faces ((0 1 5 4)); }
            air_to_wall { \(mapped) sampleRegion wall; samplePatch wall_to_air; faces ((3 7 6 2)); }
            """))
        files.add("system/wall/blockMeshDict", blockMesh(from: halfGap, to: halfGap + wallThickness, cells: wallCells, along: along, patches: """
            wall_to_air { \(mapped) sampleRegion air; samplePatch air_to_wall; faces ((0 1 5 4)); }
            heater { type wall; faces ((3 7 6 2)); }
            ends { type wall; faces ((0 4 7 3) (1 2 6 5)); }
            """))
        files.add("constant/regionProperties", "regions ( fluid (air) solid (wall) );")
        files.add("constant/g", kind: "uniformDimensionedVectorField", "dimensions [0 1 -2 0 0 0 0];\nvalue (0 0 0);")
        files.add("constant/air/thermophysicalProperties", String(format: """
            thermoType { type heRhoThermo; mixture pureMixture; transport const; thermo hConst; equationOfState rhoConst; specie specie; energy sensibleEnthalpy; }
            mixture { specie { molWeight 28.9; } thermodynamics { Cp %.12g; Hf 0; } transport { mu %.12g; Pr %.12g; } equationOfState { rho %.12g; } }
            """, heatCapacity, viscosity, prandtl, density))
        files.add("constant/air/turbulenceProperties", "simulationType laminar;")
        files.add("constant/wall/thermophysicalProperties", String(format: """
            thermoType { type heSolidThermo; mixture pureMixture; transport constIso; thermo hConst; equationOfState rhoConst; specie specie; energy sensibleEnthalpy; }
            mixture { specie { molWeight 100; } transport { kappa %.12g; } thermodynamics { Hf 0; Cp 1500; } equationOfState { rho 1200; } }
            """, wallConductivity))
        for region in ["air", "wall"] { files.add("constant/\(region)/radiationProperties", "radiation off;\nradiationModel none;") }
        files.add("system/controlDict", """
            application chtMultiRegionSimpleFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime \(100 * cellsAcross);
            deltaT 1;
            writeControl timeStep;
            writeInterval \(100 * cellsAcross);
            writeFormat ascii;
            writePrecision 12;
            runTimeModifiable false;
            """)
        files.add("system/fvSchemes", "")
        files.add("system/fvSolution", "")
        files.add("system/air/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes { default Gauss linear; }
            divSchemes { default none; div(phi,U) bounded Gauss linearUpwind grad(U); div(phi,h) bounded Gauss linear; div(phi,K) bounded Gauss linear; div(((rho*nuEff)*dev2(T(grad(U))))) Gauss linear; }
            laplacianSchemes { default Gauss linear corrected; }
            interpolationSchemes { default linear; }
            snGradSchemes { default corrected; }
            """)
        files.add("system/air/fvSolution", """
            solvers
            {
                p_rgh { solver PCG; preconditioner DIC; tolerance 1e-9; relTol 0.01; maxIter 200; }
                U { solver PBiCGStab; preconditioner DILU; tolerance 1e-10; relTol 0.1; }
                h { solver PBiCGStab; preconditioner DILU; tolerance 1e-12; relTol 0; }
            }
            SIMPLE { momentumPredictor yes; nNonOrthogonalCorrectors 0; pRefCell 0; pRefValue 100000; }
            relaxationFactors { fields { rho 1; p_rgh 0.7; } equations { U 0.5; h 1; } }
            """)
        files.add("system/wall/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes { default Gauss linear; }
            divSchemes { default none; }
            laplacianSchemes { default none; laplacian(alpha,h) Gauss linear corrected; }
            interpolationSchemes { default linear; }
            snGradSchemes { default corrected; }
            """)
        files.add("system/wall/fvSolution", """
            solvers { h { solver PCG; preconditioner DIC; tolerance 1e-12; relTol 0; } }
            SIMPLE { nNonOrthogonalCorrectors 0; }
            relaxationFactors { equations { h 1; } }
            """)
        let rows = (0..<cellsAcross).map { (Double($0) + 0.5) / Double(cellsAcross) }
        let parabola = rows.map { String(format: "(%.12g 0 0)", 1.5 * speed * (1 - $0 * $0)) }.joined(separator: " ")
        let joint = "type compressible::turbulentTemperatureCoupledBaffleMixed; Tnbr T; kappaMethod %@; value uniform 300;"
        files.add("0/air/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (\(speed) 0 0);
            boundaryField
            {
                inlet { type fixedValue; value nonuniform List<vector> \(cellsAcross) (\(parabola)); }
                outlet { type zeroGradient; }
                axis { type symmetryPlane; }
                air_to_wall { type noSlip; }
                frontAndBack { type empty; }
            }
            """)
        files.add("0/air/T", kind: "volScalarField", """
            dimensions [0 0 0 1 0 0 0];
            internalField uniform 300;
            boundaryField
            {
                inlet { type fixedValue; value uniform 300; }
                outlet { type zeroGradient; }
                axis { type symmetryPlane; }
                air_to_wall { \(String(format: joint, "fluidThermo")) }
                frontAndBack { type empty; }
            }
            """)
        files.add("0/air/p", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            internalField uniform 100000;
            boundaryField { ".*" { type calculated; value uniform 100000; } axis { type symmetryPlane; } frontAndBack { type empty; } }
            """)
        files.add("0/air/p_rgh", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            internalField uniform 100000;
            boundaryField
            {
                "(inlet|air_to_wall)" { type fixedFluxPressure; value uniform 100000; }
                outlet { type fixedValue; value uniform 100000; }
                axis { type symmetryPlane; }
                frontAndBack { type empty; }
            }
            """)
        files.add("0/wall/T", kind: "volScalarField", """
            dimensions [0 0 0 1 0 0 0];
            internalField uniform 300;
            boundaryField
            {
                wall_to_air { \(String(format: joint, "solidThermo")) }
                heater { type externalWallHeatFluxTemperature; mode flux; q uniform \(String(format: "%.12g", flux)); kappaMethod solidThermo; value uniform 300; }
                ends { type zeroGradient; }
                frontAndBack { type empty; }
            }
            """)
        files.add("0/wall/p", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            internalField uniform 100000;
            boundaryField { ".*" { type calculated; value uniform 100000; } frontAndBack { type empty; } }
            """)
        return files
    }

    /// Cells along the channel, 12 hydraulic diameters long, its cells four times as long as they are high.
    private static func cellsAlong(_ cellsAcross: Int) -> Int { 12 * cellsAcross }

    /// One block from y `low` to `high`, `cells` high and `along` long, a millimetre deep between empty faces, with `patches` named on
    /// its faces: (0 4 7 3) upstream, (1 2 6 5) downstream, (0 1 5 4) below and (3 7 6 2) above.
    private static func blockMesh(from low: Double, to high: Double, cells: Int, along: Int, patches: String) -> String {
        let length = 48 * halfGap
        return String(format: """
            scale 1;
            vertices ((0 %2$.12g 0) (%1$.12g %2$.12g 0) (%1$.12g %3$.12g 0) (0 %3$.12g 0) (0 %2$.12g 0.001) (%1$.12g %2$.12g 0.001) (%1$.12g %3$.12g 0.001) (0 %3$.12g 0.001));
            blocks (hex (0 1 2 3 4 5 6 7) (%4$d %5$d 1) simpleGrading (1 1 1));
            boundary
            (
            %6$@
                frontAndBack { type empty; faces ((0 3 2 1) (4 5 6 7)); }
            );
            """, length, low, high, along, cells, patches)
    }
}
