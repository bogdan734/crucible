import CrucibleGas
import Foundation

/// The wind over level, empty ground, on OpenFOAM's simpleFoam with the k-ε model: Hargreaves and Wright's check (2007) that a
/// neutral atmosphere's wind, set at the entry by Richards and Hoxey's formulas (`WindProfile`), is still that wind kilometres on.
/// Two-dimensional: a slice one cell thick along the wind, its cells growing upward from the ground. The ground is rough by its
/// roughness length (OpenFOAM's atmNutkWallFunction), the top is pulled along with the stress the wind carries, ρu*², and the
/// model's σ_ε is 1.11, with which the profile solves the model's own equations.
public struct FoamWindFetch: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        public var wind: WindProfile
        /// m along the wind and up; cells along and up; m of the first cell above the ground.
        public var length: Double
        public var height: Double
        public var columns: Int
        public var rows: Int
        public var firstCell: Double
        public var iterations: Int

        public init(wind: WindProfile, length: Double = 5000, height: Double = 500, columns: Int = 500, rows: Int = 50, firstCell: Double = 1, iterations: Int = 5000) {
            (self.wind, self.length, self.height, self.columns, self.rows) = (wind, length, height, columns, rows)
            (self.firstCell, self.iterations) = (firstCell, iterations)
        }
    }

    public struct Result: Sendable, Equatable {
        /// m above the ground, the middles of the cells; and m/s and m²/s² of turbulence there, a hundredth of the fetch before its end.
        public var heights: [Double]
        public var speeds: [Double]
        public var energies: [Double]
    }

    public let setup: Setup

    public init(_ setup: Setup) { self.setup = setup }

    public func solve(engine: FoamEngine, in directory: URL, timeout: TimeInterval) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("simpleFoam", in: directory, timeout: timeout)
        let last = try FoamCase.latestTime(in: directory), count = setup.columns * setup.rows
        func field(_ name: String) throws -> String { try String(contentsOf: last.appendingPathComponent(name), encoding: .utf8) }
        return read(velocity: try FoamCase.velocities(try field("U"), count: count), energy: try FoamCase.cellValues(try field("k"), count: count))
    }

    /// The largest share by which the speeds found up to `height` differ from the profile's.
    public func worstSpeedError(_ result: Result, below height: Double) -> Double {
        zip(result.heights, result.speeds).filter { $0.0 <= height }.map { abs($0.1 / setup.wind.speed(at: $0.0) - 1) }.max() ?? 0
    }

    /// How many times each cell is taller than the one under it: the first is `firstCell`, and the rows fill the height.
    var growth: Double {
        GasDynamics.root(between: 1, and: 4) { growth in (pow(growth, Double(setup.rows)) - 1) / (growth - 1) < setup.height / setup.firstCell }
    }

    /// m above the ground of the cells' middles.
    var heights: [Double] {
        let growth = growth
        var (heights, floor, cell) = ([Double](), 0.0, setup.firstCell)
        for _ in 0..<setup.rows {
            heights.append(floor + cell / 2)
            floor += cell
            cell *= growth
        }
        return heights
    }

    /// The profile a hundredth of the fetch before its end, from the cells' velocities along the wind and turbulent energies, a row at
    /// a time from the ground up.
    func read(velocity: [Double], energy: [Double]) -> Result {
        let column = setup.columns - 1 - setup.columns / 100
        return Result(
            heights: heights, speeds: (0..<setup.rows).map { velocity[$0 * setup.columns + column] }, energies: (0..<setup.rows).map { energy[$0 * setup.columns + column] })
    }

    func caseFiles() -> FoamCase {
        var files = FoamCase()
        let wind = setup.wind, (length, height) = (setup.length, setup.height)
        func text(_ value: Double) -> String { String(format: "%.10g", value) }
        files.add("system/blockMeshDict", """
            scale 1;
            vertices ((0 0 0) (\(length) 0 0) (\(length) 1 0) (0 1 0) (0 0 \(height)) (\(length) 0 \(height)) (\(length) 1 \(height)) (0 1 \(height)));
            blocks (hex (0 1 2 3 4 5 6 7) (\(setup.columns) 1 \(setup.rows)) simpleGrading (1 1 \(text(pow(growth, Double(setup.rows - 1))))));
            boundary
            (
                inlet { type patch; faces ((0 4 7 3)); }
                outlet { type patch; faces ((1 2 6 5)); }
                ground { type wall; faces ((0 3 2 1)); }
                top { type patch; faces ((4 5 6 7)); }
                sides { type empty; faces ((0 1 5 4) (3 7 6 2)); }
            );
            """)
        files.add("system/controlDict", FoamIncompressible.control(iterations: setup.iterations, more: "libs (atmosphericModels);"))
        files.add("system/fvSchemes", FoamIncompressible.schemes)
        files.add("system/fvSolution", FoamIncompressible.solution(gently: false))
        files.add("constant/transportProperties", "transportModel Newtonian;\nnu \(FoamDisk.viscosity);")
        files.add("constant/turbulenceProperties", "simulationType RAS;\nRAS { RASModel kEpsilon; turbulence on; printCoeffs on; kEpsilonCoeffs { Cmu \(WindProfile.cMu); C1 1.44; C2 1.92; sigmaEps 1.11; } }")
        let profile = "flowDir (1 0 0); zDir (0 0 1); Uref \(text(wind.speed)); Zref \(text(wind.height)); z0 uniform \(text(wind.roughness)); d uniform 0; kappa \(WindProfile.kappa); Cmu \(WindProfile.cMu);"
        let (energy, dissipation) = (text(wind.energy), text(wind.dissipation(at: wind.height)))
        files.add("0/U", kind: "volVectorField", """
            dimensions [0 1 -1 0 0 0 0];
            internalField uniform (\(text(wind.speed)) 0 0);
            boundaryField
            {
                inlet { type atmBoundaryLayerInletVelocity; \(profile) value uniform (0 0 0); }
                outlet { type inletOutlet; inletValue uniform (0 0 0); value uniform (0 0 0); }
                ground { type noSlip; }
                top { type fixedShearStress; tau (\(text(wind.friction * wind.friction)) 0 0); value uniform (0 0 0); }
                sides { type empty; }
            }
            """)
        files.add("0/p", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform 0;
            boundaryField { inlet { type zeroGradient; } outlet { type fixedValue; value uniform 0; } ground { type zeroGradient; } top { type zeroGradient; } sides { type empty; } }
            """)
        files.add("0/k", kind: "volScalarField", """
            dimensions [0 2 -2 0 0 0 0];
            internalField uniform \(energy);
            boundaryField
            {
                inlet { type atmBoundaryLayerInletK; \(profile) value uniform 0; }
                outlet { type inletOutlet; inletValue uniform \(energy); value uniform \(energy); }
                ground { type kqRWallFunction; value uniform 0; }
                top { type zeroGradient; }
                sides { type empty; }
            }
            """)
        files.add("0/epsilon", kind: "volScalarField", """
            dimensions [0 2 -3 0 0 0 0];
            internalField uniform \(dissipation);
            boundaryField
            {
                inlet { type atmBoundaryLayerInletEpsilon; \(profile) value uniform 0; }
                outlet { type inletOutlet; inletValue uniform \(dissipation); value uniform \(dissipation); }
                ground { type epsilonWallFunction; Cmu \(WindProfile.cMu); kappa \(WindProfile.kappa); value uniform \(dissipation); }
                top { type zeroGradient; }
                sides { type empty; }
            }
            """)
        files.add("0/nut", kind: "volScalarField", """
            dimensions [0 2 -1 0 0 0 0];
            internalField uniform 0;
            boundaryField
            {
                inlet { type calculated; value uniform 0; }
                outlet { type calculated; value uniform 0; }
                ground { type atmNutkWallFunction; kappa \(WindProfile.kappa); Cmu \(WindProfile.cMu); z0 uniform \(text(wind.roughness)); value uniform 0; }
                top { type calculated; value uniform 0; }
                sides { type empty; }
            }
            """)
        return files
    }
}
