import Foundation

/// A symmetric NACA four-digit section with a chord of 1 m in steady air at an angle of attack: a C-grid round it out to 500
/// chords (`FoamCGrid`; NASA's validation grids reach as far, so the far boundary hardly bends the flow), simpleFoam with
/// Menter's k-ω SST and the wall's first cell inside the viscous sublayer, forceCoeffs for lift and drag. The section and the free
/// stream are NASA's validation case 2DN00 (Turbulence Modeling Resource): the four-digit thickness run to where it closes,
/// x 1.00893, and scaled back to a chord of 1, so its trailing edge is sharp; turbulence of intensity 0.052 % and eddy viscosity
/// 0.009 of the air's.
public struct FoamAirfoil: Sendable {
    public struct Setup: Sendable {
        /// The section's thickness over its chord: 0.12 for the NACA 0012.
        public var thickness: Double
        /// Degrees.
        public var angle: Double
        public var reynolds: Double
        /// Cells along each side of the section, along the wake and out from the wall.
        public var surface: Int
        public var wake: Int
        public var normal: Int
        /// Chords: the first cell's height on the wall.
        public var wall: Double
        public var iterations: Int
        public var processes: Int

        public init(
            thickness: Double, angle: Double, reynolds: Double, surface: Int, wake: Int, normal: Int, wall: Double, iterations: Int, processes: Int
        ) {
            (self.thickness, self.angle, self.reynolds) = (thickness, angle, reynolds)
            (self.surface, self.wake, self.normal, self.wall, self.iterations, self.processes) = (surface, wake, normal, wall, iterations, processes)
        }
    }

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> FoamExternal.Result {
        try caseFiles().write(to: directory)
        let check = try await engine.run("checkMesh", in: directory, timeout: 300)
        let log = try await engine.run(solver: "simpleFoam", processes: setup.processes, in: directory, timeout: timeout)
        let table = try String(contentsOf: directory.appendingPathComponent("postProcessing/coefficients/0/coefficient.dat"), encoding: .utf8)
        return try FoamExternal.result(coefficients: table, check: check, log: log)
    }

    /// The section's half thickness at `x` along its chord of 1.
    static func halfThickness(at x: Double, thickness: Double) -> Double {
        let u = closure * x
        return 5 * thickness / closure * (0.2969 * u.squareRoot() - 0.1260 * u - 0.3516 * u * u + 0.2843 * u * u * u - 0.1015 * u * u * u * u)
    }

    /// The section from the lower trailing edge round the leading edge to the upper one, `cells` along each side, as close at both
    /// edges as a cosine spacing of the length round it puts them; and the wall's outward normal at each point, degrees.
    static func section(thickness: Double, cells: Int) -> (points: [SIMD2<Double>], normals: [Double]) {
        let samples = (0...40_000).map { (1 - cos(Double.pi * Double($0) / 40_000)) / 2 }
        var lengths = [0.0]
        for (a, b) in zip(samples, samples.dropFirst()) {
            lengths.append(lengths[lengths.count - 1] + hypot(b - a, halfThickness(at: b, thickness: thickness) - halfThickness(at: a, thickness: thickness)))
        }
        let total = lengths[lengths.count - 1]
        var sample = 0
        let xs = (0...cells).map { k -> Double in
            let wanted = total * (1 - cos(Double.pi * Double(k) / Double(cells))) / 2
            while sample < samples.count - 2 && lengths[sample + 1] < wanted { sample += 1 }
            let share = (wanted - lengths[sample]) / (lengths[sample + 1] - lengths[sample])
            return samples[sample] + share * (samples[sample + 1] - samples[sample])
        }
        let upper = xs.enumerated().map { k, x in SIMD2(x, k == cells ? 0 : halfThickness(at: x, thickness: thickness)) }
        // The outward normal of the upper side points along (−y′, 1); at the leading edge straight ahead.
        let angles = xs.map { x -> Double in
            guard x > 0 else { return 180 }
            let u = closure * x
            let slope = 5 * thickness * (0.2969 / (2 * u.squareRoot()) - 0.1260 - 2 * 0.3516 * u + 3 * 0.2843 * u * u - 4 * 0.1015 * u * u * u)
            return atan2(1, -slope) * 180 / .pi
        }
        let points = upper.reversed().map { SIMD2($0.x, -$0.y) } + upper.dropFirst()
        return (points, angles.reversed().map { 360 - $0 } + angles.dropFirst())
    }

