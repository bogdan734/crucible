import Foundation
import Testing

@testable import CrucibleChem

/// Methane and air burning in an adiabatic reactor at constant pressure: when it ignites against Cantera with the same mechanism,
/// and what it keeps while it burns.
@Suite struct ChemReactorTests {
    private struct Ruler: Decodable {
        struct Ignition: Decodable {
            let temperature: Double, atmospheres: Double, delay: Double
        }
        let ignitions: [Ignition]
    }

    /// Methane and air, φ = 1: CH4 + 2 (O2 + 3.76 N2).
    private static let stoichiometric = ChemMechanism.gri30.species.map { ["CH4": 1.0, "O2": 2, "N2": 7.52][$0.name] ?? 0 }.map { $0 / 10.52 }

    @Test func itIgnitesWhenCanteraSaysWithinATenthOfAPerCent() throws {
        // At 1200, 1400 and 1600 K and at 1 and 10 atm, from 45 ms down to 76 µs: within a tenth of a per cent of Cantera's (the
        // plan asked for 3; the six came out within a hundredth of a per cent).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ruler = try JSONDecoder().decode(Ruler.self, from: Data(contentsOf: root.appending(path: "Validation/refs/cantera_gri30.json")))
        let kinetics = ChemKinetics(.gri30)
        for case let ignition in ruler.ignitions {
            let delay = try ChemReactor.ignitionDelay(kinetics, temperature: ignition.temperature, pressure: ignition.atmospheres * 101_325, moleFractions: Self.stoichiometric)
            #expect(abs(delay / ignition.delay - 1) < 0.001, "\(ignition.temperature) K, \(ignition.atmospheres) atm: \(delay) against \(ignition.delay)")
        }
    }

    @Test func burningItKeepsItsEnthalpyAndItsMass() throws {
        // Through its ignition at 1600 K and 10 atm and well past it: the mixture's enthalpy per kilogram as it began to 10⁻⁶, its
        // mass fractions adding to one to 10⁻¹⁰ and none below −10⁻¹²; and it ends within 10 K of the 2936 K Cantera's equilibrium
        // gives, a little above it: the nitric oxide that equilibrium counts, which takes heat to make, has hardly begun to form.
        var reactor = ChemReactor(ChemKinetics(.gri30), temperature: 1600, pressure: 10 * 101_325, moleFractions: Self.stoichiometric)
        let enthalpy = try reactor.enthalpy()
        while reactor.state.time < 3e-4 { try reactor.step() }
        let fractions = reactor.state.massFractions
        #expect(abs(try reactor.enthalpy() / enthalpy - 1) < 1e-6 && abs(fractions.reduce(0, +) - 1) < 1e-10 && (fractions.min() ?? -1) > -1e-12)
        #expect(abs(reactor.state.temperature - 2936) < 10, "\(reactor.state.temperature)")
    }
}
