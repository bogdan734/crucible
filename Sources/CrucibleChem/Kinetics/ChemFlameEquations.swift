import Foundation

/// The equations of a flame that stands still while the gas runs through it: steady, one-dimensional, at constant pressure, with
/// the species and the energy carried by the flow and diffused by mixture-averaged transport, as Kee, Coltrin and Glarborg write
/// them (Chemically Reacting Flow, 2003, ch. 16) and Cantera's free flame discretises them. At each grid point the unknowns are the
/// temperature, the mass fractions and the mass flux ṁ = ρu, which continuity makes the same everywhere: its value is what the
/// flame speed is, and what holds the flame in place is one point whose temperature is fixed. Convection is upwind, diffusion
/// central on the grid's midpoints, where the transport is worked from the mean of the two points. The species rows are
/// (W_k ω̇_k − ṁ dY_k/dz − dj_k/dz) / ρ, the energy row (−ṁ c_p dT/dz + d(λ dT/dz)/dz − Σ h_k ω̇_k − Σ j_k c_pk/W_k dT/dz) / (ρ c_p).
struct ChemFlameEquations: Sendable {
    /// What one point's temperature and composition alone decide.
    struct Point: Sendable {
        let temperature: Double
        /// kg/m³ and J/(kg K) of the mixture.
        let density: Double, heatCapacity: Double
        /// The mass fractions, and the mole fractions that follow from them.
        let massFractions: [Double], moleFractions: [Double]
        /// J/(kg K) of each species, J/kmol of each, and kmol/(m³ s) each is made at.
        let heatCapacities: [Double], enthalpies: [Double], production: [Double]
    }

    /// What the interval between two points needs of the transport, worked at their mean: W/(m K), and for each species
    /// ρ D_k W_k / W̄, the factor of its mole fraction's gradient in its mass flux.
    struct Midpoint: Sendable {
        let conductivity: Double
        let coefficients: [Double]
    }

    struct Properties: Sendable {
        var points: [Point]
        var midpoints: [Midpoint]
    }

    /// What holds the flame still: the point `pinned` whose temperature is `temperature`. With the temperatures `held` instead, they
    /// are the profile given and the point holds the mass flux, which leaves the species to be found for a temperature.
    struct Regime: Sendable {
        var pinned: Int
        var temperature: Double
        var held: (temperatures: [Double], massFlux: Double)?
    }

    /// A step in time of backward Euler: the rows of the temperature and the species lose `rate` times the change since `previous`.
    struct Transient: Sendable {
        let rate: Double
        let previous: [Double]
    }

    let kinetics: ChemKinetics, transport: ChemTransport
    /// Pa.
    let pressure: Double
    /// The unburned gas: temperature, K, and mass fractions.
    let inlet: (temperature: Double, massFractions: [Double])
    let species: Int
    /// kg/kmol of each species.
    let weights: [Double]
    /// The unknowns at each point: temperature, the mass fractions, the mass flux.
    var block: Int { species + 2 }
    private let thermo: [NASA7]

    init(_ kinetics: ChemKinetics, _ transport: ChemTransport, pressure: Double, inlet: (temperature: Double, massFractions: [Double])) {
        (self.kinetics, self.transport, self.pressure, self.inlet) = (kinetics, transport, pressure, inlet)
        species = kinetics.mechanism.species.count
        weights = kinetics.mechanism.molarMasses
        thermo = kinetics.mechanism.species.map(\.thermo)
    }

    /// The properties of the points of `x` on `grid` and of the intervals between them.
    func properties(_ x: [Double], _ grid: [Double]) throws(ChemError) -> Properties {
        var points: [Point] = []
        for j in grid.indices { points.append(try point(temperature: x[j * block], massFractions: x[(j * block + 1)..<(j * block + 1 + species)])) }
        var midpoints: [Midpoint] = []
        for j in 0..<(grid.count - 1) { midpoints.append(try midpoint(points[j], points[j + 1])) }
        return Properties(points: points, midpoints: midpoints)
    }

    /// The residual of all rows, the rows of a point together: the energy, the species, then continuity or the pin.
    func residual(_ x: [Double], _ grid: [Double], _ properties: Properties, _ regime: Regime, _ transient: Transient?) -> [Double] {
        var rows: [Double] = []
        rows.reserveCapacity(x.count)
        for j in grid.indices { rows += self.rows(j, x, grid, properties.points, properties.midpoints, regime) }
        if let transient {
            for j in 1..<(grid.count - 1) {
                for c in 0...species { rows[j * block + c] -= transient.rate * (x[j * block + c] - transient.previous[j * block + c]) }
            }
        }
        return rows
    }

    /// The Jacobian of the residual by differences, the transport kept as it is at `x`, as Cantera keeps it: it moves the way to the
    /// solution, not the solution. A change at a point changes the rows of its two neighbours and its own, so the Jacobian is block
    /// tridiagonal.
    func jacobian(_ x: [Double], _ grid: [Double], _ properties: Properties, _ regime: Regime) throws(ChemError) -> ChemBlockTridiagonal {
        let n = grid.count
        let base = residual(x, grid, properties, regime, nil)
        var system = ChemBlockTridiagonal(count: n, size: block)
        var moved = x, points = properties.points
        for j in 0..<n {
            for c in 0..<block {
                let saved = x[j * block + c]
                let step = 1e-7 * max(abs(saved), c == 0 ? 1 : c == species + 1 ? 1e-3 : 1e-8)
                moved[j * block + c] = saved + step
                if c <= species { points[j] = try point(temperature: moved[j * block], massFractions: moved[(j * block + 1)..<(j * block + 1 + species)]) }
                for i in max(j - 1, 0)...min(j + 1, n - 1) {
                    let changed = rows(i, moved, grid, points, properties.midpoints, regime)
                    for r in 0..<block {
                        let slope = (changed[r] - base[i * block + r]) / step
                        if slope != 0 { system.set(slope, blockRow: i, row: r, blockColumn: j, column: c) }
                    }
                }
                moved[j * block + c] = saved
                points[j] = properties.points[j]
            }
        }
        return system
    }