    /// x where the four-digit thickness closes; NASA's chord is scaled down by it.
    static let closure = 1.008930411365

    func caseFiles() -> FoamCase {
        let s = setup, section = Self.section(thickness: s.thickness, cells: s.surface)
        var files = FoamCase()
        let grid = FoamCGrid(surface: section.points, normals: section.normals, wake: s.wake, normal: s.normal, wall: s.wall, far: 500)
        for file in grid.polyMesh() { files.add(file.path, kind: file.kind, file.body) }
        let radians = s.angle * .pi / 180, (c, n) = (cos(radians), sin(radians))
        let stream = "(\(c) \(n) 0)"
        files.add("system/controlDict", """
            application simpleFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime \(s.iterations);
            deltaT 1;
            writeControl timeStep;
            writeInterval \(s.iterations);
            writeFormat binary;
            writePrecision 8;
            runTimeModifiable false;
            functions
            {
                coefficients
                {
                    type forceCoeffs;
                    libs (forces);
                    patches (airfoil);
                    rho rhoInf;
                    rhoInf 1;
                    CofR (0.25 0 0);
                    liftDir (\(-n) \(c) 0);
                    dragDir \(stream);
                    pitchAxis (0 0 1);
                    magUInf 1;
                    lRef 1;
                    Aref 1;
                    writeControl timeStep;
                    writeInterval 1;
                }
            }
            """)
        files.add("system/fvSchemes", """
            ddtSchemes { default steadyState; }
            gradSchemes
            {
                default Gauss linear;
                grad(U) cellLimited Gauss linear 1;
                grad(k) cellLimited Gauss linear 1;
                grad(omega) cellLimited Gauss linear 1;
            }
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
        files.add("system/fvSolution", """
            solvers
            {
                p { solver GAMG; smoother GaussSeidel; tolerance 1e-8; relTol 0.01; }
                "(U|k|omega)" { solver smoothSolver; smoother GaussSeidel; nSweeps 2; tolerance 1e-10; relTol 0.1; }
            }
            SIMPLE
            {
                nNonOrthogonalCorrectors 0;
                consistent yes;
                residualControl { p 1e-6; U 1e-7; "(k|omega)" 1e-7; }
            }
            relaxationFactors { equations { U 0.9; ".*" 0.7; } }
            """)
        files.add("system/decomposeParDict", "numberOfSubdomains \(s.processes);\nmethod scotch;")
        let viscosity = 1 / s.reynolds
        files.add("constant/transportProperties", "transportModel Newtonian;\nnu \(viscosity);")
        files.add("constant/turbulenceProperties", "simulationType RAS;\nRAS { RASModel kOmegaSST; turbulence on; printCoeffs on; }")
        // NASA's free stream: k from the intensity at 1 m/s, ω from k and the eddy viscosity.
        let k = 1.5 * 0.00052 * 0.00052, omega = k / (0.009 * viscosity)
        let fields: [(name: String, kind: String, dimensions: String, inside: String, far: String, wall: String)] = [
            ("U", "volVectorField", "[0 1 -1 0 0 0 0]", stream, "freestreamVelocity; freestreamValue uniform \(stream); value uniform \(stream);", "noSlip;"),
            ("p", "volScalarField", "[0 2 -2 0 0 0 0]", "0", "freestreamPressure; freestreamValue uniform 0; value uniform 0;", "zeroGradient;"),
            ("k", "volScalarField", "[0 2 -2 0 0 0 0]", "\(k)", "inletOutlet; inletValue uniform \(k); value uniform \(k);", "fixedValue; value uniform 0;"),
            ("omega", "volScalarField", "[0 0 -1 0 0 0 0]", "\(omega)", "inletOutlet; inletValue uniform \(omega); value uniform \(omega);",
             "omegaWallFunction; value uniform \(omega);"),
            ("nut", "volScalarField", "[0 2 -1 0 0 0 0]", "0", "calculated; value uniform 0;", "nutLowReWallFunction; value uniform 0;"),
        ]
        for field in fields {
            files.add("0/\(field.name)", kind: field.kind, """
                dimensions \(field.dimensions);
                internalField uniform \(field.inside);
                boundaryField
                {
                    farfield { type \(field.far) }
                    airfoil { type \(field.wall) }
                    frontAndBack { type empty; }
                }
                """)
        }
        return files
    }
}
