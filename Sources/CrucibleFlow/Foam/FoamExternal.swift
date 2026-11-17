import Foundation
import simd

/// Air past a solid given as an STL surface, steady and incompressible: OpenFOAM's snappyHexMesh cuts the solid out of a box of
/// cubes and refines them toward it, simpleFoam solves the mean flow, laminar or with Menter's k-ω SST, and forceCoeffs gives the
/// coefficients. Metres and seconds; the flow runs along +x, z is up.
public struct FoamExternal: Sendable {
    public enum Flow: Sendable, Equatable {
        case laminar
        /// Menter's k-ω SST with the inflow's turbulence: its intensity and its length scale, m.
        case turbulent(intensity: Double, lengthScale: Double)
    }

    /// The tunnel round the solid and how finely it is cut.
    public struct Setup: Sendable {
        /// ASCII STL, m.
        public var surface: String
        public var speed: Double
        /// m²/s.
        public var viscosity: Double
        public var flow: Flow
        /// The tunnel; a point inside it and outside the solid is where the air is. With `floor` the tunnel's bottom is a wall the
        /// air sticks to, as a wind tunnel's ground board; without, it slips as the other sides do.
        public var floor: Bool
        public var low: SIMD3<Double>
        public var high: SIMD3<Double>
        public var air: SIMD3<Double>
        /// m: the background cubes' side.
        public var cell: Double
        /// Refinement on the surface (each level halves the cube), and in the box round the solid and its wake.
        public var surfaceLevel: Int
        public var near: (low: SIMD3<Double>, high: SIMD3<Double>, level: Int)
        /// Cells grown out of the surface, 0 for none.
        public var layers: Int
        /// m² and m that the coefficients are taken on.
        public var area: Double
        public var length: Double
        public var iterations: Int
        /// Processes for the solver.
        public var processes: Int

        public init(
            surface: String, speed: Double, viscosity: Double, flow: Flow, floor: Bool = false, low: SIMD3<Double>, high: SIMD3<Double>, air: SIMD3<Double>, cell: Double,
            surfaceLevel: Int, near: (low: SIMD3<Double>, high: SIMD3<Double>, level: Int), layers: Int, area: Double, length: Double, iterations: Int,
            processes: Int
        ) {
            (self.surface, self.speed, self.viscosity, self.flow, self.floor) = (surface, speed, viscosity, flow, floor)
            (self.low, self.high, self.air, self.cell) = (low, high, air, cell)
            (self.surfaceLevel, self.near, self.layers, self.area, self.length, self.iterations, self.processes) = (surfaceLevel, near, layers, area, length, iterations, processes)
        }
    }

