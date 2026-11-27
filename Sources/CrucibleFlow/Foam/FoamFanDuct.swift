import Foundation

/// A fan by its maker's curve in a straight round duct, on OpenFOAM's simpleFoam: a wedge of the duct (`FoamAxialMesh`), its wall
/// slipping; the air comes from still air and leaves into it, losing the dynamic pressure it leaves with; a quarter of the way in,
/// four columns of cells are the fan (`FoamFanSource`), and half way a screen takes its share of dynamic pressures (Darcy and
/// Forchheimer's law, the quadratic part alone). The fan settles where its curve gives what the duct loses: `FanCurve.operatingPoint`.
public struct FoamFanDuct: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        /// m.
        public var radius: Double
        public var length: Double
        public var curve: FanCurve
        /// Dynamic pressures the screen takes, besides the one the air leaves with.
        public var screenLoss: Double
        /// kg/m³.
        public var density: Double
        /// Columns of cells along the duct, a multiple of 20; cells from the axis to the wall.
        public var columns: Int
        public var radialCells: Int
        public var iterations: Int

        public init(
            radius: Double, length: Double, curve: FanCurve, screenLoss: Double, density: Double = 1.2, columns: Int = 200, radialCells: Int = 10,
            iterations: Int = 2000
        ) {
            (self.radius, self.length, self.curve, self.screenLoss, self.density) = (radius, length, curve, screenLoss, density)
            (self.columns, self.radialCells, self.iterations) = (columns, radialCells, iterations)
        }
    }

    public struct Result: Sendable, Equatable {
        /// m³/s through the fan and Pa it adds there.
        public var flow: Double
        public var pressure: Double
    }

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        for tool in ["blockMesh", "topoSet"] { _ = try await engine.run(tool, in: directory, timeout: 300) }
        _ = try await engine.run("simpleFoam", in: directory, timeout: timeout)
        let found = try fan.read(under: try FoamCase.latestTime(in: directory))
        return Result(flow: found.flow * FoamAxialMesh.sector, pressure: found.pressure)
    }

    /// The loss of the duct in all, in dynamic pressures of its air: the screen's and the one that leaves with the air.
    public var loss: Double { setup.screenLoss + 1 }

    var step: Double { setup.length / Double(setup.columns) }

    /// m from the entry: where the fan and the screen begin and end.
    var fanSpan: (from: Double, to: Double) { (Double(setup.columns / 4) * step, Double(setup.columns / 4 + 4) * step) }
    var screenSpan: (from: Double, to: Double) { (Double(setup.columns / 2) * step, Double(setup.columns / 2 + setup.columns / 20) * step) }

    /// The fan: its curve as the wedge sees it, a 72nd of the flow at each pressure.
    var fan: FoamFanSource {
        FoamFanSource(
            name: "fan", curve: setup.curve.points.map { .init(flow: $0.flow / FoamAxialMesh.sector, pressure: $0.pressure) }, direction: [1, 0, 0],
            thickness: fanSpan.to - fanSpan.from, density: setup.density)
    }

    /// The case. The screen's force on the air is −½ρ f |U| U a metre of it, so it takes f times its length of dynamic pressures.
    func caseFiles() -> FoamCase {
        var files = FoamCase()
        let stations = (0...setup.columns).map { Double($0) * step }, (fanSpan, screenSpan) = (fanSpan, screenSpan)
        let mesh = FoamAxialMesh(
            stations: stations, inner: [Double](repeating: 0, count: stations.count), outer: [Double](repeating: setup.radius, count: stations.count),
            radialCells: setup.radialCells)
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
                wall { type wall; faces (\(mesh.outerFaces)); }
                axis { type empty; faces (\(mesh.axisFaces)); }
                front { type wedge; faces (\(mesh.front)); }
                back { type wedge; faces (\(mesh.back)); }
            );
            """)
        files.add("system/topoSetDict", """
            actions
            (
            \(FoamAxialMesh.zone("fan", from: fanSpan.from, to: fanSpan.to, radius: 2 * setup.radius, slack: step / 4))
            \(FoamAxialMesh.zone("screen", from: screenSpan.from, to: screenSpan.to, radius: 2 * setup.radius, slack: step / 4))
            );
            """)
        files.add("system/controlDict", FoamIncompressible.control(iterations: setup.iterations))
        files.add("system/fvSchemes", FoamIncompressible.schemes)
        files.add("system/fvSolution", FoamIncompressible.solution(gently: false))
        files.add("constant/transportProperties", "transportModel Newtonian;\nnu \(FoamDisk.viscosity);")
        files.add("constant/turbulenceProperties", "simulationType laminar;")
        files.add("constant/fvOptions", """
            \(fan.entry)
            screen
            {
                type explicitPorositySource;
                explicitPorositySourceCoeffs
                {
                    selectionMode cellZone;
                    cellZone screen;
                    type DarcyForchheimer;
                    d (0 0 0);
                    f (\(String(format: "%.12g", setup.screenLoss / (screenSpan.to - screenSpan.from))) 0 0);
                    coordinateSystem { origin (0 0 0); e1 (1 0 0); e2 (0 1 0); }
                }
            }
            """)
        // The start: half the flow the fan gives with nothing in its way.
        let start = String(format: "(%.12g 0 0)", (setup.curve.points.last?.flow ?? 0) / (2 * .pi * setup.radius * setup.radius))
        let sides = "axis { type empty; } front { type wedge; } back { type wedge; }"
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform \(start);
            boundaryField { inlet { type pressureInletVelocity; value uniform \(start); } outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform \(start); } wall { type slip; } \(sides) }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField { inlet { type totalPressure; p0 uniform 0; value uniform 0; } outlet { type fixedValue; value uniform 0; } wall { type zeroGradient; } \(sides) }
            """)
        return files
    }
}
