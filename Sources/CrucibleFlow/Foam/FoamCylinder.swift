import Foundation

/// A cylinder across a slow stream, on OpenFOAM's pimpleFoam, told two ways that must agree: the cylinder still and the fluid
/// streaming past it, or the fluid still and the cylinder moving through it, the whole mesh going with it. Two-dimensional: a ring
/// of cells round the cylinder, growing outward to 40 radii. Both start at once, from rest, and are followed for the same time.
public struct FoamCylinder: Sendable, Equatable {
    public enum Frame: Sendable, Equatable {
        /// The fluid streams along +x past the cylinder; or the cylinder moves along −x through still fluid.
        case stream, moving
    }

    public struct Setup: Sendable, Equatable {
        /// m, m/s and m²/s.
        public var radius: Double
        public var speed: Double
        public var viscosity: Double
        public var frame: Frame
        /// Cells round each quarter of the cylinder, and from it outward.
        public var around: Int
        public var outward: Int
        /// s the flow is followed.
        public var duration: Double

        public init(radius: Double, speed: Double, viscosity: Double, frame: Frame, around: Int = 40, outward: Int = 80, duration: Double) {
            (self.radius, self.speed, self.viscosity, self.frame) = (radius, speed, viscosity, frame)
            (self.around, self.outward, self.duration) = (around, outward, duration)
        }
    }

    /// How many radii out the fluid is followed, and how many times each cell outward is longer than the one inside it.
    static let reach = 40.0, growth = 1.06

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    /// The drag coefficient at the end: the force along the stream on a metre of the cylinder over ½ρU² and its diameter.
    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Double {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("pimpleFoam", in: directory, timeout: timeout)
        let table = try String(contentsOf: directory.appendingPathComponent("postProcessing/forces/0/force.dat"), encoding: .utf8)
        return try Self.drag(forces: table) / (0.5 * setup.speed * setup.speed * 2 * setup.radius)
    }

    /// The force along x in the last row of the forces' table: the time, then the total force's three parts.
    static func drag(forces table: String) throws -> Double {
        guard let last = table.split(separator: "\n").last(where: { !$0.hasPrefix("#") && !$0.allSatisfy(\.isWhitespace) }) else {
            throw FoamEngine.Failure("the forces' table has no rows")
        }
        let numbers = last.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard numbers.count >= 4 else { throw FoamEngine.Failure("the forces' table's last row has no force") }
        return numbers[1]
    }