    /// What the run came to: the coefficients averaged over its last tenth of iterations, how far they still moved there, the
    /// cells and the iterations run.
    public struct Result: Sendable, Equatable {
        public var drag: Double
        public var lift: Double
        public var side: Double
        /// The largest swing of the drag coefficient over the last tenth, a measure of how settled it is.
        public var dragSwing: Double
        public var cells: Int
        public var iterations: Int
    }

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("surfaceFeatureExtract", in: directory, timeout: 300)
        _ = try await engine.run("snappyHexMesh", ["-overwrite"], in: directory, timeout: timeout)
        let check = try await engine.run("checkMesh", in: directory, timeout: 300)
        if setup.processes > 1 {
            _ = try await engine.run("decomposePar", ["-force"], in: directory, timeout: 600)
            _ = try await engine.run("mpirun", ["-np", "\(setup.processes)", "simpleFoam", "-parallel"], in: directory, timeout: timeout)
        } else {
            _ = try await engine.run("simpleFoam", in: directory, timeout: timeout)
        }
        let table = try String(contentsOf: directory.appendingPathComponent("postProcessing/coefficients/0/coefficient.dat"), encoding: .utf8)
        return try Self.result(coefficients: table, check: check)
    }

    /// The coefficients' table and checkMesh's log read into a result.
    static func result(coefficients table: String, check: String) throws -> Result {
        var names: [String] = []
        var rows: [[Double]] = []
        for line in table.split(separator: "\n") {
            if line.hasPrefix("#") {
                let words = line.dropFirst().split(whereSeparator: \.isWhitespace).map(String.init)
                if words.first == "Time" { names = words }
                continue
            }
            let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            if !numbers.isEmpty { rows.append(numbers) }
        }
        guard let drag = names.firstIndex(of: "Cd"), let lift = names.firstIndex(of: "Cl"), let side = names.firstIndex(of: "Cs"), !rows.isEmpty else {
            throw FoamEngine.Failure("the coefficients' table has no Cd, Cl and Cs columns or no rows")
        }
        let tail = rows.suffix(max(rows.count / 10, 1))
        func mean(_ column: Int) -> Double { tail.map { $0[column] }.reduce(0, +) / Double(tail.count) }
        let drags = tail.map { $0[drag] }
        let cells = check.split(separator: "\n").first { $0.contains("cells:") && !$0.contains("Overall") }
            .flatMap { $0.split(whereSeparator: \.isWhitespace).last.flatMap { Int($0) } } ?? 0
        return Result(
            drag: mean(drag), lift: mean(lift), side: mean(side), dragSwing: (drags.max() ?? 0) - (drags.min() ?? 0), cells: cells,
            iterations: Int(rows.last?[0] ?? 0))
    }

    private func vector(_ v: SIMD3<Double>) -> String { "(\(v.x) \(v.y) \(v.z))" }

    func caseFiles() -> FoamCase {
        var files = FoamCase()
        let size = setup.high - setup.low
        let counts = (size / setup.cell).rounded(.up)
        // The bottom (vertices 0 3 2 1) is a wall when the tunnel has a floor, else it slips with the other sides.
        let sides = setup.floor
            ? "sides { type patch; faces ((0 1 5 4) (3 7 6 2) (4 5 6 7)); } floor { type wall; faces ((0 3 2 1)); }"
            : "sides { type patch; faces ((0 1 5 4) (3 7 6 2) (0 3 2 1) (4 5 6 7)); }"
        files.add("system/blockMeshDict", """
            scale 1;
            vertices
            (
                (\(setup.low.x) \(setup.low.y) \(setup.low.z)) (\(setup.high.x) \(setup.low.y) \(setup.low.z))
                (\(setup.high.x) \(setup.high.y) \(setup.low.z)) (\(setup.low.x) \(setup.high.y) \(setup.low.z))
                (\(setup.low.x) \(setup.low.y) \(setup.high.z)) (\(setup.high.x) \(setup.low.y) \(setup.high.z))
                (\(setup.high.x) \(setup.high.y) \(setup.high.z)) (\(setup.low.x) \(setup.high.y) \(setup.high.z))
            );
            blocks (hex (0 1 2 3 4 5 6 7) (\(Int(counts.x)) \(Int(counts.y)) \(Int(counts.z))) simpleGrading (1 1 1));
            boundary
            (
                inlet { type patch; faces ((0 4 7 3)); }
                outlet { type patch; faces ((1 2 6 5)); }
                \(sides)
            );
            """)
        files.add("system/surfaceFeatureExtractDict", """
            body.stl
            {
                extractionMethod extractFromSurface;
                extractFromSurfaceCoeffs { includedAngle 150; }
                writeObj no;
            }
            """)
        files.add("system/snappyHexMeshDict", """
            castellatedMesh true;
            snap true;
            addLayers \(setup.layers > 0 ? "true" : "false");
            geometry
            {
                body.stl { type triSurfaceMesh; name body; }
                near { type searchableBox; min \(vector(setup.near.low)); max \(vector(setup.near.high)); }
            }
            castellatedMeshControls
            {
                maxLocalCells 4000000;
                maxGlobalCells 12000000;
                minRefinementCells 10;
                maxLoadUnbalance 0.10;
                nCellsBetweenLevels 3;
                features ({ file "body.eMesh"; level \(setup.surfaceLevel); });
                refinementSurfaces { body { level (\(setup.surfaceLevel) \(setup.surfaceLevel)); patchInfo { type wall; } } }
                resolveFeatureAngle 30;
                refinementRegions { near { mode inside; levels ((1e15 \(setup.near.level))); } }
                locationInMesh \(vector(setup.air));
                allowFreeStandingZoneFaces true;
            }
            snapControls
            {
                nSmoothPatch 3;
                tolerance 2.0;
                nSolveIter 100;
                nRelaxIter 5;
                nFeatureSnapIter 10;
                implicitFeatureSnap false;
                explicitFeatureSnap true;
                multiRegionFeatureSnap false;
            }
            addLayersControls
            {
                relativeSizes true;
                layers { body { nSurfaceLayers \(setup.layers); } }
                expansionRatio 1.2;
                finalLayerThickness 0.5;
                minThickness 0.1;
                nGrow 0;
                featureAngle 60;
                slipFeatureAngle 30;
                nRelaxIter 3;
                nSmoothSurfaceNormals 1;
                nSmoothNormals 3;
                nSmoothThickness 10;
                maxFaceThicknessRatio 0.5;
                maxThicknessToMedialRatio 0.3;
                minMedialAxisAngle 90;
                nBufferCellsNoExtrude 0;
                nLayerIter 50;
            }
            meshQualityControls
            {
                maxNonOrtho 65;
                maxBoundarySkewness 20;
                maxInternalSkewness 4;
                maxConcave 80;
                minVol 1e-13;
                minTetQuality 1e-15;
                minArea -1;
                minTwist 0.02;
                minDeterminant 0.001;
                minFaceWeight 0.05;
                minVolRatio 0.01;
                minTriangleTwist -1;
                nSmoothScale 4;
                errorReduction 0.75;
            }
            mergeTolerance 1e-6;
            """)
        let turbulent: Bool
        if case .turbulent = setup.flow { turbulent = true } else { turbulent = false }
        files.add("system/controlDict", """
            application simpleFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime \(setup.iterations);
            deltaT 1;
            writeControl timeStep;
            writeInterval \(setup.iterations);
            writeFormat binary;
            writePrecision 8;
            runTimeModifiable false;
            functions
            {
                coefficients
                {
                    type forceCoeffs;
                    libs (forces);
                    patches (body);
                    rho rhoInf;
                    rhoInf 1;
                    CofR (0 0 0);
                    liftDir (0 0 1);
                    dragDir (1 0 0);
                    pitchAxis (0 1 0);
                    magUInf \(setup.speed);
                    lRef \(setup.length);
                    Aref \(setup.area);
                    writeControl timeStep;
                    writeInterval 1;
                }
            }
            """)
        files.add("system/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes { default cellLimited Gauss linear 1; grad(U) cellLimited Gauss linear 1; }
            divSchemes
            {
                default none;
                div(phi,U) bounded Gauss linearUpwind grad(U);
                div(phi,k) bounded Gauss upwind;
                div(phi,omega) bounded Gauss upwind;
                div((nuEff*dev2(T(grad(U))))) Gauss linear;
            }
            laplacianSchemes { default Gauss linear limited corrected 0.5; }
            interpolationSchemes { default linear; }
            snGradSchemes { default limited corrected 0.5; }
            wallDist { method meshWave; }
            """)
        files.add("system/fvSolution", """
            solvers
            {
                p { solver GAMG; smoother GaussSeidel; tolerance 1e-7; relTol 0.01; }
                "(U|k|omega)" { solver smoothSolver; smoother GaussSeidel; nSweeps 2; tolerance 1e-8; relTol 0.1; }
            }
            SIMPLE
            {
                nNonOrthogonalCorrectors 0;
                consistent yes;
                residualControl { p 1e-5; U 1e-6; "(k|omega)" 1e-6; }
            }
            relaxationFactors { equations { U 0.9; ".*" 0.9; } }
            """)
        files.add("system/decomposeParDict", """
            numberOfSubdomains \(setup.processes);
            method scotch;
            """)
        files.add("constant/transportProperties", """
            transportModel Newtonian;
            nu \(setup.viscosity);
            """)
        files.add("constant/turbulenceProperties", turbulent
            ? "simulationType RAS;\nRAS { RASModel kOmegaSST; turbulence on; printCoeffs on; }" : "simulationType laminar;")
        let inflow = vector(SIMD3(setup.speed, 0, 0))
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform \(inflow);
            boundaryField
            {
                inlet { type fixedValue; value uniform \(inflow); }
                outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform \(inflow); }
                sides { type slip; }
                "(body|floor)" { type noSlip; }
            }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField
            {
                inlet { type zeroGradient; }
                outlet { type fixedValue; value uniform 0; }
                sides { type slip; }
                "(body|floor)" { type zeroGradient; }
            }
            """)
        if case .turbulent(let intensity, let scale) = setup.flow {
            // k from the intensity, ω from k and the length scale (Cμ^¼ = 0.5477).
            let k = 1.5 * pow(intensity * setup.speed, 2), omega = k.squareRoot() / (0.5477 * scale)
            files.add("0/k", kind: "volScalarField", """
                dimensions [0 2 -2 0 0 0 0];
                internalField uniform \(k);
                boundaryField
                {
                    inlet { type fixedValue; value uniform \(k); }
                    outlet { type inletOutlet; inletValue uniform \(k); value uniform \(k); }
                    sides { type slip; }
                    "(body|floor)" { type kqRWallFunction; value uniform \(k); }
                }
                """)
            files.add("0/omega", kind: "volScalarField", """
                dimensions [0 0 -1 0 0 0 0];
                internalField uniform \(omega);
                boundaryField
                {
                    inlet { type fixedValue; value uniform \(omega); }
                    outlet { type inletOutlet; inletValue uniform \(omega); value uniform \(omega); }
                    sides { type slip; }
                    "(body|floor)" { type omegaWallFunction; value uniform \(omega); }
                }
                """)
            files.add("0/nut", kind: "volScalarField", """
                dimensions [0 2 -1 0 0 0 0];
                internalField uniform 0;
                boundaryField
                {
                    inlet { type calculated; value uniform 0; }
                    outlet { type calculated; value uniform 0; }
                    sides { type calculated; value uniform 0; }
                    "(body|floor)" { type nutUSpaldingWallFunction; value uniform 0; }
                }
                """)
        }
        files.addFile("constant/triSurface/body.stl", setup.surface)
        return files
    }
}
