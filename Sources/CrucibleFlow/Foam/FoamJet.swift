import Foundation

/// A round jet of air out of a wall into still air, on OpenFOAM's simpleFoam with Menter's k-ω SST, the model the app's tunnel
/// solves turbulent air with: a wedge (`FoamAxialMesh`) 60 diameters long and 20 out, its cells a `cellsPerRadius`th of the nozzle's
/// radius across the jet's start and growing away. The air round the jet comes in through the outer side as the jet draws it.
///
/// The models of this family spread a round jet too fast: against Hussein, Capp and George's measurements (`RoundJet`) this one's
/// axis speed falls 16 % too soon and its half-width grows 30 % too fast (the "round jet anomaly"; the standard k-ε model: 13 % and
/// 24 %). The wall the jet comes out of has to be a wall to the solver: without one the model has no distance to measure its two
/// halves by and the jet spreads three times too fast.
public struct FoamJet: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        /// m and m/s at the nozzle.
        public var diameter: Double
        public var speed: Double
        public var cellsPerRadius: Int
        public var iterations: Int

        public init(diameter: Double, speed: Double, cellsPerRadius: Int = 20, iterations: Int = 8000) {
            (self.diameter, self.speed, self.cellsPerRadius, self.iterations) = (diameter, speed, cellsPerRadius, iterations)
        }
    }

    public struct Result: Sendable, Equatable {
        /// m from the wall, the middles of the columns of cells; m/s on the axis there; and m from the axis to where the speed is
        /// half the axis's, nil where it is nowhere that low.
        public var x: [Double]
        public var axis: [Double]
        public var halfWidth: [Double?]
    }

    /// m²/s, air's.
    static let viscosity = 1.5e-5

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("simpleFoam", in: directory, timeout: timeout)
        let last = try FoamCase.latestTime(in: directory)
        let velocity = try String(contentsOf: last.appendingPathComponent("U"), encoding: .utf8)
        return read(velocity: try FoamCase.velocities(velocity, count: (stations.count - 1) * radial.cells))
    }

    /// The jet's two constants between `from` and `to` diameters from the wall, by the straight lines that fit best: the nozzle's
    /// speed over the axis's rises by 1/B a diameter, the half-width by S. Nil when fewer than three columns lie there.
    public func constants(_ result: Result, from: Double, to: Double) -> (decay: Double, spread: Double)? {
        let inside = result.x.indices.filter { result.x[$0] >= from * setup.diameter && result.x[$0] <= to * setup.diameter && result.halfWidth[$0] != nil }
        guard inside.count >= 3 else { return nil }
        func slope(_ value: (Int) -> Double) -> Double {
            let (x, y) = (inside.map { result.x[$0] / setup.diameter }, inside.map(value))
            let (meanX, meanY) = (x.reduce(0, +) / Double(x.count), y.reduce(0, +) / Double(y.count))
            return zip(x, y).map { ($0 - meanX) * ($1 - meanY) }.reduce(0, +) / x.map { ($0 - meanX) * ($0 - meanX) }.reduce(0, +)
        }
        return (1 / slope { setup.speed / result.axis[$0] }, slope { (result.halfWidth[$0] ?? 0) / setup.diameter })
    }

    /// m from the wall: cells of a `cellsPerRadius`th of the diameter to 10 diameters, growing by 2 % each to 60.
    var stations: [Double] {
        let step = setup.diameter / Double(setup.cellsPerRadius)
        return (0...10 * setup.cellsPerRadius).map { Double($0) * step } + FoamAxialMesh.stretched(from: 10 * setup.diameter, first: step, ratio: 1.02, to: 60 * setup.diameter)
    }

    /// The cells from the axis out: of the same size to a diameter, growing to 20.
    var radial: FoamAxialMesh.Radial {
        .init(band: setup.diameter, near: 2 * setup.cellsPerRadius, reach: 20 * setup.diameter, far: 4 * setup.cellsPerRadius)
    }

    /// The axis speed and the half-width column by column, from the cells' velocities along the axis, each column from the axis
    /// out: the half-width between the middles of the two cells the half speed lies between.
    func read(velocity: [Double]) -> Result {
        let stations = stations, rows = radial.cells, faces = radial.faces
        let middles = (0..<rows).map { (faces[$0] + faces[$0 + 1]) / 2 }
        var result = Result(x: [], axis: [], halfWidth: [])
        for column in 0..<stations.count - 1 {
            let speeds = velocity[column * rows..<(column + 1) * rows], half = speeds[speeds.startIndex] / 2
            let outside = (0..<rows - 1).first { speeds[speeds.startIndex + $0] >= half && speeds[speeds.startIndex + $0 + 1] < half }
            result.x.append((stations[column] + stations[column + 1]) / 2)
            result.axis.append(speeds[speeds.startIndex])
            result.halfWidth.append(outside.map { row in
                let (inner, outer) = (speeds[speeds.startIndex + row], speeds[speeds.startIndex + row + 1])
                return middles[row] + (inner - half) / (inner - outer) * (middles[row + 1] - middles[row])
            })
        }
        return result
    }

    /// The case. The jet leaves the nozzle with 1 % of turbulence in eddies of 7 % of its diameter; the still air has next to none,
    /// its eddy viscosity the air's own.
    func caseFiles() -> FoamCase {
        var files = FoamCase()
        let stations = stations, radial = radial, faces = radial.faces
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
                inlet { type wall; faces (\(mesh.inlet)); }
                outlet { type patch; faces (\(mesh.outlet)); }
                outer { type patch; faces (\(mesh.outerFaces)); }
                axis { type empty; faces (\(mesh.axisFaces)); }
                front { type wedge; faces (\(mesh.front)); }
                back { type wedge; faces (\(mesh.back)); }
            );
            """)
        files.add("system/controlDict", FoamIncompressible.control(iterations: setup.iterations))
        files.add("system/fvSchemes", FoamIncompressible.schemes)
        files.add("system/fvSolution", FoamIncompressible.solution(gently: true))
        files.add("constant/transportProperties", "transportModel Newtonian;\nnu \(Self.viscosity);")
        files.add("constant/turbulenceProperties", "simulationType RAS;\nRAS { RASModel kOmegaSST; turbulence on; printCoeffs on; }")
        // The wall's faces from the axis out: the nozzle's are those whose middles are within its radius.
        let nozzle = (0..<radial.cells).map { (faces[$0] + faces[$0 + 1]) / 2 < setup.diameter / 2 }
        func across(_ kind: String, _ jet: String, _ wall: String) -> String {
            "nonuniform List<\(kind)> \(nozzle.count) (\(nozzle.map { $0 ? jet : wall }.joined(separator: " ")))"
        }
        func text(_ value: Double) -> String { String(format: "%.10g", value) }
        let energy = (jet: 1.5 * pow(0.01 * setup.speed, 2), air: 1e-6)
        let rate = (jet: energy.jet.squareRoot() / (pow(0.09, 0.25) * 0.07 * setup.diameter), air: energy.air / Self.viscosity)
        let sides = "axis { type empty; } front { type wedge; } back { type wedge; }"
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (0 0 0);
            boundaryField
            {
                inlet { type fixedValue; value \(across("vector", "(\(text(setup.speed)) 0 0)", "(0 0 0)")); }
                outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform (0 0 0); }
                outer { type pressureInletOutletVelocity; value uniform (0 0 0); }
                \(sides)
            }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField { inlet { type zeroGradient; } outlet { type fixedValue; value uniform 0; } outer { type totalPressure; p0 uniform 0; value uniform 0; } \(sides) }
            """)
        for (name, dimensions, values) in [("k", "[0 2 -2 0 0 0 0]", energy), ("omega", "[0 0 -1 0 0 0 0]", rate)] {
            let air = text(values.air)
            files.add("0/\(name)", kind: "volScalarField", """
                dimensions \(dimensions);
                internalField uniform \(air);
                boundaryField
                {
                    inlet { type fixedValue; value \(across("scalar", text(values.jet), air)); }
                    outlet { type inletOutlet; inletValue uniform \(air); value uniform \(air); }
                    outer { type inletOutlet; inletValue uniform \(air); value uniform \(air); }
                    \(sides)
                }
                """)
        }
        files.add("0/nut", kind: "volScalarField", """
            dimensions [0 2 -1 0 0 0 0];
            internalField uniform 0;
            boundaryField { inlet { type calculated; value uniform 0; } outlet { type calculated; value uniform 0; } outer { type calculated; value uniform 0; } \(sides) }
            """)
        return files
    }
}
