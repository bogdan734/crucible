import Foundation

/// A propeller's or a fan's disk in a stream of air along its axis, on OpenFOAM's simpleFoam: a wedge of the stream (`FoamAxialMesh`)
/// from 20 radii ahead of the disk to 40 behind and 20 out, its cells a `cellsPerRadius`th of the radius by the disk and its wake and
/// growing away from them; the disk is a layer of cells that push the air with the pressure jump (`FoamFanSource`). The air is left
/// without turbulence: the momentum theory the disk is checked against (`ActuatorDisk`) has no friction.
public struct FoamDisk: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        /// m; m/s of the stream; Pa across the disk; kg/m³.
        public var radius: Double
        public var speed: Double
        public var pressureJump: Double
        public var density: Double
        public var cellsPerRadius: Int
        public var iterations: Int

        public init(radius: Double, speed: Double, pressureJump: Double, density: Double = 1.2, cellsPerRadius: Int = 20, iterations: Int = 3000) {
            (self.radius, self.speed, self.pressureJump, self.density) = (radius, speed, pressureJump, density)
            (self.cellsPerRadius, self.iterations) = (cellsPerRadius, iterations)
        }
    }

    public struct Result: Sendable, Equatable {
        /// m/s through the disk, the flow through its front faces over its area; and on the axis 16 radii behind it.
        public var through: Double
        public var wake: Double
        /// N by the balance of momentum between the stream's entry and that section: what the air carries more, and the pressure it
        /// meets there over the entry's.
        public var thrust: Double
    }

    /// m²/s, air's: small enough to leave the stream to itself.
    static let viscosity = 1.5e-5

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        for tool in ["blockMesh", "topoSet"] { _ = try await engine.run(tool, in: directory, timeout: 300) }
        _ = try await engine.run("simpleFoam", in: directory, timeout: timeout)
        let last = try FoamCase.latestTime(in: directory), count = (stations.count - 1) * radial.cells
        func field(_ name: String) throws -> String { try String(contentsOf: last.appendingPathComponent(name), encoding: .utf8) }
        return read(
            velocity: try FoamCase.velocities(try field("U"), count: count), pressure: try FoamCase.cellValues(try field("p"), count: count),
            flow: try source.read(under: last).flow)
    }

    /// m along the axis, the disk's front at 0: cells of one size from 2 radii ahead of the disk to 8 behind, growing by 8 % a cell
    /// to 20 radii ahead and by 5 % to 40 behind.
    var stations: [Double] {
        let (radius, cells) = (setup.radius, setup.cellsPerRadius), step = radius / Double(cells)
        let ahead = FoamAxialMesh.stretched(from: -2 * radius, first: step, ratio: 1.08, to: -20 * radius).reversed()
        return ahead + (0...10 * cells).map { Double($0 - 2 * cells) * step } + FoamAxialMesh.stretched(from: 8 * radius, first: step, ratio: 1.05, to: 40 * radius)
    }

    /// The cells from the axis out: of the same size to 2 radii, growing to 20.
    var radial: FoamAxialMesh.Radial {
        .init(band: 2 * setup.radius, near: 2 * setup.cellsPerRadius, reach: 20 * setup.radius, far: 5 * setup.cellsPerRadius / 2)
    }

    /// The disk: the column of cells behind the station at 0, pushing with the same pressure whatever passes.
    var source: FoamFanSource {
        let stations = stations, front = stations.firstIndex(of: 0) ?? 0
        return FoamFanSource(
            name: "disk", curve: [.init(flow: 0, pressure: setup.pressureJump), .init(flow: 1e9, pressure: setup.pressureJump)], direction: [1, 0, 0],
            thickness: stations[front + 1] - stations[front], density: setup.density)
    }

    /// The answer from the cells' velocities along the axis and pressures over the density, a column at a time from the axis out, and
    /// the flow through the disk's faces in the wedge.
    func read(velocity: [Double], pressure: [Double], flow: Double) -> Result {
        let stations = stations, rows = radial.cells, faces = radial.faces, far = 16 * setup.radius
        let behind = (0..<stations.count - 1).min { abs((stations[$0] + stations[$0 + 1]) / 2 - far) < abs((stations[$1] + stations[$1 + 1]) / 2 - far) } ?? 0
        var thrust = 0.0
        for row in 0..<rows {
            let ring = Double.pi * (faces[row + 1] * faces[row + 1] - faces[row] * faces[row]), speed = velocity[behind * rows + row]
            thrust += setup.density * ring * (speed * (speed - setup.speed) + pressure[behind * rows + row] - pressure[row])
        }
        return Result(through: flow * FoamAxialMesh.sector / (.pi * setup.radius * setup.radius), wake: velocity[behind * rows], thrust: thrust)
    }

    /// The case: the stream comes in at its speed and leaves at the pressure of the air far away; the outer side lets it slip.
    func caseFiles() -> FoamCase {
        let stations = stations, radial = radial, source = source, front = stations.firstIndex(of: 0) ?? 0
        var files = FoamCase()
        var mesh = FoamAxialMesh(
            stations: stations, inner: [Double](repeating: 0, count: stations.count), outer: [Double](repeating: radial.reach, count: stations.count),
            radialCells: radial.cells)
        mesh.radialGrading = radial.grading
        files.add("system/blockMeshDict", """
            scale 1;
            vertices
            (
            \(mesh.vertices)
            );
            blocks
            (
            \(mesh.blocks)
            );
            boundary
            (
                inlet { type patch; faces (\(mesh.inlet)); }
                outlet { type patch; faces (\(mesh.outlet)); }
                outer { type patch; faces (\(mesh.outerFaces)); }
                axis { type empty; faces (\(mesh.axisFaces)); }
                front { type wedge; faces (\(mesh.front)); }
                back { type wedge; faces (\(mesh.back)); }
            );
            """)
        files.add("system/topoSetDict", """
            actions
            (
            \(FoamAxialMesh.zone(source.name, from: stations[front], to: stations[front + 1], radius: setup.radius, slack: source.thickness / 4))
            );
            """)
        files.add("system/controlDict", FoamIncompressible.control(iterations: setup.iterations))
        files.add("system/fvSchemes", FoamIncompressible.schemes)
        files.add("system/fvSolution", FoamIncompressible.solution(gently: false))
        files.add("constant/transportProperties", "transportModel Newtonian;\nnu \(Self.viscosity);")
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        files.add("constant/fvOptions", source.entry)
        let sides = "axis { type empty; } front { type wedge; } back { type wedge; }", stream = "(\(setup.speed) 0 0)"
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform \(stream);
            boundaryField { inlet { type fixedValue; value uniform \(stream); } outlet { type inletOutlet; inletValue uniform \(stream); value uniform \(stream); } outer { type slip; } \(sides) }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField { inlet { type zeroGradient; } outlet { type fixedValue; value uniform 0; } outer { type slip; } \(sides) }
            """)
        return files
    }
}
