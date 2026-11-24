import Foundation

/// A Laval nozzle of revolution fed from a tank of air, on OpenFOAM's rhoCentralFoam without viscosity: a wedge of 5° of it, one
/// column of cells between each two stations of its wall, marched to a steady flow with a time step of each cell's own. The answer,
/// section by section: the mean Mach number and pressure; and the mass that leaves.
public struct FoamNozzle: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        /// m along the axis, rising, and the wall's radius at each station.
        public var stations: [Double]
        public var radii: [Double]
        /// The tank: Pa and K.
        public var totalPressure: Double
        public var totalTemperature: Double
        /// Pa behind the nozzle, held in its exit; nil lets the gas leave as it comes, into a low pressure, for an exit faster than sound.
        public var backPressure: Double?
        /// Cells from the axis to the wall.
        public var radialCells: Int
        public var iterations: Int

        public init(stations: [Double], radii: [Double], totalPressure: Double = 1e5, totalTemperature: Double = 300, backPressure: Double? = nil, radialCells: Int, iterations: Int) {
            (self.stations, self.radii, self.totalPressure, self.totalTemperature) = (stations, radii, totalPressure, totalTemperature)
            (self.backPressure, self.radialCells, self.iterations) = (backPressure, radialCells, iterations)
        }
    }

    public struct Result: Sendable, Equatable {
        /// m: the middle of each column of cells; the mean over its section of the Mach number and of the pressure, Pa.
        public var x: [Double]
        public var mach: [Double]
        public var pressure: [Double]
        /// kg/s through the last section, the whole circle.
        public var massFlow: Double
    }

    static let gamma = 1.4, molarMass = 28.96
    /// Half the wedge's angle, rad.
    static let half = 2.5 * Double.pi / 180

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    /// A nozzle `length` long whose section is 2.5 throats at its start, one throat at its middle and 1.5 at its exit, the area a
    /// cosine each side of the throat, on `columns` columns of cells.
    public static func cosine(length: Double, throatRadius: Double, columns: Int) -> (stations: [Double], radii: [Double]) {
        let stations = (0...columns).map { length * Double($0) / Double(columns) }
        return (stations, stations.map { throatRadius * cosineArea(at: $0 / length).squareRoot() })
    }

    /// That nozzle's area over its throat's at the share `along` of its length.
    static func cosineArea(at along: Double) -> Double {
        along < 0.5 ? 1.75 - 0.75 * cos((2 * along - 1) * .pi) : 1.25 - 0.25 * cos((2 * along - 1) * .pi)
    }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("rhoCentralFoam", in: directory, timeout: timeout)
        let last = try FoamCase.latestTime(in: directory), count = (setup.stations.count - 1) * setup.radialCells
        func field(_ name: String) throws -> String { try String(contentsOf: last.appendingPathComponent(name), encoding: .utf8) }
        return read(
            pressure: try FoamCase.cellValues(try field("p"), count: count), temperature: try FoamCase.cellValues(try field("T"), count: count),
            velocity: try FoamCase.velocities(try field("U"), count: count))
    }

    /// The sections' means from the cells' pressures, temperatures and velocities along the axis, the cells of each column together,
    /// from the axis out: each cell weighs as the ring it stands for, (j + 1)² − j².
    func read(pressure: [Double], temperature: [Double], velocity: [Double]) -> Result {
        let rows = setup.radialCells, gas = FoamCompressible.gasConstant(molarMass: Self.molarMass)
        var result = Result(x: [], mach: [], pressure: [], massFlow: 0)
        for column in 0..<setup.stations.count - 1 {
            var (mach, mean, flux) = (0.0, 0.0, 0.0)
            for row in 0..<rows {
                let cell = column * rows + row, ring = Double((row + 1) * (row + 1) - row * row) / Double(rows * rows)
                mach += ring * abs(velocity[cell]) / (Self.gamma * gas * temperature[cell]).squareRoot()
                mean += ring * pressure[cell]
                flux += ring * pressure[cell] / (gas * temperature[cell]) * velocity[cell]
            }
            let radius = (setup.radii[column] + setup.radii[column + 1]) / 2
            result.x.append((setup.stations[column] + setup.stations[column + 1]) / 2)
            result.mach.append(mach)
            result.pressure.append(mean)
            result.massFlow = flux * .pi * radius * radius
        }
        return result
    }

    /// m along the axis where the sections' mean Mach number, past the narrowest section, falls through 1: the shock that stands in
    /// the widening part; nil when there is none.
    public func shockPlace(_ result: Result) -> Double? {
        guard let throat = setup.radii.indices.min(by: { setup.radii[$0] < setup.radii[$1] }) else { return nil }
        guard let before = result.mach.indices.dropLast().first(where: { $0 >= throat && result.mach[$0] >= 1 && result.mach[$0 + 1] < 1 }) else { return nil }
        let part = (result.mach[before] - 1) / (result.mach[before] - result.mach[before + 1])
        return result.x[before] + part * (result.x[before + 1] - result.x[before])
    }

    /// The case. The gas comes in at the tank's total pressure and temperature; the wall lets it slip; the axis is an edge, the two
    /// faces of the wedge its symmetry. It starts slow, at Mach 0.2 at the entry rising to 0.6 at the exit.
    func caseFiles() -> FoamCase {
        let (columns, rows, half) = (setup.stations.count - 1, setup.radialCells, Self.half)
        let gas = FoamCompressible.gasConstant(molarMass: Self.molarMass), gamma = Self.gamma
        var files = FoamCase()
        // Three points to a station: on the axis, and on the wall at the wedge's two faces.
        let vertices = zip(setup.stations, setup.radii).map { x, radius in
            String(format: "(%1$.12g 0 0) (%1$.12g %2$.12g %3$.12g) (%1$.12g %2$.12g %4$.12g)", x, radius * cos(half), -radius * sin(half), radius * sin(half))
        }
        func faces(_ face: (Int) -> String) -> String { (0..<columns).map { face(3 * $0) }.joined(separator: " ") }
        let end = 3 * columns
        files.add("system/blockMeshDict", """
            scale 1;
            vertices
            (
            \(vertices.joined(separator: "\n"))
            );
            blocks
            (
            \((0..<columns).map { "hex (\(3 * $0) \(3 * $0 + 3) \(3 * $0 + 4) \(3 * $0 + 1) \(3 * $0) \(3 * $0 + 3) \(3 * $0 + 5) \(3 * $0 + 2)) (1 \(rows) 1) simpleGrading (1 1 1)" }.joined(separator: "\n"))
            );
            boundary
            (
                inlet { type patch; faces ((0 0 2 1)); }
                outlet { type patch; faces ((\(end) \(end + 1) \(end + 2) \(end))); }
                wall { type wall; faces (\(faces { "(\($0 + 1) \($0 + 2) \($0 + 5) \($0 + 4))" })); }
                axis { type empty; faces (\(faces { "(\($0) \($0 + 3) \($0 + 3) \($0))" })); }
                front { type wedge; faces (\(faces { "(\($0) \($0 + 1) \($0 + 4) \($0 + 3))" })); }
                back { type wedge; faces (\(faces { "(\($0) \($0 + 3) \($0 + 5) \($0 + 2))" })); }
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
        files.add("constant/thermophysicalProperties", FoamCompressible.thermo(molarMass: Self.molarMass, gamma: gamma))
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        // The start, column by column: the tank's gas let out to the column's Mach number.
        let starts = (0..<columns).map { column -> (pressure: Double, temperature: Double, speed: Double) in
            let mach = 0.2 + 0.4 * (Double(column) + 0.5) / Double(columns), still = GasDynamics.stagnation(mach: mach, gamma: gamma)
            let temperature = setup.totalTemperature / still.temperature
            return (setup.totalPressure / still.pressure, temperature, mach * (gamma * gas * temperature).squareRoot())
        }
        func list(_ kind: String, _ value: ((pressure: Double, temperature: Double, speed: Double)) -> String) -> String {
            "internalField nonuniform List<\(kind)> \(columns * rows)\n(\n" + starts.flatMap { start in [String](repeating: value(start), count: rows) }.joined(separator: "\n") + "\n);"
        }
        let sides = "axis { type empty; } front { type wedge; } back { type wedge; }"
        let outlet = setup.backPressure.map { String(format: "outlet { type fixedValue; value uniform %.12g; }", $0) }
            ?? String(format: "outlet { type waveTransmissive; field p; psi thermo:psi; gamma %1$.12g; fieldInf %2$.12g; lInf %3$.12g; value uniform %2$.12g; }", gamma, 0.05 * setup.totalPressure, (setup.stations.last ?? 1) - (setup.stations.first ?? 0))
        files.add("0/p", kind: "volScalarField", """
            dimensions [1 -1 -2 0 0 0 0];
            \(list("scalar") { String(format: "%.10g", $0.pressure) })
            boundaryField { inlet { type totalPressure; p0 uniform \(setup.totalPressure); gamma \(gamma); psi thermo:psi; value uniform \(setup.totalPressure); } \(outlet) wall { type zeroGradient; } \(sides) }
            """)
        files.add("0/T", kind: "volScalarField", """
            dimensions [0 0 0 1 0 0 0];
            \(list("scalar") { String(format: "%.10g", $0.temperature) })
            boundaryField { inlet { type totalTemperature; T0 uniform \(setup.totalTemperature); gamma \(gamma); psi thermo:psi; value uniform \(setup.totalTemperature); } outlet { type zeroGradient; } wall { type zeroGradient; } \(sides) }
            """)
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            \(list("vector") { String(format: "(%.10g 0 0)", $0.speed) })
            boundaryField { inlet { type zeroGradient; } outlet { type zeroGradient; } wall { type slip; } \(sides) }
            """)
        return files
    }
}
