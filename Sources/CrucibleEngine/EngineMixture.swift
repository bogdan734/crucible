import CrucibleChem
import Foundation

/// Air and a fuel's vapour at `lambda`, with a share `residual` by mass of burnt gas left from the cycle before; it burns to the
/// equilibrium of the same atoms, which a table over temperature and pressure holds. The air may be moist, `vapour` of its molecules
/// water; λ is the dry air's, as the oxygen in it sets it. Without its fuel (`withoutFuel`) the fresh part is air alone: what an
/// engine that injects into the cylinder breathes.
public struct EngineMixture: EngineFluid {
    public let fuel: ChemFuel
    public let lambda: Double
    public let residual: Double
    /// kg of fuel in a kilogram of fresh air and fuel.
    public let fuelShare: Double
    /// Moles of each species in a kilogram of fresh air and fuel, in a kilogram of air, and in a kilogram of the residual gas.
    private let fueled: [(fit: NASA7, moles: Double)]
    private let air: [(fit: NASA7, moles: Double)]
    private let left: [(fit: NASA7, moles: Double)]
    private let table: EngineBurntTable
    private let carriesFuel: Bool

    public init(fuel: ChemFuel, lambda: Double, residual: Double, vapour: Double = 0) throws {
        self.fuel = fuel
        self.lambda = lambda
        self.residual = residual
        // Moist air per dry air by mass: the fuel goes by the dry part.
        let moist = ChemAir.molarMass(vapour: vapour) / ((1 - vapour) * ChemAir.molarMass)
        fuelShare = 1 / (1 + lambda * (try fuel.stoichiometricAirFuel()) * moist)
        var species: [(ChemSubstance, Double)] = []
        for (part, fraction) in zip(fuel.mixture.parts, try fuel.mixture.massFractions()) {
            species.append((part.substance, fuelShare * fraction / part.substance.molarMass))
        }
        let (parts, molar) = (ChemAir.parts(vapour: vapour), ChemAir.molarMass(vapour: vapour))
        let airMoles = (1 - fuelShare) / molar
        species += parts.map { ($0.substance, airMoles * $0.share) }
        air = parts.compactMap { part in part.substance.gas.map { (fit: $0, moles: part.share / molar) } }
        carriesFuel = true
        var atoms: [ChemElement: Double] = [:]
        for (substance, moles) in species {
            for (element, count) in substance.formula { atoms[element, default: 0] += moles * count }
        }
        table = try EngineBurntTable(atoms: atoms)
        // The residual is burnt gas cooled in the exhaust: its make-up near 1000 K, where little is dissociated.
        let burnt = try ChemEquilibrium.solve(atoms: atoms, species: ChemProducts.combustion, temperature: 1000, pressure: 1e5)
        fueled = species.compactMap { substance, moles in substance.gas.map { (fit: $0, moles: moles) } }
        left = burnt.compactMap { name, moles in ChemProducts.combustion.first { $0.name == name }?.gas.map { (fit: $0, moles: moles) } }
    }

    private init(_ other: EngineMixture, residual: Double, carriesFuel: Bool) {
        (fuel, lambda, fuelShare, fueled, air, left, table) = (other.fuel, other.lambda, other.fuelShare, other.fueled, other.air, other.left, other.table)
        self.residual = residual
        self.carriesFuel = carriesFuel
    }

    /// The same air and fuel with another share of residual gas, on the same table of burnt gas.
    public func with(residual: Double) -> EngineMixture { EngineMixture(self, residual: residual, carriesFuel: carriesFuel) }

    /// Air alone as the fresh part, the residual and the burnt gas as before.
    public func withoutFuel() -> EngineMixture { EngineMixture(self, residual: residual, carriesFuel: false) }

