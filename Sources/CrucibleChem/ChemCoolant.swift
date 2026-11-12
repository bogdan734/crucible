import Foundation

/// Water, or water with a glycol in it by volume: its properties at 25 °C by simple mixing rules, how well it takes heat off a wall in
/// a channel (Dittus and Boelter), and where it freezes and boils.
public struct ChemCoolant: Equatable, Sendable {
    public enum Glycol: String, CaseIterable, Sendable { case ethylene, propylene }

    public var glycol: Glycol
    /// The glycol's share by volume, 0 to 0.6.
    public var share: Double

    public init(glycol: Glycol, share: Double) {
        self.glycol = glycol
        self.share = share
    }

    /// Freezing and boiling points at one atmosphere, °C, at shares of 0, 10, 20 … 60 % by volume: MEGlobal's and Dow's tables, as
    /// remembered: не проверено.
    private var freezingTable: [Double] {
        switch glycol {
        case .ethylene: [0, -3.4, -7.9, -14.0, -22.3, -33.8, -48.3]
        case .propylene: [0, -3.3, -7.1, -12.7, -21.1, -33.5, -51.1]
        }
    }

    private var boilingTable: [Double] {
        switch glycol {
        case .ethylene: [100, 100.6, 101.1, 102.2, 104.4, 107.2, 110.0]
        case .propylene: [100, 100.3, 100.6, 101.1, 102.2, 104.4, 106.1]
        }
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    private func checked() throws(Problem) {
        guard share >= 0, share <= 0.6 else { throw Problem("the glycol's share must be 0 to 60 % by volume: past that the tables stop") }
    }

    private func read(_ table: [Double]) throws(Problem) -> Double {
        try checked()
        let place = share * 10, index = min(Int(place), table.count - 2)
        return 273.15 + table[index] + (table[index + 1] - table[index]) * (place - Double(index))
    }

    /// K.
    public func freezing() throws(Problem) -> Double { try read(freezingTable) }

    /// K at one atmosphere; a pressure cap raises it.
    public func boiling() throws(Problem) -> Double { try read(boilingTable) }

    private func substances() throws(Problem) -> (water: ChemLiquid, glycol: ChemLiquid) {
        let name = glycol == .ethylene ? "C2H6O2" : "C3H8O2"
        guard let water = ChemSubstances.named("H2O")?.liquid, let other = ChemSubstances.named(name)?.liquid else { throw Problem("the table lacks water or \(name)") }
        return (water, other)
    }

    /// The glycol's viscosity at 100 °C, Pa·s, to carry its value at 25 °C to other temperatures by Andrade's law, ln μ = a + b/T:
    /// coolant makers' tables, as remembered: не проверено.
    private var glycolViscosityAtBoiling: Double {
        switch glycol {
        case .ethylene: 1.99e-3
        case .propylene: 2.75e-3
        }
    }

    /// Density kg/m³ (volumes add), heat capacity J/(kg·K) and conductivity W/(m·K) by mass, all at 25 °C; viscosity Pa·s at
    /// `temperature` (K), water's by Vogel's fit, μ = 2.414e-5 · 10^(247.8/(T − 140)), the glycol's by Andrade's law through 25 and
    /// 100 °C, the two by the log of it weighed by mass. Rough rules: water and glycol do not mix ideally.
    public func properties(at temperature: Double) throws(Problem) -> (density: Double, heatCapacity: Double, viscosity: Double, conductivity: Double) {
        try checked()
        let (water, other) = try substances()
        guard let glycolViscosity = other.viscosity, let (waterConduction, glycolConduction) = zip(water.conductivity, other.conductivity) else {
            throw Problem("the table lacks the viscosity or conductivity of the coolant's parts")
        }
        let waterNow = 2.414e-5 * pow(10, 247.8 / (temperature - 140))
        let slope = log(glycolViscosityAtBoiling / glycolViscosity) / (1 / 373.15 - 1 / 298.15)
        let glycolNow = glycolViscosity * exp(slope * (1 / temperature - 1 / 298.15))
        let density = (1 - share) * water.density + share * other.density
        let byMass = share * other.density / density
        return (
            density, (1 - byMass) * water.heatCapacity + byMass * other.heatCapacity, exp((1 - byMass) * log(waterNow) + byMass * log(glycolNow)),
            (1 - byMass) * waterConduction + byMass * glycolConduction
        )
    }

    /// The film coefficient, W/(m²·K), in a channel of `diameter` (m) at `speed` (m/s), the coolant at `temperature` (K):
    /// Nu = 0.023 Re^0.8 Pr^0.4, for turbulent flow only.
    public func filmCoefficient(speed: Double, diameter: Double, temperature: Double) throws(Problem) -> (coefficient: Double, reynolds: Double) {
        let (density, heat, viscosity, conductivity) = try properties(at: temperature)
        let reynolds = density * speed * diameter / viscosity, prandtl = heat * viscosity / conductivity
        guard reynolds >= 1e4 else {
            throw Problem(String(format: "Dittus and Boelter hold for turbulent flow, a Reynolds number above 10 000; here it is %.0f", reynolds))
        }
        return (0.023 * pow(reynolds, 0.8) * pow(prandtl, 0.4) * conductivity / diameter, reynolds)
    }
}

private func zip(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b else { return nil }
    return (a, b)
}
