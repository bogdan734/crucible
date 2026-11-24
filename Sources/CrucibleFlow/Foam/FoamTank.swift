import Foundation

/// A rectangular tank of liquid under air, cut along its length (two-dimensional), in the tank's own frame: the liquid level, or with a
/// column of it against the left wall, let go under gravity while the tank is braked or shaken along its length. OpenFOAM's interFoam
/// carries the liquid and the air, laminar and without surface tension, which matters only in a tank not far larger than the liquid's
/// capillary length (2.7 mm for water); the tank's own acceleration comes as a body force (`tabulatedAccelerationSource`). The answer:
/// the depth of liquid over each cell of the floor at each time written, and the push of liquid and air on the tank's walls along
/// its length at every step.
public struct FoamTank: Sendable, Equatable {
    public enum Motion: Sendable, Equatable {
        case rest
        /// m/s² taken off the tank's speed along +x from the start on: the liquid surges to +x.
        case brake(Double)
        /// The tank carried to and fro along x, `amplitude` m either way, `frequency` times a second, from its middle.
        case shake(amplitude: Double, frequency: Double)
    }

    public struct Fluid: Sendable, Equatable {
        /// kg/m³.
        public var density: Double
        /// m²/s.
        public var viscosity: Double

        public init(density: Double, viscosity: Double) { (self.density, self.viscosity) = (density, viscosity) }
    }