    /// J/kg of the fuel as a vapour at `temperature`, heats of formation included.
    func fuelEnthalpy(_ temperature: Double) throws -> Double {
        var enthalpy = 0.0
        for (part, fraction) in zip(fuel.mixture.parts, try fuel.mixture.massFractions()) {
            guard let fit = part.substance.gas else { throw ChemError.noGas(part.substance.name) }
            enthalpy += fraction / part.substance.molarMass * (try fit.enthalpy(temperature))
        }
        return enthalpy
    }

    public func unburnt(_ temperature: Double) throws -> EngineFluidState {
        var (enthalpy, heat, moles) = (0.0, 0.0, 0.0)
        for (part, share) in [(carriesFuel ? fueled : air, 1 - residual), (left, residual)] where share > 0 {
            for (fit, count) in part {
                enthalpy += share * count * (try fit.enthalpy(temperature))
                heat += share * count * (try fit.heatCapacity(temperature))
                moles += share * count
            }
        }
        let gas = moles * NASA7.gasConstant
        return EngineFluidState(energy: enthalpy - gas * temperature, heatCapacity: heat - gas, gasConstant: gas)
    }

    public func burnt(_ temperature: Double, pressure: Double) throws -> EngineFluidState { try table.state(temperature, pressure) }
}

/// The burnt gas of fixed atoms at equilibrium, per kilogram, on a grid of temperature (250 to 3500 K by 50) and of the log of
/// pressure (0.2 to 400 bar): read between the points along straight lines.
final class EngineBurntTable: Sendable {
    static let temperatures = Array(stride(from: 250.0, through: 3500, by: 50))
    static let pressures = (0..<8).map { 0.2e5 * pow(2000, Double($0) / 7) }

    /// [pressure][temperature].
    private let energy: [[Double]]
    private let gasConstant: [[Double]]

    init(atoms: [ChemElement: Double]) throws {
        var (energy, gasConstant) = ([[Double]](), [[Double]]())
        let fits = Dictionary(uniqueKeysWithValues: ChemProducts.combustion.compactMap { substance in substance.gas.map { (substance.name, $0) } })
        for pressure in Self.pressures {
            var guess: ChemEquilibrium.Guess?
            var (rowEnergy, rowGas) = ([Double](), [Double]())
            for temperature in Self.temperatures {
                let moles = try ChemEquilibrium.solve(atoms: atoms, species: ChemProducts.combustion, temperature: temperature, pressure: pressure, guess: &guess)
                var (enthalpy, total) = (0.0, 0.0)
                for (name, count) in moles {
                    guard let fit = fits[name] else { throw ChemError.noGas(name) }
                    enthalpy += count * (try fit.enthalpy(temperature))
                    total += count
                }
                rowEnergy.append(enthalpy - total * NASA7.gasConstant * temperature)
                rowGas.append(total * NASA7.gasConstant)
            }
            energy.append(rowEnergy)
            gasConstant.append(rowGas)
        }
        self.energy = energy
        self.gasConstant = gasConstant
    }

    func state(_ temperature: Double, _ pressure: Double) throws -> EngineFluidState {
        let (ts, ps) = (Self.temperatures, Self.pressures)
        guard temperature >= ts[0], temperature <= ts[ts.count - 1], pressure >= ps[0], pressure <= ps[ps.count - 1] else {
            throw EngineError.outOfTable(temperature: temperature, pressure: pressure)
        }
        let step = ts[1] - ts[0]
        let i = min(Int((temperature - ts[0]) / step), ts.count - 2), along = (temperature - ts[i]) / step
        let logs = (log(pressure / ps[0]) / log(ps[1] / ps[0]))
        let j = min(Int(logs), ps.count - 2), across = logs - Double(j)
        func read(_ grid: [[Double]], _ column: Int) -> Double { grid[j][column] * (1 - across) + grid[j + 1][column] * across }
        let (low, high) = (read(energy, i), read(energy, i + 1))
        return EngineFluidState(
            energy: low + (high - low) * along, heatCapacity: (high - low) / step,
            gasConstant: read(gasConstant, i) + (read(gasConstant, i + 1) - read(gasConstant, i)) * along)
    }
}