    /// The case: four blocks, a quarter of the ring each, their corners on the diagonals. Where the fluid comes in at the far side it
    /// has the far fluid's velocity, where it leaves it has the far pressure; seen from a moving mesh the solver judges that by the
    /// flow through the faces as they move.
    func caseFiles() -> FoamCase {
        var files = FoamCase()
        let (radius, far) = (setup.radius, Self.reach * setup.radius), moving = setup.frame == .moving
        func point(_ distance: Double, _ quarter: Int, _ z: Int) -> String {
            let angle = Double.pi / 4 + Double(quarter) * Double.pi / 2
            return String(format: "(%.12g %.12g %d)", distance * cos(angle), distance * sin(angle), z)
        }
        // Eight points to a ring: its four corners, each at the bottom and at the top of the slice.
        func vertex(_ ring: Int, _ quarter: Int, _ top: Int) -> Int { ring * 8 + (quarter % 4) * 2 + top }
        let vertices = [radius, far].flatMap { distance in (0..<4).flatMap { quarter in [point(distance, quarter, 0), point(distance, quarter, 1)] } }
        var (blocks, arcs, body, outer, sides) = ([String](), [String](), [String](), [String](), [String]())
        for quarter in 0..<4 {
            let (a, b) = (quarter, quarter + 1), v = vertex
            blocks.append(
                "hex (\(v(0, a, 0)) \(v(1, a, 0)) \(v(1, b, 0)) \(v(0, b, 0)) \(v(0, a, 1)) \(v(1, a, 1)) \(v(1, b, 1)) \(v(0, b, 1))) (\(setup.outward) \(setup.around) 1) simpleGrading (\(String(format: "%.10g", pow(Self.growth, Double(setup.outward - 1)))) 1 1)")
            let middle = Double.pi / 2 * Double(quarter + 1)
            for (ring, distance) in [(0, radius), (1, far)] {
                for z in 0...1 { arcs.append(String(format: "arc %d %d (%.12g %.12g %d)", v(ring, a, z), v(ring, b, z), distance * cos(middle), distance * sin(middle), z)) }
            }
            body.append("(\(v(0, a, 0)) \(v(0, a, 1)) \(v(0, b, 1)) \(v(0, b, 0)))")
            outer.append("(\(v(1, a, 0)) \(v(1, b, 0)) \(v(1, b, 1)) \(v(1, a, 1)))")
            sides.append("(\(v(0, a, 0)) \(v(0, b, 0)) \(v(1, b, 0)) \(v(1, a, 0))) (\(v(0, a, 1)) \(v(1, a, 1)) \(v(1, b, 1)) \(v(0, b, 1)))")
        }
        files.add("system/blockMeshDict", """
            scale 1;
            vertices
            (
            \(vertices.joined(separator: "\n"))
            );
            blocks
            (
            \(blocks.joined(separator: "\n"))
            );
            edges
            (
            \(arcs.joined(separator: "\n"))
            );
            boundary
            (
                body { type wall; faces (\(body.joined(separator: " "))); }
                far { type patch; faces (\(outer.joined(separator: " "))); }
                sides { type empty; faces (\(sides.joined(separator: " "))); }
            );
            """)
        files.add("system/controlDict", """
            application pimpleFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime \(setup.duration);
            deltaT \(0.01 * setup.radius / setup.speed);
            adjustTimeStep yes;
            maxCo 0.8;
            maxDeltaT \(0.1 * setup.radius / setup.speed);
            writeControl adjustable;
            writeInterval \(setup.duration);
            writeFormat ascii;
            writePrecision 10;
            timeFormat general;
            runTimeModifiable false;
            functions
            {
                forces { type forces; libs (forces); patches (body); rho rhoInf; rhoInf 1; CofR (0 0 0); writeControl timeStep; writeInterval 10; }
            }
            """)
        files.add("system/fvSchemes", """
            ddtSchemes { default Euler; }
            gradSchemes { default Gauss linear; }
            divSchemes { default none; div(phi,U) Gauss linearUpwind grad(U); div((nuEff*dev2(T(grad(U))))) Gauss linear; }
            laplacianSchemes { default Gauss linear corrected; }
            interpolationSchemes { default linear; }
            snGradSchemes { default corrected; }
            """)
        files.add("system/fvSolution", """
            solvers
            {
                "(p|pcorr)" { solver GAMG; smoother GaussSeidel; tolerance 1e-8; relTol 0.01; }
                "(p|pcorr)Final" { solver GAMG; smoother GaussSeidel; tolerance 1e-9; relTol 0; }
                "U.*" { solver smoothSolver; smoother symGaussSeidel; tolerance 1e-10; relTol 0; }
            }
            PIMPLE { nOuterCorrectors 1; nCorrectors 2; nNonOrthogonalCorrectors 0; correctPhi no; }
            """)
        files.add("constant/transportProperties", "transportModel Newtonian;\nnu \(setup.viscosity);")
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        if moving {
            files.add("constant/dynamicMeshDict", """
                dynamicFvMesh dynamicMotionSolverFvMesh;
                motionSolverLibs (fvMotionSolvers);
                motionSolver solidBody;
                solidBodyMotionFunction linearMotion;
                velocity (\(-setup.speed) 0 0);
                """)
        }
        let stream = moving ? "(0 0 0)" : "(\(setup.speed) 0 0)"
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform \(stream);
            boundaryField { body { type \(moving ? "movingWallVelocity" : "fixedValue"); value uniform (0 0 0); } far { type inletOutlet; inletValue uniform \(stream); value uniform \(stream); } sides { type empty; } }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField { body { type zeroGradient; } far { type outletInlet; outletValue uniform 0; value uniform 0; } sides { type empty; } }
            """)
        return files
    }
}
