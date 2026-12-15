import Foundation

/// A premixed flame propagating freely into unburned gas, one-dimensional and steady in the frame that moves with it: the
/// equations of `ChemFlameEquations` on a grid that grows where the profiles are steep, solved by Newton's method
/// (`ChemFlameNewton`). The unknown that the flame is for is the mass flux ṁ through it, which the equations fix once the
/// temperature is pinned at one point; ṁ over the density of the unburned gas is the laminar flame speed.
public struct ChemFlame: Sendable {
    public struct Solution: Sendable {
        /// m/s: the speed the unburned gas runs into the flame at.
        public let speed: Double
        /// kg/(m² s).
        public let massFlux: Double
        /// m from the unburned side, K, and each point's mass fractions in the mechanism's order.
        public let grid: [Double], temperatures: [Double], massFractions: [[Double]]
    }

    /// When a grid takes in another point, as Cantera's refine criteria say it: between two neighbours whose value differs by more
    /// than `slope` of its range over the grid, or whose slope differs from the next one's by more than `curve` of the range of the
    /// slopes, or where one interval is more than `ratio` times its neighbour. A component whose range is below `significance` is
    /// left out, and the grid does not grow beyond `points`.
    public struct Refinement: Sendable {
        public var ratio = 3.0, slope = 0.03, curve = 0.06
        public var significance = 1e-5
        public var points = 800

        public init() {}
    }

    public let kinetics: ChemKinetics, transport: ChemTransport
    /// Pa, K, and the mole fractions of the unburned gas in the mechanism's order.
    public let pressure: Double, temperature: Double, moleFractions: [Double]
    /// m: the length of the grid, the unburned side at 0.
    public var width = 0.03
    public var refinement = Refinement()

    public init(_ kinetics: ChemKinetics, _ transport: ChemTransport, pressure: Double, temperature: Double, moleFractions: [Double]) {
        (self.kinetics, self.transport, self.pressure, self.temperature) = (kinetics, transport, pressure, temperature)
        let total = moleFractions.reduce(0, +)
        self.moleFractions = moleFractions.map { $0 / total }
    }

    /// The flame's speed and structure.
    public func solve() throws(ChemError) -> Solution {
        let weights = kinetics.mechanism.molarMasses
        let masses = zip(moleFractions, weights).map(*), total = masses.reduce(0, +)
        let equations = ChemFlameEquations(kinetics, transport, pressure: pressure, inlet: (temperature, masses.map { $0 / total }))
        let newton = ChemFlameNewton(equations), block = equations.block
        let burned = try burned(weights)
        // The unburned gas's density, kg/m³, since its mean molar weight is the sum of the masses; a flux at a speed of 0.3 m/s starts.
        let density = pressure * total / (ChemKinetics.gasConstant * temperature), flux = 0.3 * density
        var grid = startingGrid()
        var x = profile(grid, burned: burned, flux: flux, equations)
        // First the temperature is held at the guess and the species and the flux are found for it; then it is let go.
        let held = Regime(pinned: pin(x, grid, burned.temperature, equations), temperature: 0, held: (grid.indices.map { x[$0 * block] }, flux))
        try newton.settle(&x, grid, held, farOff: true)
        var refined = false
        for _ in 0..<20 {
            let index = pin(x, grid, burned.temperature, equations)
            try newton.settle(&x, grid, Regime(pinned: index, temperature: x[index * block], held: nil), farOff: !refined)
            guard let finer = refinement.refined(grid, x, block: block) else { break }
            (grid, x) = finer
            refined = true
        }
        let massFlux = x[block - 1]
        return Solution(
            speed: massFlux / density, massFlux: massFlux, grid: grid,
            temperatures: grid.indices.map { x[$0 * block] }, massFractions: grid.indices.map { Array(x[($0 * block + 1)..<($0 * block + block - 1)]) })
    }

    private typealias Regime = ChemFlameEquations.Regime

    /// The temperature and the mass fractions the gas burns to at equilibrium with no heat lost.
    private func burned(_ weights: [Double]) throws(ChemError) -> (temperature: Double, massFractions: [Double]) {
        let species = kinetics.mechanism.species
        // The products of a burnt hydrocarbon, the main ones first: the equilibrium is found from a start that depends on the order.
        let products = ["CO2", "H2O", "N2", "O2", "CO", "H2", "OH", "H", "O", "NO", "N", "AR"].compactMap { name in
            species.first { $0.name == name }.map { ChemSubstance(name: name, aliases: [], formula: $0.formula, gas: $0.thermo, liquid: nil, source: kinetics.mechanism.source) }
        }
        var atoms: [ChemElement: Double] = [:]
        var enthalpy = 0.0
        for (k, share) in moleFractions.enumerated() where share > 0 {
            for (element, count) in species[k].formula { atoms[element, default: 0] += share * count }
            enthalpy += share * (try species[k].thermo.enthalpy(temperature))
        }
        let result = try ChemEquilibrium.adiabatic(atoms: atoms, enthalpy: enthalpy, pressure: pressure, products: products)
        let masses = species.indices.map { (result.moles[species[$0].name] ?? 0) * weights[$0] }, total = masses.reduce(0, +)
        return (result.temperature, masses.map { $0 / total })
    }

    /// Coarse over the whole width with a finer run of points where the flame is expected.
    private func startingGrid() -> [Double] {
        let centre = 0.3 * width
        let coarse = (0...30).map { width * Double($0) / 30 }
        let fine = (0...24).map { centre - 0.003 + 0.00025 * Double($0) }
        var grid: [Double] = []
        for z in (coarse + fine).sorted() where z >= 0 && z <= width && (grid.last.map { z - $0 > 1e-5 } ?? true) { grid.append(z) }
        return grid
    }

    /// A guess: the temperature and the mass fractions run from the unburned gas to the burned by a hyperbolic tangent.
    private func profile(_ grid: [Double], burned: (temperature: Double, massFractions: [Double]), flux: Double, _ equations: ChemFlameEquations) -> [Double] {
        let (centre, thickness) = (0.3 * width, width / 60), unburned = equations.inlet
        var x: [Double] = []
        for z in grid {
            let share = z == grid.first ? 0 : 0.5 * (1 + tanh((z - centre) / thickness))
            x.append(unburned.temperature + share * (burned.temperature - unburned.temperature))
            for k in 0..<equations.species { x.append(unburned.massFractions[k] + share * (burned.massFractions[k] - unburned.massFractions[k])) }
            x.append(flux)
        }
        return x
    }

    /// The point whose temperature is nearest a quarter of the way from the unburned gas to the burned.
    private func pin(_ x: [Double], _ grid: [Double], _ burnedTemperature: Double, _ equations: ChemFlameEquations) -> Int {
        let target = temperature + 0.25 * (burnedTemperature - temperature)
        return (1..<(grid.count - 1)).min { abs(x[$0 * equations.block] - target) < abs(x[$1 * equations.block] - target) } ?? 1
    }
}