    public struct Column: Sendable, Equatable {
        /// m from the left wall and over the floor.
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) { (self.width, self.height) = (width, height) }
    }

    public struct Setup: Sendable, Equatable {
        /// m inside, along x and up.
        public var length: Double
        public var height: Double
        /// m of liquid over the floor at rest.
        public var level: Double
        /// A column of liquid standing against the left wall, higher than the level.
        public var column: Column?
        public var liquid: Fluid
        public var air: Fluid
        /// m/s².
        public var gravity: Double
        public var motion: Motion
        /// s the liquid is followed for.
        public var duration: Double
        /// Cells along the length; they are as near to squares as the height allows.
        public var cells: Int
        /// How many times the liquid's place is written.
        public var writes: Int

        public init(
            length: Double, height: Double, level: Double, column: Column? = nil, liquid: Fluid, air: Fluid, gravity: Double = 9.80665,
            motion: Motion = .rest, duration: Double, cells: Int, writes: Int = 100
        ) {
            (self.length, self.height, self.level, self.column, self.liquid, self.air) = (length, height, level, column, liquid, air)
            (self.gravity, self.motion, self.duration, self.cells, self.writes) = (gravity, motion, duration, cells, writes)
        }
    }

    public struct Sample: Sendable, Equatable {
        /// s.
        public var time: Double
        public var value: Double
    }

    public struct Result: Sendable, Equatable {
        /// s, from 0.
        public var times: [Double]
        /// m of liquid over each cell of the floor, left to right, at each time.
        public var depths: [[Double]]
        /// N on each metre of the tank's width: what liquid and air push its walls with along x, at each step.
        public var force: [Sample]
    }

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    /// Rows of cells up the tank.
    var rows: Int { max(1, Int((setup.height / setup.length * Double(setup.cells)).rounded())) }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        _ = try await engine.run("interFoam", in: directory, timeout: timeout)
        let rowHeight = setup.height / Double(rows)
        var times = [0.0], depths = [Self.depths(fractions(), cells: setup.cells, rowHeight: rowHeight)]
        for written in try FoamCase.times(in: directory) {
            let text = try String(contentsOf: written.folder.appendingPathComponent("alpha.water"), encoding: .utf8)
            times.append(written.time)
            depths.append(Self.depths(try FoamCase.cellValues(text, count: setup.cells * rows), cells: setup.cells, rowHeight: rowHeight))
        }
        let table = try String(contentsOf: directory.appendingPathComponent("postProcessing/forces/0/force.dat"), encoding: .utf8)
        return Result(times: times, depths: depths, force: Self.forces(table))
    }

    /// The liquid's share of each cell at the start, x fastest: what lies under the level and in the column.
    func fractions() -> [Double] {
        let (wide, high) = (setup.length / Double(setup.cells), setup.height / Double(rows))
        func share(under edge: Double, from low: Double, size: Double) -> Double { min(max((edge - low) / size, 0), 1) }
        return (0..<setup.cells * rows).map { cell in
            let (x, y) = (Double(cell % setup.cells) * wide, Double(cell / setup.cells) * high)
            let level = share(under: setup.level, from: y, size: high)
            guard let column = setup.column else { return level }
            let (across, up) = (share(under: column.width, from: x, size: wide), share(under: column.height, from: y, size: high))
            return level + across * (up - min(level, up))
        }
    }

    /// m of liquid over each cell of the floor: the shares `alpha` of the cells above it, x fastest, each `rowHeight` high.
    static func depths(_ alpha: [Double], cells: Int, rowHeight: Double) -> [Double] {
        (0..<cells).map { column in stride(from: column, to: alpha.count, by: cells).reduce(0) { $0 + alpha[$1] } * rowHeight }
    }

    /// The first vector of each row of the table the `forces` function object wrote: time and the total force's x.
    static func forces(_ table: String) -> [Sample] {
        table.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let numbers = line.split { $0.isWhitespace || $0 == "(" || $0 == ")" }.compactMap { Double($0) }
            return numbers.count >= 2 ? Sample(time: numbers[0], value: numbers[1]) : nil
        }
    }

    /// The tank's own acceleration along x against time, as OpenFOAM's table of time and three vectors (linear acceleration, angular
    /// velocity and acceleration), or nil at rest: a braked tank's is −a throughout; a tank shaken as X sin ωt has −X ω² sin ωt,
    /// forty rows to a swing. The table runs a twentieth past the end.
    func accelerations() -> String? {
        let end = setup.duration * 1.05
        let rows: [(time: Double, value: Double)]
        switch setup.motion {
        case .rest: return nil
        case .brake(let deceleration): rows = (0...4).map { (end * Double($0) / 4, -deceleration) }
        case .shake(let amplitude, let frequency):
            let omega = 2 * Double.pi * frequency, count = max(4, Int((setup.duration * frequency * 42).rounded(.up)))
            rows = (0...count).map { step in
                let time = end * Double(step) / Double(count)
                return (time, -amplitude * omega * omega * sin(omega * time))
            }
        }
        return "(\n" + rows.map { String(format: "(%.12g ((%.12g 0 0) (0 0 0) (0 0 0)))", $0.time, $0.value) }.joined(separator: "\n") + "\n)\n"
    }

    /// The case: one layer of cells a metre thick between empty faces, so the flow is two-dimensional and the forces are a metre of
    /// width's; walls at the ends and the floor, the atmosphere above. The time step keeps the Courant number at ½ and a long wave to
    /// half a cell a step.
    func caseFiles() -> FoamCase {
        let (length, height) = (setup.length, setup.height)
        let deepest = max(setup.level, setup.column?.height ?? 0)
        let step = 0.5 * length / Double(setup.cells) / (setup.gravity * deepest).squareRoot()
        var files = FoamCase()
        files.add("system/blockMeshDict", String(format: """
            scale 1;
            vertices ((0 0 0) (%.12g 0 0) (%.12g %.12g 0) (0 %.12g 0) (0 0 1) (%.12g 0 1) (%.12g %.12g 1) (0 %.12g 1));
            blocks (hex (0 1 2 3 4 5 6 7) (%d %d 1) simpleGrading (1 1 1));
            boundary
            (
                walls { type wall; faces ((0 4 7 3) (2 6 5 1) (1 5 4 0)); }
                atmosphere { type patch; faces ((3 7 6 2)); }
                frontAndBack { type empty; faces ((0 3 2 1) (4 5 6 7)); }
            );
            """, length, length, height, height, length, length, height, height, setup.cells, rows))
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
            maxDeltaT %.12g;
            functions
            {
                forces { type forces; libs (forces); patches (walls); rho rho; CofR (0 0 0); writeControl timeStep; writeInterval 1; log no; }
            }
            """, setup.duration, setup.duration / Double(setup.writes), step))
        files.add("system/fvSchemes", FoamDamBreak.schemes)
        files.add("system/fvSolution", FoamDamBreak.solution)
        files.add("constant/transportProperties", String(format: """
            phases (water air);
            water { transportModel Newtonian; nu %.12g; rho %.12g; }
            air { transportModel Newtonian; nu %.12g; rho %.12g; }
            sigma 0;
            """, setup.liquid.viscosity, setup.liquid.density, setup.air.viscosity, setup.air.density))
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        files.add("constant/g", kind: "uniformDimensionedVectorField", String(format: "dimensions [0 1 -2 0 0 0 0];\nvalue (0 -%.12g 0);", setup.gravity))
        if let table = accelerations() {
            files.addFile("constant/acceleration.dat", table)
            files.add("constant/fvOptions", """
                tank { type tabulatedAccelerationSource; active yes; timeDataFileName "$FOAM_CASE/constant/acceleration.dat"; }
                """)
        }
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
        let liquid = fractions()
        files.add("0/alpha.water", kind: "volScalarField", """
            dimensions [0 0 0 0 0 0 0];
            internalField nonuniform List<scalar> \(liquid.count)
            (
            \(liquid.map { String(format: "%.10g", $0) }.joined(separator: "\n"))
            );
            boundaryField { walls { type zeroGradient; } atmosphere { type inletOutlet; inletValue uniform 0; value uniform 0; } frontAndBack { type empty; } }
            """)
        return files
    }
}
