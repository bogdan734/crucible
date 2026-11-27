import CrucibleGPU
import Foundation

/// One number checked against its reference.
public struct ValidationResult: Sendable {
    public enum Rule: Sendable {
        /// |value / reference - 1| ≤ tolerance.
        case relative(Double)
        /// |value - reference| ≤ tolerance.
        case absolute(Double)
        /// value ≥ reference.
        case atLeast
    }

    public let name: String
    public let value: Double
    public let reference: Double
    public let rule: Rule

    public init(_ name: String, value: Double, reference: Double, rule: Rule) {
        self.name = name
        self.value = value
        self.reference = reference
        self.rule = rule
    }

    public var passed: Bool {
        guard value.isFinite else { return false }
        switch rule {
        case .relative(let tolerance): return abs(value / reference - 1) <= tolerance
        case .absolute(let tolerance): return abs(value - reference) <= tolerance
        case .atLeast: return value >= reference
        }
    }
}

public struct ValidationContext: Sendable {
    public let gpu: GPUContext
    /// Folder with the reference JSON files.
    public let references: URL

    public init(gpu: GPUContext, references: URL) {
        self.gpu = gpu
        self.references = references
    }

    func reference(_ file: String) throws -> [String: Any] {
        let data = try Data(contentsOf: references.appendingPathComponent(file))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LBMError.gpu("\(file) is not a JSON object")
        }
        return object
    }

    func solver(_ grid: GridSize, _ storage: Storage, _ settings: FlowSettings) throws -> LBMSolver {
        var budget = gpu.defaultBudget()
        return try LBMSolver(context: gpu, grid: grid, storage: storage, settings: settings, budget: &budget)
    }
}

public struct ValidationCase: Sendable {
    public let name: String
    public let run: @Sendable (ValidationContext) async throws -> [ValidationResult]
}

public enum ValidationSuite: String, CaseIterable, Sendable {
    /// `accuracy` holds the hardest small cases; `shapes` the S2 gates in minutes; `walls` the turbulent channel of
    /// the wall model; `ahmed-fine` the Ahmed body at the fine and reference fidelities, which take hours; `foam` the same
    /// checks on OpenFOAM (S7b), hours; `foam-airfoil` only its NACA 0012, an hour; `foam-fluids` the heated cavity, the power-law
    /// fluid, the collapsing water column, the channel heated through its wall and the heated ball, alone and in the tunnel, in air and in water, and the braked tank, on OpenFOAM (S8), minutes;
    /// `foam-heat` the heated ball in turbulent air at Re 10 000 and 50 000 against measurements, an hour or more each; `foam-gas` the
    /// supersonic checks on OpenFOAM's rhoCentralFoam against the exact relations (S15), minutes; `foam-wind` the wind and what makes
    /// it, on OpenFOAM against the formulas (S18), minutes; `study` the fast models (S13) against our own solvers, minutes.
    case quick, full, perf, accuracy, shapes, walls, foam
    case ahmedFine = "ahmed-fine"
    case foamAirfoil = "foam-airfoil"
    case foamFluids = "foam-fluids"
    case foamHeat = "foam-heat"
    case foamGas = "foam-gas"
    case foamWind = "foam-wind"
    case study
    case screening

    /// The suite's cases whose name has `text` in it, whatever its case; all of them when none is given.
    public func cases(named text: String?) -> [ValidationCase] {
        guard let text else { return cases }
        return cases.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    public var cases: [ValidationCase] {
        switch self {
        case .quick: [FlowCases.poiseuille, FlowCases.couette, FlowCases.cavityRe100, FlowCases.cylinderRe20]
        case .full: [FlowCases.cylinderRe100, FlowCases.sphere(reynolds: 50), FlowCases.taylorGreen]
        case .perf: [FlowCases.throughput(size: 128), FlowCases.throughput(size: 256)]
        case .accuracy: [FlowCases.sphere(reynolds: 200)]
        case .shapes:
            [ShapeCases.naca0012]
                + [25, 35].flatMap { degrees in
                    [ShapeCases.ahmed(degrees: degrees, fidelity: .look, tolerance: 1), ShapeCases.ahmed(degrees: degrees, fidelity: .work, tolerance: 1)]
                }
        case .walls: [WallCases.channel]
        case .foam:
            [FoamCases.sphereRe100, FoamCases.naca0012(degrees: 0), FoamCases.naca0012(degrees: 10), FoamCases.naca0012(degrees: 15, dragTolerance: 0.25)]
                + [FoamCases.ahmed(degrees: 25, tolerance: 0.10), FoamCases.ahmed(degrees: 35, tolerance: 0.10)]
        case .foamAirfoil: [FoamCases.naca0012(degrees: 0), FoamCases.naca0012(degrees: 10), FoamCases.naca0012(degrees: 15, dragTolerance: 0.25)]
        case .foamFluids:
            [FoamCases.convection(rayleigh: 1e3, cells: 32), FoamCases.convection(rayleigh: 1e4, cells: 64), FoamCases.convection(rayleigh: 1e5, cells: 128)]
                + [FoamCases.convection(rayleigh: 1e6, cells: 128), FoamCases.powerLaw(index: 0.5, cells: 80), FoamCases.powerLaw(index: 1.5, cells: 80)]
                + [FoamCases.damBreak(cellsPerA: 20), FoamCases.heatedChannel(cellsAcross: 20), FoamCases.ballHeat(level: 4)]
                + [FoamCases.tunnelBallHeat, FoamCases.tunnelBallInWater, FoamCases.brakedTank(cells: 100)]
        case .foamHeat: [FoamCases.turbulentBallHeat(reynolds: 1e4), FoamCases.turbulentBallHeat(reynolds: 5e4)]
        case .foamGas:
            [GasCases.shockTube(cells: 400), GasCases.wedge(mach: 2, degrees: 10), GasCases.wedge(mach: 3, degrees: 20)]
                + [GasCases.nozzle(back: nil), GasCases.nozzle(back: 0.75), GasCases.cone(mach: 2, degrees: 10), GasCases.cone(mach: 3, degrees: 20)]
        case .foamWind: [WindCases.disk(loading: 1), WindCases.disk(loading: 3), WindCases.diskOfCubes, WindCases.fanCooledBall, WindCases.fanDuct(screen: 4), WindCases.fanDuct(screen: 0), WindCases.fetch, WindCases.galilean, WindCases.jet, WindCases.cubeInWind]
        case .study: [StudyCases.cantilever, StudyCases.tunnelBalls]
        case .screening: [StudyCases.screening]
        case .ahmedFine:
            [25, 35].flatMap { degrees in
                [ShapeCases.ahmed(degrees: degrees, fidelity: .fine, tolerance: 0.15), ShapeCases.ahmed(degrees: degrees, fidelity: .reference, tolerance: 0.15)]
            }
        }
    }
}
