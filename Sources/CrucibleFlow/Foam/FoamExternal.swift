import Foundation
import simd

/// Air past a solid given as an STL surface, steady and incompressible: OpenFOAM's snappyHexMesh cuts the solid out of a box of
/// cubes and refines them toward it, simpleFoam solves the mean flow, laminar or with Menter's k-ω SST, and forceCoeffs gives the
/// coefficients. Metres and seconds; the flow runs along +x, z is up.
public struct FoamExternal: Sendable {
    /// The tunnel's bottom: slipping as the other sides, a wall holding the air still, or a road running with it.
    public enum Floor: Sendable, Equatable {
        case none, fixed, moving
    }

    public enum Flow: Sendable, Equatable {
        case laminar
        /// Menter's k-ω SST with the inflow's turbulence: its intensity, and its eddy viscosity over the air's, ten or less for a
        /// quiet tunnel or the open air. A length scale of a tenth of the body had made it hundreds; on the Ahmed body at 35° the
        /// drag hardly cared (0.43 at ten against 0.42).
        case turbulent(intensity: Double, viscosityRatio: Double)
    }

    /// The tunnel round the solid and how finely it is cut.
    public struct Setup: Sendable {
        /// ASCII STL, m.
        public var surface: String
        public var speed: Double
        /// m²/s.
        public var viscosity: Double
        public var flow: Flow
        /// The tunnel; a point inside it and outside the solid is where the air is; its bottom.
        public var floor: Floor
        public var low: SIMD3<Double>
        public var high: SIMD3<Double>
        public var air: SIMD3<Double>
        /// m: the background cubes' side.
        public var cell: Double
        /// Refinement on the surface (each level halves the cube), and in the box round the solid and its wake.
        public var surfaceLevel: Int
        public var near: (low: SIMD3<Double>, high: SIMD3<Double>, level: Int)
        /// A box of the wake cut finer still, for a body whose drag is its wake's.
        public var wake: (low: SIMD3<Double>, high: SIMD3<Double>, level: Int)?
        /// A wind that grows with the height over a fixed floor rough by its roughness length, the tunnel's speed at its height;
        /// nil for the same stream at every height. It is solved with turbulence, by OpenFOAM's atmospheric conditions.
        public var wind: WindProfile?
        /// m/s of a moving floor; nil for the stream's own.
        public var roadVelocity: SIMD3<Double>?
        /// Fans that stand in the air and blow; and the air's density, kg/m³, which their pressures need: the flow itself is
        /// solved per unit of density.
        public var fans: [Fan] = []
        public var density = 1.2
        /// Cells grown out of the surface, 0 for none.
        public var layers: Int
        /// m² and m that the coefficients are taken on.
        public var area: Double
        public var length: Double
        public var iterations: Int
        /// Processes for the solver.
        public var processes: Int

        public init(
            surface: String, speed: Double, viscosity: Double, flow: Flow, floor: Floor = .none, low: SIMD3<Double>, high: SIMD3<Double>, air: SIMD3<Double>, cell: Double,
            surfaceLevel: Int, near: (low: SIMD3<Double>, high: SIMD3<Double>, level: Int), layers: Int, area: Double, length: Double, iterations: Int,
            processes: Int
        ) {
            (self.surface, self.speed, self.viscosity, self.flow, self.floor) = (surface, speed, viscosity, flow, floor)
            (self.low, self.high, self.air, self.cell) = (low, high, air, cell)
            (self.surfaceLevel, self.near, self.layers, self.area, self.length, self.iterations, self.processes) = (surfaceLevel, near, layers, area, length, iterations, processes)
        }
    }

