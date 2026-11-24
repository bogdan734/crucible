import CrucibleGas
import Foundation

/// A body of revolution nose-on in a supersonic stream of air, on OpenFOAM's rhoCentralFoam without viscosity: a wedge of the stream
/// (`FoamAxialMesh`) between the body, with the axis ahead of its nose, and a radius out in the free stream, marched to a steady flow
/// with a time step of each cell's own. The body's last radius is where the stream ends: its base and wake are not in the answer,
/// which is the pressure on its surface and the drag that pressure makes.
public struct FoamAxialBody: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        /// m along the axis from the nose, rising from 0, and the body's radius at each station, 0 at the nose.
        public var stations: [Double]
        public var radii: [Double]
        public var mach: Double
        /// The stream: Pa and K.
        public var pressure: Double
        public var temperature: Double
        /// m of stream ahead of the nose, and the radius it is followed out to.
        public var ahead: Double
        public var reach: Double
        /// Columns of cells ahead of the nose, and cells from the body out.
        public var aheadCells: Int
        public var radialCells: Int
        public var iterations: Int

        public init(
            stations: [Double], radii: [Double], mach: Double, pressure: Double = 1e5, temperature: Double = 300, ahead: Double, reach: Double, aheadCells: Int,
            radialCells: Int, iterations: Int
        ) {
            (self.stations, self.radii, self.mach, self.pressure, self.temperature) = (stations, radii, mach, pressure, temperature)
            (self.ahead, self.reach, self.aheadCells, self.radialCells, self.iterations) = (ahead, reach, aheadCells, radialCells, iterations)
        }
    }

    public struct Result: Sendable, Equatable {
        /// m from the nose: the middle of each column of cells along the body; and the pressure on the body there, Pa.
        public var x: [Double]
        public var surfacePressure: [Double]
        /// The drag coefficient of the pressure on the body's surface, on its largest section: Σ (p − p∞) ΔA / (q A), ΔA the ring each
        /// column's surface shows the stream.
        public var pressureDrag: Double
        /// Pa in the cells over the body, a column at a time, each from the body out.
        public var pressure: [[Double]]
    }

    static let gamma = 1.4, molarMass = 28.96

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    /// A cone of `halfAngle` rad and `length` m on `columns` columns of cells.
    public static func cone(halfAngle: Double, length: Double, columns: Int) -> (stations: [Double], radii: [Double]) {
        let stations = (0...columns).map { length * Double($0) / Double(columns) }
        return (stations, stations.map { $0 * tan(halfAngle) })
    }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("rhoCentralFoam", in: directory, timeout: timeout)
        let text = try String(contentsOf: try FoamCase.latestTime(in: directory).appendingPathComponent("p"), encoding: .utf8)
        return read(pressure: try FoamCase.cellValues(text, count: (setup.aheadCells + setup.stations.count - 1) * setup.radialCells))
    }

    /// The body's pressures from the cells', the columns ahead of the nose first.
    func read(pressure: [Double]) -> Result {
        let (rows, columns) = (setup.radialCells, setup.stations.count - 1)
        let over = (0..<columns).map { column in Array(pressure[(setup.aheadCells + column) * rows..<(setup.aheadCells + column + 1) * rows]) }
        let head = 0.5 * Self.gamma * setup.pressure * setup.mach * setup.mach, largest = setup.radii.max() ?? 0
        let push = (0..<columns).reduce(0) { $0 + (over[$1][0] - setup.pressure) * (setup.radii[$1 + 1] * setup.radii[$1 + 1] - setup.radii[$1] * setup.radii[$1]) }
        return Result(
            x: (0..<columns).map { (setup.stations[$0] + setup.stations[$0 + 1]) / 2 }, surfacePressure: over.map { $0[0] },
            pressureDrag: push / (head * largest * largest), pressure: over)
    }

    /// The angle to the axis, rad, of the shock that stands from the nose: in each column from a quarter to seven eighths of the body
    /// the shock is where the pressure, going out, falls through `middle`; the line of least squares through those points. Nil when
    /// fewer than two columns have it.
    public func shockAngle(_ result: Result, middle: Double) -> Double? {
        let (rows, columns) = (setup.radialCells, result.pressure.count)
        let points: [(x: Double, y: Double)] = (columns / 4..<columns - columns / 8).compactMap { column in
            let cells = result.pressure[column], body = (setup.radii[column] + setup.radii[column + 1]) / 2
            guard let row = (1..<rows).last(where: { cells[$0 - 1] >= middle && cells[$0] < middle }) else { return nil }
            let part = (cells[row - 1] - middle) / (cells[row - 1] - cells[row])
            return (result.x[column], body + (Double(row) - 0.5 + part) / Double(rows) * (setup.reach - body))
        }
        guard points.count >= 2 else { return nil }
        let (meanX, meanY) = (points.reduce(0) { $0 + $1.x } / Double(points.count), points.reduce(0) { $0 + $1.y } / Double(points.count))
        return atan(points.reduce(0) { $0 + ($1.x - meanX) * ($1.y - meanY) } / points.reduce(0) { $0 + ($1.x - meanX) * ($1.x - meanX) })
    }

    /// The case: the stream comes in ahead at its speed, pressure and temperature and leaves behind and through the outer radius;
    /// the gas slips along the body.
    func caseFiles() -> FoamCase {
        let speed = setup.mach * (Self.gamma * FoamCompressible.gasConstant(molarMass: Self.molarMass) * setup.temperature).squareRoot()
        let before = (0..<setup.aheadCells).map { -setup.ahead + setup.ahead * Double($0) / Double(setup.aheadCells) }
        let stations = before + setup.stations
        let mesh = FoamAxialMesh(
            stations: stations, inner: [Double](repeating: 0, count: before.count) + setup.radii, outer: [Double](repeating: setup.reach, count: stations.count),
            radialCells: setup.radialCells)
        var files = FoamCase()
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
                outlet { type patch; faces (\(mesh.outlet) \(mesh.outerFaces)); }
                body { type wall; faces (\(mesh.bodyFaces)); }
                axis { type empty; faces (\(mesh.axisFaces)); }
                front { type wedge; faces (\(mesh.front)); }
                back { type wedge; faces (\(mesh.back)); }
            );
            """)
        files.add("system/controlDict", """
            application rhoCentralFoam;
            startFrom startTime;
            startTime 0;
            stopAt endTime;
            endTime \(setup.iterations);
            deltaT 1;
            writeControl timeStep;
            writeInterval \(setup.iterations);
            writeFormat ascii;
            writePrecision 10;
            timeFormat general;
            timePrecision 10;
            runTimeModifiable false;
            adjustTimeStep yes;
            maxCo 0.2;
            maxDeltaT 1;
            rDeltaTSmoothingCoeff 0.5;
            """)
        files.add("system/fvSchemes", FoamCompressible.steadySchemes)
        files.add("system/fvSolution", FoamCompressible.solution)
        files.add("constant/thermophysicalProperties", FoamCompressible.thermo(molarMass: Self.molarMass, gamma: Self.gamma))
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        let sides = "axis { type empty; } front { type wedge; } back { type wedge; }"
        files.add("0/U", kind: "volVectorField", String(format: """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (%1$.12g 0 0);
            boundaryField { inlet { type fixedValue; value uniform (%1$.12g 0 0); } outlet { type zeroGradient; } body { type slip; } %2$@ }
            """, speed, sides))
        for (name, value, dimensions) in [("p", setup.pressure, "[1 -1 -2 0 0 0 0]"), ("T", setup.temperature, "[0 0 0 1 0 0 0]")] {
            files.add("0/\(name)", kind: "volScalarField", String(format: """
                dimensions %2$@;
                internalField uniform %1$.12g;
                boundaryField { inlet { type fixedValue; value uniform %1$.12g; } outlet { type zeroGradient; } body { type zeroGradient; } %3$@ }
                """, value, dimensions, sides))
        }
        return files
    }
}