    /// The temperature, the mass fractions and the properties of the mixture at one point.
    func point(temperature: Double, massFractions raw: ArraySlice<Double>) throws(ChemError) -> Point {
        let y = Array(raw), (mean, x) = composition(y)
        let production = try kinetics.netProduction(temperature: temperature, pressure: pressure, moleFractions: x)
        var (capacities, enthalpies, heat) = ([Double](repeating: 0, count: species), [Double](repeating: 0, count: species), 0.0)
        for k in 0..<species {
            capacities[k] = 1000 * (try thermo[k].heatCapacity(temperature)) / weights[k]
            enthalpies[k] = 1000 * (try thermo[k].enthalpy(temperature))
            heat += y[k] * capacities[k]
        }
        return Point(
            temperature: temperature, density: pressure * mean / (ChemKinetics.gasConstant * temperature), heatCapacity: heat, massFractions: y, moleFractions: x,
            heatCapacities: capacities, enthalpies: enthalpies, production: production)
    }

    /// kg/kmol of the mixture of mass fractions `y`, and its mole fractions.
    private func composition(_ y: [Double]) -> (meanWeight: Double, moleFractions: [Double]) {
        var inverse = 0.0
        for k in 0..<species { inverse += y[k] / weights[k] }
        return (1 / inverse, (0..<species).map { y[$0] / weights[$0] / inverse })
    }

    /// The transport between two points, at their mean temperature and mass fractions.
    private func midpoint(_ a: Point, _ b: Point) throws(ChemError) -> Midpoint {
        let temperature = 0.5 * (a.temperature + b.temperature)
        let (mean, x) = composition((0..<species).map { 0.5 * (a.massFractions[$0] + b.massFractions[$0]) })
        let conductivity = try transport.conductivity(temperature: temperature, moleFractions: x)
        let diffusion = transport.diffusion(temperature: temperature, pressure: pressure, moleFractions: x)
        let density = pressure * mean / (ChemKinetics.gasConstant * temperature)
        return Midpoint(conductivity: conductivity, coefficients: (0..<species).map { density * diffusion[$0] * weights[$0] / mean })
    }

    /// The residual rows of point `j`.
    private func rows(_ j: Int, _ x: [Double], _ grid: [Double], _ points: [Point], _ midpoints: [Midpoint], _ regime: Regime) -> [Double] {
        var rows = [Double](repeating: 0, count: block)
        let base = j * block, flux = species + 1, n = grid.count
        // Continuity, that ṁ is the same all along: upstream of the pinned point each row says so of its point and the next,
        // downstream of it of its point and the one before; at the pinned point, the pin.
        if j == regime.pinned {
            rows[flux] = regime.held.map { x[base + flux] - $0.massFlux } ?? x[base] - regime.temperature
        } else if j < regime.pinned {
            rows[flux] = x[base + block + flux] - x[base + flux]
        } else {
            rows[flux] = x[base + flux] - x[base - block + flux]
        }
        if let held = regime.held { rows[0] = x[base] - held.temperatures[j] }
        if j == 0 {
            if regime.held == nil { rows[0] = x[base] - inlet.temperature }
            for k in 0..<species { rows[1 + k] = x[base + 1 + k] - inlet.massFractions[k] }
        } else if j == n - 1 {
            if regime.held == nil { rows[0] = x[base] - x[base - block] }
            for k in 0..<species { rows[1 + k] = x[base + 1 + k] - x[base - block + 1 + k] }
        } else {
            let point = points[j]
            let (before, after) = (grid[j] - grid[j - 1], grid[j + 1] - grid[j]), centre = 0.5 * (grid[j + 1] - grid[j - 1])
            let (inFlux, outFlux) = (fluxes(points[j - 1], point, midpoints[j - 1], before), fluxes(point, points[j + 1], midpoints[j], after))
            let massFlux = x[base + flux]
            var (release, carried) = (0.0, 0.0)
            for k in 0..<species {
                rows[1 + k] = (weights[k] * point.production[k] - massFlux * (x[base + 1 + k] - x[base - block + 1 + k]) / before - (outFlux[k] - inFlux[k]) / centre) / point.density
                release += point.enthalpies[k] * point.production[k]
                carried += 0.5 * (inFlux[k] + outFlux[k]) * point.heatCapacities[k]
            }
            if regime.held == nil {
                let slope = (x[base] - x[base - block]) / before
                let conduction = (midpoints[j].conductivity * (x[base + block] - x[base]) / after - midpoints[j - 1].conductivity * (x[base] - x[base - block]) / before) / centre
                rows[0] = (-massFlux * point.heatCapacity * slope + conduction - release - carried * slope) / (point.density * point.heatCapacity)
            }
        }
        return rows
    }

    /// kg/(m² s) of each species through the interval from `a` to `b` of width `width`: the diffusion of its mole fraction, and the
    /// share of the sum of those that makes the species carry no mass between them.
    private func fluxes(_ a: Point, _ b: Point, _ midpoint: Midpoint, _ width: Double) -> [Double] {
        var flux = [Double](repeating: 0, count: species)
        var sum = 0.0
        for k in 0..<species {
            flux[k] = -midpoint.coefficients[k] * (b.moleFractions[k] - a.moleFractions[k]) / width
            sum += flux[k]
        }
        for k in 0..<species { flux[k] -= sum * 0.5 * (a.massFractions[k] + b.massFractions[k]) }
        return flux
    }
}