    /// What the run came to: the coefficients averaged over its last tenth of iterations, how far they still moved there, the
    /// cells, the iterations run and the residuals the solver ended with.
    public struct Result: Sendable, Equatable {
        public var drag: Double
        public var lift: Double
        public var side: Double
        /// The largest swing of the drag coefficient over the last tenth, a measure of how settled it is.
        public var dragSwing: Double
        public var cells: Int
        public var iterations: Int
        /// The last initial residuals of the pressure and of the velocity (its largest component).
        public var residualP: Double
        public var residualU: Double
        /// What each fan settled at, by its name.
        public var fans: [String: FanResult] = [:]
    }

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    /// Meshes and solves the case in `directory`; `progress` hears 0 to 0.3 while it is meshed and on to 1 with the solver's
    /// iterations, read off its log.
    public func solve(
        engine: FoamEngine, in directory: URL, timeout: TimeInterval, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("surfaceFeatureExtract", in: directory, timeout: 300)
        progress(0.05)
        _ = try await engine.run("snappyHexMesh", ["-overwrite"], in: directory, timeout: timeout)
        let sources = try await placeFans(engine: engine, in: directory, density: setup.density)
        let check = try await engine.run("checkMesh", in: directory, timeout: 300)
        progress(0.3)
        let log = directory.appendingPathComponent(setup.processes > 1 ? "log.mpirun" : "log.simpleFoam"), iterations = Double(setup.iterations)
        let watching = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if let done = Self.lastIteration(in: log) { progress(0.3 + 0.7 * min(Double(done) / iterations, 1)) }
            }
        }
        defer { watching.cancel() }
        let said = try await engine.run(solver: "simpleFoam", processes: setup.processes, in: directory, timeout: timeout)
        // The solver may have settled before its last iteration; the watch ends first, so that nothing smaller comes after.
        watching.cancel()
        await watching.value
        progress(1)
        // Air with no solid in it, as round a fan alone, has no forces to tell: noughts stand for the coefficients.
        let table = setup.surface.isEmpty
            ? "# Time Cd Cs Cl\n0 0 0 0\n" : try String(contentsOf: directory.appendingPathComponent("postProcessing/coefficients/0/coefficient.dat"), encoding: .utf8)
        var result = try Self.result(coefficients: table, check: check, log: said)
        result.fans = try Self.fanResults(sources, in: directory, processes: setup.processes)
        return result
    }

    /// The last iteration a solver's log has begun, from its last few kilobytes.
    static func lastIteration(in log: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > 8192 ? end - 8192 : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").last { $0.hasPrefix("Time = ") }.flatMap { Int($0.dropFirst(7)) }
    }

    /// The last initial residual of the pressure, `p` or as `pressure` names it, and the largest of the velocity's components' last
    /// ones, from a solver's log.
    static func residuals(_ log: String, pressure: String = "p") -> (pressure: Double, velocity: Double) {
        var last: [String: Double] = [:]
        for line in log.split(separator: "\n") {
            guard let solving = line.range(of: "Solving for "), let initial = line.range(of: "Initial residual = ") else { continue }
            let field = line[solving.upperBound...].prefix { $0 != "," }
            if let value = Double(line[initial.upperBound...].prefix { $0 != "," }) { last[String(field)] = value }
        }
        return (last[pressure] ?? .nan, ["Ux", "Uy", "Uz"].compactMap { last[$0] }.max() ?? .nan)
    }

    /// The coefficients' table, checkMesh's log and the solver's read into a result, the pressure's residual by its name.
    static func result(coefficients table: String, check: String, log: String, pressure: String = "p") throws -> Result {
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
        let residuals = Self.residuals(log, pressure: pressure)
        return Result(
            drag: mean(drag), lift: mean(lift), side: mean(side), dragSwing: (drags.max() ?? 0) - (drags.min() ?? 0), cells: cells,
            iterations: Int(rows.last?[0] ?? 0), residualP: residuals.pressure, residualU: residuals.velocity)
    }

    private func vector(_ v: SIMD3<Double>) -> String { "(\(v.x) \(v.y) \(v.z))" }

    func caseFiles() -> FoamCase {
        var files = meshFiles()
        let turbulent: Bool
        if case .turbulent = setup.flow { turbulent = true } else { turbulent = false }
        // The forces on the solid; air with no solid in it, as round a fan alone, has none to tell.
        let forces = setup.surface.isEmpty ? "" : """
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
            """
        files.add("system/controlDict", """
            application simpleFoam;
            \(setup.wind == nil ? "" : "libs (atmosphericModels);")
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
            \(forces)
            }
            """)
        // A gradient limited in full, with k and ω carried upwind, smears a shear layer: off the Ahmed body's 35° slant it
        // reattached, Cd 0.42 against 0.26 measured. Half the limiter, k and ω to second order and relaxation 0.7 keep it apart.
        files.add("system/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes { default cellLimited Gauss linear 1; grad(U) cellLimited Gauss linear 0.5; }
            divSchemes
            {
                default none;
                div(phi,U) bounded Gauss linearUpwind grad(U);
                div(phi,k) bounded Gauss limitedLinear 1;
                div(phi,omega) bounded Gauss limitedLinear 1;
                div((nuEff*dev2(T(grad(U))))) Gauss linear;
            }
            laplacianSchemes { default Gauss linear limited corrected 0.5; }
            interpolationSchemes { default linear; }
            snGradSchemes { default limited corrected 0.5; }
            wallDist { method meshWave; }
            """)
        // A settled flow ends the run before its last iteration; not with fans, whose sources tell their flow only with the last.
        let settled = setup.fans.isEmpty ? "residualControl { p 1e-5; U 1e-6; \"(k|omega)\" 1e-6; }" : ""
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
                \(settled)
            }
            relaxationFactors { equations { U 0.7; ".*" 0.7; } }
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
        let floor = switch setup.floor {
        case .none: ""
        case .fixed: "floor { type noSlip; }"
        case .moving: "floor { type fixedValue; value uniform \(vector(setup.roadVelocity ?? SIMD3(setup.speed, 0, 0))); }"
        }
        // The wind's profile as OpenFOAM's atmosphere has it: the same entries for the velocity, k and ω.
        let profile = setup.wind.map {
            "flowDir (1 0 0); zDir (0 0 1); Uref \($0.speed); Zref \($0.height); z0 uniform \($0.roughness); d uniform 0; kappa \(WindProfile.kappa); Cmu \(WindProfile.cMu);"
        }
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform \(inflow);
            boundaryField
            {
                inlet { \(profile.map { "type atmBoundaryLayerInletVelocity; \($0) value uniform (0 0 0);" } ?? "type fixedValue; value uniform \(inflow);") }
                outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform \(inflow); }
                sides { type slip; }
                body { type noSlip; }
                \(floor)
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
        if case .turbulent(let intensity, let ratio) = setup.flow {
            // k from the intensity, ω so that the eddy viscosity k / ω is `ratio` times the air's; under a wind with a profile, the
            // wind's own k, and its ω at the height its speed is given at.
            let k = setup.wind?.energy ?? 1.5 * pow(intensity * setup.speed, 2)
            let omega = setup.wind.map { $0.dissipation(at: $0.height) / (WindProfile.cMu * $0.energy) } ?? k / (ratio * setup.viscosity)
            files.add("0/k", kind: "volScalarField", """
                dimensions [0 2 -2 0 0 0 0];
                internalField uniform \(k);
                boundaryField
                {
                    inlet { \(profile.map { "type atmBoundaryLayerInletK; \($0) value uniform 0;" } ?? "type fixedValue; value uniform \(k);") }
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
                    inlet { \(profile.map { "type atmBoundaryLayerInletOmega; \($0) value uniform 0;" } ?? "type fixedValue; value uniform \(omega);") }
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
                    \(setup.wind.map { "floor { type atmNutkWallFunction; kappa \(WindProfile.kappa); Cmu \(WindProfile.cMu); z0 uniform \($0.roughness); value uniform 0; }" } ?? "")
                    "(body|floor)" { type nutUSpaldingWallFunction; value uniform 0; }
                }
                """)
        }
        return files
    }

    /// The mesh's files: the box of cubes, the surface's feature edges and snappyHexMesh's cutting and refining, with the surface
    /// when there is one. Each of `zones` is a surface of its own, `constant/triSurface/<zone>.stl` written by the caller, cut as
    /// finely as the surface, whose inside is kept as a cell zone of that name for splitMeshRegions to make a region of.
    func meshFiles(zones: [String] = [], zoneLayers: String = "") -> FoamCase {
        var files = FoamCase()
        let bodyLayers = setup.surface.isEmpty || setup.layers == 0 ? "" : "body { nSurfaceLayers \(setup.layers); }"
        let surfaces = (setup.surface.isEmpty ? [] : ["body"]) + zones, level = setup.surfaceLevel
        let size = setup.high - setup.low
        let counts = (size / setup.cell).rounded(.up)
        // The bottom (vertices 0 3 2 1) is a wall when the tunnel has a floor, else it slips with the other sides.
        let sides = setup.floor != .none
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
        files.add("system/surfaceFeatureExtractDict", surfaces.map { surface in
            "\(surface).stl { extractionMethod extractFromSurface; extractFromSurfaceCoeffs { includedAngle 150; } writeObj no; }"
        }.joined(separator: "\n"))
        files.add("system/snappyHexMeshDict", """
            castellatedMesh true;
            snap true;
            addLayers \(bodyLayers.isEmpty && zoneLayers.isEmpty ? "false" : "true");
            geometry
            {
                \(surfaces.map { "\($0).stl { type triSurfaceMesh; name \($0); }" }.joined(separator: " "))
                near { type searchableBox; min \(vector(setup.near.low)); max \(vector(setup.near.high)); }
                \(setup.wake.map { "wake { type searchableBox; min \(vector($0.low)); max \(vector($0.high)); }" } ?? "")
                \(fanGeometry)
            }
            castellatedMeshControls
            {
                maxLocalCells 4000000;
                maxGlobalCells 12000000;
                minRefinementCells 10;
                maxLoadUnbalance 0.10;
                nCellsBetweenLevels 3;
                features (\(surfaces.map { "{ file \"\($0).eMesh\"; level \(level); }" }.joined(separator: " ")));
                refinementSurfaces
                {
                    \(setup.surface.isEmpty ? "" : "body { level (\(level) \(level)); patchInfo { type wall; } }")
                    \(zones.map { "\($0) { level (\(level) \(level)); faceZone \($0); cellZone \($0); cellZoneInside inside; }" }.joined(separator: " "))
                }
                resolveFeatureAngle 30;
                refinementRegions { near { mode inside; levels ((1e15 \(setup.near.level))); }\(setup.wake.map { " wake { mode inside; levels ((1e15 \($0.level))); }" } ?? "")\(setup.fans.isEmpty ? "" : " " + fanRefinement) }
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
                layers { \(bodyLayers) \(zoneLayers) }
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
                minVol \(zoneLayers.isEmpty ? "1e-13" : "1e-20");
                minTetQuality \(zoneLayers.isEmpty ? "1e-15" : "-1e30");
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
        if !setup.surface.isEmpty { files.addFile("constant/triSurface/body.stl", setup.surface) }
        return files
    }
}
