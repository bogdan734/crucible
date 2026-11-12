import Foundation
import Testing

@testable import CrucibleChem

/// The burnt gas at chemical equilibrium: the least Gibbs energy that keeps the atoms, and the temperature a flame reaches, against
/// NASA CEA as `Validation/refs/adiabatic_flames.json` gives it.
@Suite struct ChemEquilibriumTests {
    private func substance(_ name: String) throws -> ChemSubstance { try #require(ChemSubstances.named(name), "\(name)") }

    private let atmosphere = 101_325.0

    /// Methane burnt with the oxygen it needs and the paper's nitrogen, 3.76 to each oxygen: atoms by element.
    private let methaneInAir: [ChemElement: Double] = [.C: 1, .H: 4, .O: 4, .N: 2 * 7.52]

    private func atoms(of moles: [String: Double]) throws -> [ChemElement: Double] {
        var atoms: [ChemElement: Double] = [:]
        for (name, count) in moles {
            for (element, number) in try substance(name).formula { atoms[element, default: 0] += count * number }
        }
        return atoms
    }

    @Test func theAtomsAreKept() throws {
        let moles = try ChemEquilibrium.solve(atoms: methaneInAir, species: ChemProducts.combustion, temperature: 2000, pressure: atmosphere)
        let kept = try atoms(of: moles)
        for (element, wanted) in methaneInAir {
            #expect(abs(kept[element, default: 0] - wanted) / wanted < 1e-10, "\(element): \(kept[element, default: 0])")
        }
        #expect(moles["Ar"] == nil, "no argon was given, so none is made")
    }

    @Test func leanAndRichMixturesSettleFromColdAtAnyTemperature() throws {
        // Methane at λ 0.7 to 2.5, from 250 to 3500 K and 0.2 to 400 bar, each started cold: the atoms are kept.
        for lambda in [0.7, 0.85, 1.2, 2.5] {
            let given: [ChemElement: Double] = [.C: 1, .H: 4, .O: 4 * lambda, .N: 7.52 * 2 * lambda]
            for temperature in [250.0, 300, 450, 800, 1500, 2500, 3500] {
                for pressure in [0.2e5, 1e5, 40e5, 400e5] {
                    let kept = try atoms(of: try ChemEquilibrium.solve(atoms: given, species: ChemProducts.combustion, temperature: temperature, pressure: pressure))
                    for (element, wanted) in given {
                        #expect(abs(kept[element, default: 0] / wanted - 1) < 1e-9, "λ \(lambda), \(temperature) K, \(pressure) Pa: \(element)")
                    }
                }
            }
        }
        // At 300 K the complete burn: lean, the oxygen left over, 2 (λ − 1) moles; rich, with neither methane nor soot in the set, the
        // water-gas shift takes carbon to CO2 and leaves hydrogen: of 3.4 oxygen atoms at λ 0.85, CO2 1, H2O 1.4, H2 0.6, short of
        // its constant near 10⁵ by the few micromoles of CO it keeps.
        let lean = try ChemEquilibrium.solve(atoms: [.C: 1, .H: 4, .O: 4.8, .N: 7.52 * 2.4], species: ChemProducts.combustion, temperature: 300, pressure: 1e5)
        #expect(abs(lean["O2", default: 0] - 0.4) < 1e-9 && abs(lean["CO2", default: 0] - 1) < 1e-9 && abs(lean["H2O", default: 0] - 2) < 1e-9, "\(lean)")
        let rich = try ChemEquilibrium.solve(atoms: [.C: 1, .H: 4, .O: 3.4, .N: 7.52 * 1.7], species: ChemProducts.combustion, temperature: 300, pressure: 1e5)
        #expect(abs(rich["CO2", default: 0] - 1) < 1e-4 && abs(rich["H2O", default: 0] - 1.4) < 1e-4 && abs(rich["H2", default: 0] - 0.6) < 1e-4, "\(rich)")
        #expect((1e-6...1e-5).contains(rich["CO", default: 0]), "\(rich)")
    }

    @Test func theStartIsTheColdGasWhateverOrderTheSpeciesComeIn() throws {
        // The species listed back to front: the search starts from the least Gibbs energy of the cold gas, not from the first species
        // that can make the atoms, and lands where it does in the usual order.
        for lambda in [0.7, 1.0, 1.5] {
            let given: [ChemElement: Double] = [.C: 1, .H: 4, .O: 4 * lambda, .N: 7.52 * 2 * lambda, .Ar: 0.09 * lambda]
            for temperature in [300.0, 1500, 3000] {
                let usual = try ChemEquilibrium.solve(atoms: given, species: ChemProducts.combustion, temperature: temperature, pressure: 1e5)
                let reversed = try ChemEquilibrium.solve(atoms: given, species: ChemProducts.combustion.reversed(), temperature: temperature, pressure: 1e5)
                for (name, moles) in usual where moles > 1e-9 {
                    #expect(abs(reversed[name, default: 0] / moles - 1) < 1e-6, "λ \(lambda), \(temperature) K: \(name)")
                }
            }
        }
    }

    @Test func coolProductsAreTheCompleteBurn() throws {
        let moles = try ChemEquilibrium.solve(atoms: methaneInAir, species: ChemProducts.combustion, temperature: 1000, pressure: atmosphere)
        let total = moles.values.reduce(0, +)
        #expect(abs(moles["CO2", default: 0] - 1) < 1e-6 && abs(moles["H2O", default: 0] - 2) < 1e-6 && abs(moles["N2", default: 0] - 7.52) < 1e-6, "\(moles)")
        #expect(moles["CO", default: 0] / total < 1e-6 && moles["NO", default: 0] / total < 1e-6 && moles["OH", default: 0] / total < 1e-6, "\(moles)")
        // Room temperature, where all but water is a trace far below rounding: hydrogen and oxygen give water and nothing else.
        let water = try ChemEquilibrium.solve(atoms: [.H: 2, .O: 1], species: ChemProducts.combustion, temperature: 300, pressure: atmosphere)
        #expect(abs(water["H2O", default: 0] - 1) < 1e-9, "\(water)")
    }

    @Test func dissociationFallsAsThePressureRises() throws {
        // Le Chatelier: 2 CO2 = 2 CO + O2 makes more moles, so pressing the gas keeps more of it whole.
        let oxygenFlame: [ChemElement: Double] = [.C: 1, .H: 4, .O: 4]
        let low = try ChemEquilibrium.solve(atoms: oxygenFlame, species: ChemProducts.combustion, temperature: 3000, pressure: 1e5)
        let high = try ChemEquilibrium.solve(atoms: oxygenFlame, species: ChemProducts.combustion, temperature: 3000, pressure: 50e5)
        #expect(low["CO", default: 0] > 2 * high["CO", default: 0] && low["OH", default: 0] > 2 * high["OH", default: 0], "\(low) against \(high)")
    }

    @Test func noShiftThatKeepsTheAtomsLowersTheGibbsEnergy() throws {
        let species = ChemProducts.combustion.filter { $0.name != "Ar" }
        let moles = try ChemEquilibrium.solve(atoms: methaneInAir, species: species, temperature: 2400, pressure: atmosphere)
        func gibbs(_ moles: [String: Double]) throws -> Double {
            let total = moles.values.reduce(0, +)
            return try moles.reduce(0) { sum, entry in
                let fit = try #require(try substance(entry.key).gas)
                return sum + entry.value * (try fit.gibbs(2400) / (NASA7.gasConstant * 2400) + log(entry.value / total * atmosphere / 1e5))
            }
        }
        let least = try gibbs(moles)
        // Reactions that keep the atoms: 2 CO2 = 2 CO + O2, 2 H2O = 2 H2 + O2, N2 + O2 = 2 NO, H2O = H + OH, O2 = 2 O.
        let shifts: [[String: Double]] = [["CO2": -2, "CO": 2, "O2": 1], ["H2O": -2, "H2": 2, "O2": 1], ["N2": -1, "O2": -1, "NO": 2], ["H2O": -1, "H": 1, "OH": 1], ["O2": -1, "O": 2]]
        for shift in shifts {
            for size in [1e-5, -1e-5] {
                let step = size * (shift.keys.compactMap { moles[$0] }.min() ?? 0)
                var moved = moles
                for (name, count) in shift { moved[name, default: 0] += count * step }
                #expect(try gibbs(moved) > least, "\(shift) by \(step)")
            }
        }
    }

    @Test func flamesReachTheTemperaturesOfNASACEA() throws {
        let methane = try substance("CH4"), hydrogen = try substance("H2"), oxygen = try substance("O2"), nitrogen = try substance("N2")
        func flame(_ fuel: ChemSubstance, _ fuelMoles: Double, nitrogen moles: Double) throws -> Double {
            let reactants = [ChemReactant(substance: fuel, moles: fuelMoles), ChemReactant(substance: oxygen, moles: 2), ChemReactant(substance: nitrogen, moles: moles)]
            return try ChemEquilibrium.adiabatic(reactants: reactants.filter { $0.moles > 0 }, pressure: atmosphere, products: ChemProducts.combustion).temperature
        }
        let cases: [(String, Double, Double)] = [
            ("methane and air", try flame(methane, 1, nitrogen: 7.52), 2224.25), ("hydrogen and air", try flame(hydrogen, 4, nitrogen: 7.52), 2378.62),
            ("methane and oxygen", try flame(methane, 1, nitrogen: 0), 3050.12), ("hydrogen and oxygen", try flame(hydrogen, 4, nitrogen: 0), 3074.51),
        ]
        for (name, found, wanted) in cases {
            #expect(abs(found - wanted) / wanted < 0.005, "\(name): \(found) K against \(wanted)")
        }
        // A liquid fuel spends its heat of evaporation first: ethanol poured in burns cooler than ethanol vapour.
        let ethanol = try substance("ethanol"), air = [ChemReactant(substance: oxygen, moles: 3), ChemReactant(substance: nitrogen, moles: 3 * 3.76)]
        let vapour = try ChemEquilibrium.adiabatic(reactants: [ChemReactant(substance: ethanol, moles: 1)] + air, pressure: atmosphere, products: ChemProducts.combustion)
        let poured = try ChemEquilibrium.adiabatic(
            reactants: [ChemReactant(substance: ethanol, moles: 1, liquid: true)] + air, pressure: atmosphere, products: ChemProducts.combustion)
        #expect((30...120).contains(vapour.temperature - poured.temperature), "\(vapour.temperature) against \(poured.temperature)")
    }

    @Test func aWarmStartLandsWhereAColdOneDoes() throws {
        var guess: ChemEquilibrium.Guess?
        for temperature in stride(from: 300.0, through: 3500, by: 400) {
            let warm = try ChemEquilibrium.solve(atoms: methaneInAir, species: ChemProducts.combustion, temperature: temperature, pressure: 3e6, guess: &guess)
            let cold = try ChemEquilibrium.solve(atoms: methaneInAir, species: ChemProducts.combustion, temperature: temperature, pressure: 3e6)
            for (name, moles) in cold where moles > 1e-9 {
                #expect(abs(warm[name, default: 0] - moles) / moles < 1e-6, "\(name) at \(temperature) K")
            }
        }
        #expect(guess != nil)
    }

    @Test func whatCannotBeSolvedIsRefused() throws {
        #expect(throws: ChemError.outOfRange(temperature: 7000, lowest: 200, highest: 6000)) {
            try ChemEquilibrium.solve(atoms: methaneInAir, species: ChemProducts.combustion, temperature: 7000, pressure: atmosphere)
        }
        #expect(throws: ChemError.noCarrier(.He)) {
            try ChemEquilibrium.solve(atoms: [.He: 1, .O: 2], species: ChemProducts.combustion, temperature: 2000, pressure: atmosphere)
        }
        let liquid = ChemReactant(substance: try substance("ethanol"), moles: 1, temperature: 350, liquid: true)
        #expect(throws: ChemError.warmLiquid("C2H5OH")) {
            try ChemEquilibrium.adiabatic(reactants: [liquid, ChemReactant(substance: try substance("O2"), moles: 3)], pressure: atmosphere, products: ChemProducts.combustion)
        }
    }
}
