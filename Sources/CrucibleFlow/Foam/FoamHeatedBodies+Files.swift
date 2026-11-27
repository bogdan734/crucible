import Foundation

extension FoamHeatedBodies {
    /// The mesh's files with each heated body's surface a zone of its own, the regions' materials, schemes and solvers, and the
    /// tables the run writes: the coefficients on every wall, and for each body the heat through its surface, its surface's mean
    /// temperature and its hottest. The fields wait for the regions (`regionFiles`).
    func caseFiles() -> FoamCase {
        var files = FoamExternal(setup).meshFiles(zones: bodies.map(\.name), zoneLayers: zoneLayers)
        for body in bodies { files.addFile("constant/triSurface/\(body.name).stl", body.surface) }
        let names = bodies.map(\.name).joined(separator: " ")
        files.add("constant/regionProperties", "regions ( fluid (domain0) solid (\(names)) );")
        files.add("constant/g", kind: "uniformDimensionedVectorField", "dimensions [0 1 -2 0 0 0 0];\nvalue (0 0 0);")
        files.add("constant/domain0/thermophysicalProperties", """
            thermoType { type heRhoThermo; mixture pureMixture; transport const; thermo hConst; equationOfState rhoConst; specie specie; energy sensibleEnthalpy; }
            mixture
            {
                specie { molWeight 28.96; }
                thermodynamics { Cp \(air.heatCapacity); Hf 0; }
                transport { mu \(setup.viscosity * air.density); Pr \(air.prandtl); }
                equationOfState { rho \(air.density); }
            }
            """)
        files.add("constant/domain0/turbulenceProperties", turbulent
            ? "simulationType RAS;\nRAS { RASModel kOmegaSST; turbulence on; printCoeffs on; }" : "simulationType laminar;")
        files.add("constant/domain0/radiationProperties", "radiation off;\nradiationModel none;")
        files.add("system/fvSchemes", Self.plainSchemes)
        files.add("system/fvSolution", "solvers {}")
        files.add("system/decomposeParDict", "numberOfSubdomains \(setup.processes);\nmethod scotch;")
        files.add("system/domain0/decomposeParDict", "numberOfSubdomains \(setup.processes);\nmethod scotch;")
        // The first iterations from air at full speed everywhere, the thin cells at the wall included, can throw the temperature far
        // below zero and stop the solver ("Negative initial temperature"): it is held within half and ten times the far air's until
        // the flow settles, and at the end nothing is near the limits.
        files.add("system/domain0/fvOptions", "limitT { type limitTemperature; active yes; selectionMode all; min \(air.temperature / 2); max \(air.temperature * 10); }")
        files.add("system/domain0/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes { default cellLimited Gauss linear 1; grad(U) cellLimited Gauss linear 0.5; }
            divSchemes
            {
                default none;
                div(phi,U) bounded Gauss linearUpwind grad(U);
                div(phi,h) bounded Gauss linearUpwind grad(h);
                div(phi,K) bounded Gauss linear;
                div(phi,k) bounded Gauss limitedLinear 1;
                div(phi,omega) bounded Gauss limitedLinear 1;
                div(((rho*nuEff)*dev2(T(grad(U))))) Gauss linear;
            }
            laplacianSchemes { default Gauss linear limited corrected 0.5; }
            interpolationSchemes { default linear; }
            snGradSchemes { default limited corrected 0.5; }
            wallDist { method meshWave; }
            """)
        files.add("system/domain0/fvSolution", """
            solvers
            {
                p_rgh { solver GAMG; smoother GaussSeidel; tolerance 1e-8; relTol 0.01; maxIter 100; }
                "(U|h|k|omega)" { solver PBiCGStab; preconditioner DILU; tolerance 1e-10; relTol 0.1; }
            }
            SIMPLE { momentumPredictor yes; nNonOrthogonalCorrectors 1; pRefCell 0; pRefValue 100000; }
            relaxationFactors { fields { rho 1; p_rgh 0.7; } equations { U 0.5; h 0.9; "(k|omega)" 0.7; } }
            """)
        for body in bodies {
            files.add("constant/\(body.name)/thermophysicalProperties", """
                thermoType { type heSolidThermo; mixture pureMixture; transport constIso; thermo hConst; equationOfState rhoConst; specie specie; energy sensibleEnthalpy; }
                mixture { specie { molWeight 50; } transport { kappa \(body.conductivity); } thermodynamics { Hf 0; Cp 900; } equationOfState { rho 2700; } }
                """)
            files.add("constant/\(body.name)/radiationProperties", "radiation off;\nradiationModel none;")
            files.add("system/\(body.name)/fvOptions", """
                heat { type scalarSemiImplicitSource; active true; selectionMode all; volumeMode absolute; sources { h (\(body.power) 0); } }
                """)
            files.add("system/\(body.name)/fvSchemes", Self.plainSchemes.replacingOccurrences(
                of: "laplacianSchemes { default Gauss linear corrected; }", with: "laplacianSchemes { default none; laplacian(alpha,h) Gauss linear limited corrected 0.5; }"))
            files.add("system/\(body.name)/fvSolution", """
                solvers { h { solver PCG; preconditioner DIC; tolerance 1e-10; relTol 0.01; } }
                SIMPLE { nNonOrthogonalCorrectors 1; }
                relaxationFactors { equations { h 1; } }
                """)
            files.add("system/\(body.name)/decomposeParDict", "numberOfSubdomains \(setup.processes);\nmethod scotch;")
        }
        let walls = (setup.surface.isEmpty ? [] : ["body"]) + bodies.map { "domain0_to_\($0.name)" }
        let tables = bodies.map { body in """
                heat\(body.name) { type wallHeatFlux; libs (fieldFunctionObjects); region domain0; patches (domain0_to_\(body.name)); writeControl writeTime; writeFields false; }
                surface\(body.name) { type surfaceFieldValue; libs (fieldFunctionObjects); region \(body.name); regionType patch; name \(body.name)_to_domain0; fields (T); operation areaAverage; writeControl writeTime; writeFields false; }
                hottest\(body.name) { type volFieldValue; libs (fieldFunctionObjects); region \(body.name); fields (T); operation max; writeControl writeTime; writeFields false; }
            """ }.joined(separator: "\n")
        files.add("system/controlDict", """
            application chtMultiRegionSimpleFoam;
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
                    region domain0;
                    patches (\(walls.joined(separator: " ")));
                    rho rho;
                    rhoInf \(air.density);
                    pRef 100000;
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
            \(tables)
            }
            """)
        return files
    }

    /// The regions' fields once splitMeshRegions has made them: in the air the inflow, the slipping sides, the floor and the plain
    /// walls as `FoamExternal` has them, the plain walls passing no heat; each heated body joined to the air at its surface.
    func regionFiles() -> FoamCase {
        var files = FoamCase()
        let inflow = "(\(setup.speed) 0 0)", temperature = "\(air.temperature)"
        let floor = switch setup.floor {
        case .none: ""
        case .fixed: "floor { type noSlip; }"
        case .moving: "floor { type fixedValue; value uniform \(setup.roadVelocity.map { "(\($0.x) \($0.y) \($0.z))" } ?? inflow); }"
        }
        let joint = "type compressible::turbulentTemperatureCoupledBaffleMixed; Tnbr T; kappaMethod %@; value uniform \(temperature);"
        files.add("0/domain0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform \(inflow);
            boundaryField
            {
                inlet { type fixedValue; value uniform \(inflow); }
                outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform \(inflow); }
                sides { type slip; }
                "(body|domain0_to_.*)" { type noSlip; }
                \(floor)
            }
            """)
        files.add("0/domain0/T", kind: "volScalarField", """
            dimensions [0 0 0 1 0 0 0];
            internalField uniform \(temperature);
            boundaryField
            {
                inlet { type fixedValue; value uniform \(temperature); }
                outlet { type inletOutlet; inletValue uniform \(temperature); value uniform \(temperature); }
                sides { type slip; }
                "(body|floor)" { type zeroGradient; }
                "domain0_to_.*" { \(String(format: joint, "fluidThermo")) }
            }
            """)
        files.add("0/domain0/p", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            internalField uniform 100000;
            boundaryField { ".*" { type calculated; value uniform 100000; } }
            """)
        files.add("0/domain0/p_rgh", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            internalField uniform 100000;
            boundaryField
            {
                inlet { type zeroGradient; }
                outlet { type fixedValue; value uniform 100000; }
                sides { type slip; }
                "(body|floor|domain0_to_.*)" { type fixedFluxPressure; value uniform 100000; }
            }
            """)
        if case .turbulent(let intensity, let ratio) = setup.flow {
            // k from the intensity, ω so that the eddy viscosity k / ω is `ratio` times the air's, as `FoamExternal` has them.
            let k = 1.5 * pow(intensity * setup.speed, 2), omega = k / (ratio * setup.viscosity)
            for (name, dimensions, value, wall) in [("k", "[0 2 -2 0 0 0 0]", k, "kqRWallFunction"), ("omega", "[0 0 -1 0 0 0 0]", omega, "omegaWallFunction")] {
                files.add("0/domain0/\(name)", kind: "volScalarField", """
                    dimensions \(dimensions);
                    internalField uniform \(value);
                    boundaryField
                    {
                        inlet { type fixedValue; value uniform \(value); }
                        outlet { type inletOutlet; inletValue uniform \(value); value uniform \(value); }
                        sides { type slip; }
                        "(body|floor|domain0_to_.*)" { type \(wall); value uniform \(value); }
                    }
                    """)
            }
            for (name, dimensions, wall) in [("nut", "[0 2 -1 0 0 0 0]", "nutUSpaldingWallFunction"), ("alphat", "[1 -1 -1 0 0 0 0]", "compressible::alphatJayatillekeWallFunction; Prt 0.85")] {
                files.add("0/domain0/\(name)", kind: "volScalarField", """
                    dimensions \(dimensions);
                    internalField uniform 0;
                    boundaryField
                    {
                        "(inlet|outlet|sides)" { type calculated; value uniform 0; }
                        "(body|floor|domain0_to_.*)" { type \(wall); value uniform 0; }
                    }
                    """)
            }
        }
        for body in bodies {
            files.add("0/\(body.name)/T", kind: "volScalarField", """
                dimensions [0 0 0 1 0 0 0];
                internalField uniform \(temperature);
                boundaryField { \(body.name)_to_domain0 { \(String(format: joint, "solidThermo")) } }
                """)
            files.add("0/\(body.name)/p", kind: "volScalarField", """
                dimensions [1 -1 -2 0 0 0 0];
                internalField uniform 100000;
                boundaryField { ".*" { type calculated; value uniform 100000; } }
                """)
        }
        return files
    }

    private var turbulent: Bool {
        if case .turbulent = setup.flow { return true }
        return false
    }

    /// Schemes for the meshing and the splitting, which read them but solve nothing.
    private static let plainSchemes = """
        ddtSchemes { default steadyState; }
        gradSchemes { default Gauss linear; }
        divSchemes { default none; }
        laplacianSchemes { default Gauss linear corrected; }
        interpolationSchemes { default linear; }
        snGradSchemes { default corrected; }
        """
}
