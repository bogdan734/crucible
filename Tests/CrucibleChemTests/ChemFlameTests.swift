import Foundation
import Testing

@testable import CrucibleChem

/// A freely propagating flame of methane and air in GRI-Mech 3.0 against Cantera's, which has the same equations on a grid of its
/// own: the equations balanced on its flame, the speed and the burned temperature it finds, and what the flame must keep.
@Suite(.serialized) struct ChemFlameTests {
    private struct Ruler: Decodable {
        struct Speed: Decodable {
            let equivalence: Double, speed: Double, burnedTemperature: Double
        }

        struct Condition: Decodable {
            let label: String, fuel: String, equivalence: Double, temperature: Double, pressure: Double, speed: Double
        }

        struct Profile: Decodable {
            let temperature: Double, pressure: Double, massFlux: Double
            let massFractions: [String: [Double]]
            let grid: [Double], temperatures: [Double]
        }

        let speeds: [Speed]
        let conditions: [Condition]
        let profile: Profile
    }

    private static func ruler() throws -> Ruler {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Ruler.self, from: Data(contentsOf: root.appending(path: "Validation/refs/cantera_flames.json")))
    }

    /// The mole fractions of a fuel of the mechanism burnt with air, O2 and N2 as 1 to 3.76, at the equivalence ratio, in the mechanism's
    /// order: a carbon takes an O2 and four hydrogens one.
    private static func airAnd(_ fuel: String, _ equivalence: Double) -> [Double] {
        let species = ChemMechanism.gri30.species
        var x = [Double](repeating: 0, count: species.count)
        let k = species.firstIndex { $0.name == fuel }!
        let oxygen = (species[k].formula[.C] ?? 0) + (species[k].formula[.H] ?? 0) / 4
        x[k] = 1
        x[species.firstIndex { $0.name == "O2" }!] = oxygen / equivalence
        x[species.firstIndex { $0.name == "N2" }!] = 3.76 * oxygen / equivalence
        return x
    }

    private static func flame(_ equivalence: Double, temperature: Double = 300) -> ChemFlame {
        ChemFlame(ChemKinetics(.gri30), ChemTransport(.gri30), pressure: 101_325, temperature: temperature, moleFractions: airAnd("CH4", equivalence))
    }

    private static func solution(_ flame: ChemFlame) -> Result<ChemFlame.Solution, ChemError> {
        do { return .success(try flame.solve()) } catch { return .failure(error) }
    }

    // Each flame is solved once, however many tests ask for it, and the tests that do not share one are solved side by side.
    private static let lean = solution(flame(0.7)), stoichiometric = solution(flame(1.0)), rich = solution(flame(1.4))
    private static let stoichiometricOnAFinerGrid: Result<ChemFlame.Solution, ChemError> = {
        var finer = flame(1.0)
        (finer.refinement.slope, finer.refinement.curve) = (0.02, 0.04)
        return solution(finer)
    }()

    /// J/kg of the mixture of mass fractions `y` at `temperature`.
    private static func enthalpy(_ temperature: Double, _ y: [Double]) throws -> Double {
        let mechanism = ChemMechanism.gri30, weights = mechanism.molarMasses
        var total = 0.0
        for (k, species) in mechanism.species.enumerated() { total += y[k] / weights[k] * 1000 * (try species.thermo.enthalpy(temperature)) }
        return total
    }

    /// kg of the element in a kg of the mixture of mass fractions `y`.
    private static func share(of element: ChemElement, _ y: [Double]) -> Double {
        let mechanism = ChemMechanism.gri30, weights = mechanism.molarMasses
        var total = 0.0
        for (k, species) in mechanism.species.enumerated() { total += y[k] * (species.formula[element] ?? 0) * element.atomicMass * 1000 / weights[k] }
        return total
    }

    private func expectCanteras(_ result: Result<ChemFlame.Solution, ChemError>, equivalence: Double) throws {
        let solution = try result.get(), wanted = try #require(Self.ruler().speeds.first { $0.equivalence == equivalence })
        // On the grid its criteria make, the speed is within half a per cent of Cantera's on one refined until it stopped moving.
        #expect(abs(solution.speed / wanted.speed - 1) < 0.01, "\(solution.speed) m/s against \(wanted.speed)")
        #expect(abs(solution.temperatures.last! - wanted.burnedTemperature) < 5, "\(solution.temperatures.last!) K against \(wanted.burnedTemperature)")
    }

    @Test func theEquationsBalanceOnCanterasFlame() throws {
        // Its flame, 196 points of it, put into the equations: each row, in the units of the greatest convection of its unknown, is
        // within the grids' difference from nothing.
        let ruler = try Self.ruler().profile
        let names = ChemMechanism.gri30.species.map(\.name), weights = ChemMechanism.gri30.molarMasses
        let flame = Self.flame(1.0)
        let masses = zip(flame.moleFractions, weights).map(*), total = masses.reduce(0, +)
        let equations = ChemFlameEquations(flame.kinetics, flame.transport, pressure: ruler.pressure, inlet: (ruler.temperature, masses.map { $0 / total }))
        let (n, b) = (ruler.grid.count, equations.block)
        var x: [Double] = []
        for j in 0..<n {
            x.append(ruler.temperatures[j])
            for name in names { x.append(ruler.massFractions[name]![j]) }
            x.append(ruler.massFlux)
        }
        let properties = try equations.properties(x, ruler.grid)
        let residual = equations.residual(x, ruler.grid, properties, ChemFlameEquations.Regime(pinned: n / 3, temperature: 0, held: nil), nil)
        for name in ["T", "CH4", "O2", "H2O", "CO2", "CO", "H2", "OH", "H", "O", "CH3", "N2", "NO"] {
            let c = name == "T" ? 0 : names.firstIndex(of: name)! + 1
            var (scale, worst) = (0.0, 0.0)
            for j in 1..<(n - 1) {
                scale = max(scale, abs(ruler.massFlux * (x[j * b + c] - x[(j - 1) * b + c]) / (ruler.grid[j] - ruler.grid[j - 1]) / properties.points[j].density))
                worst = max(worst, abs(residual[j * b + c]))
            }
            #expect(worst < 0.02 * scale, "\(name): \(worst) against a convection of \(scale)")
        }
    }

    @Test func aLeanFlameRunsAtCanterasSpeed() throws { try expectCanteras(Self.lean, equivalence: 0.7) }

    @Test func aStoichiometricFlameRunsAtCanterasSpeed() throws { try expectCanteras(Self.stoichiometric, equivalence: 1.0) }

    @Test func aRichFlameRunsAtCanterasSpeed() throws { try expectCanteras(Self.rich, equivalence: 1.4) }

    @Test(arguments: ["CH4 5 atm", "CH4 400 K", "H2"])
    func aFlameOffTheBaseConditionsRunsAtCanterasSpeed(label: String) throws {
        // Methane at five atmospheres, methane preheated to 400 K, hydrogen: the pressure, the temperature and the fuel changed one at a time.
        let wanted = try #require(Self.ruler().conditions.first { $0.label == label })
        let flame = ChemFlame(ChemKinetics(.gri30), ChemTransport(.gri30), pressure: wanted.pressure, temperature: wanted.temperature, moleFractions: Self.airAnd(wanted.fuel, wanted.equivalence))
        let speed = try flame.solve().speed
        #expect(abs(speed / wanted.speed - 1) < 0.01, "\(label): \(speed) m/s against \(wanted.speed)")
    }

    @Test func theStoichiometricSpeedIsAmongTheMeasuredOnes() throws {
        // Measured at 1 atm and 298 K: 34.1 ± 0.3 cm/s in spherical flames, 36 ± 1.7 cm/s as the targets of the FFCM-1 mechanism take it
        // from counterflow flames; GRI-Mech 3.0 runs a little above them, so the band is the measured one with a tenth to spare.
        let speed = try Self.stoichiometric.get().speed
        #expect(speed > 0.33 && speed < 0.40, "\(speed) m/s")
    }

    @Test func aFinerGridMovesTheSpeedByLessThanAPerCent() throws {
        let fine = try Self.stoichiometricOnAFinerGrid.get(), coarse = try Self.stoichiometric.get()
        #expect(fine.grid.count > coarse.grid.count)
        #expect(abs(fine.speed / coarse.speed - 1) < 0.01, "\(coarse.speed) on \(coarse.grid.count) points, \(fine.speed) on \(fine.grid.count)")
    }

    @Test func theBurnedGasHoldsTheEnthalpyAndTheAtomsOfTheUnburned() throws {
        let weights = ChemMechanism.gri30.molarMasses, solution = try Self.stoichiometric.get()
        let masses = zip(Self.flame(1.0).moleFractions, weights).map(*), unburned = masses.map { $0 / masses.reduce(0, +) }
        let burned = solution.massFractions.last!
        // The unburned gas's enthalpy is held to a few kelvin of the burned gas's heat capacity, its atoms to a per cent.
        #expect(abs(try Self.enthalpy(solution.temperatures.last!, burned) - Self.enthalpy(300, unburned)) < 5000)
        for element in [ChemElement.C, .H, .O, .N] {
            #expect(abs(Self.share(of: element, burned) / Self.share(of: element, unburned) - 1) < 0.01, "\(element)")
        }
        for y in solution.massFractions { #expect(abs(y.reduce(0, +) - 1) < 1e-6 && y.min()! > -1e-6) }
        #expect(solution.temperatures.first == 300 && solution.temperatures.last! > 2200)
    }

    @Test func aGasColderThanTheFitsAreMadeForIsRefused() {
        #expect(throws: ChemError.self) { try Self.flame(1.0, temperature: 250).solve() }
    }
}
