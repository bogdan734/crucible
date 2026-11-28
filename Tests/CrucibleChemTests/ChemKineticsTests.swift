import Foundation
import Testing

@testable import CrucibleChem

/// GRI-Mech 3.0's rates against Cantera's with the same mechanism, and against the atoms they must keep.
@Suite struct ChemKineticsTests {
    private struct Ruler: Decodable {
        struct State: Decodable {
            let temperature: Double, pressure: Double
            let moleFractions: [String: Double], netProduction: [String: Double]
        }
        let rates: [State]
    }

    private static func ruler() throws -> Ruler {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Ruler.self, from: Data(contentsOf: root.appending(path: "Validation/refs/cantera_gri30.json")))
    }

    @Test func theMechanismIsGRIMech30() {
        let mechanism = ChemMechanism.gri30
        #expect(mechanism.species.count == 53 && mechanism.reactions.count == 325 && mechanism.species[0].name == "H2" && mechanism.species[52].name == "CH3CHO")
        let kinds = Dictionary(grouping: mechanism.reactions, by: \.kind).mapValues(\.count)
        #expect(kinds == [.elementary: 275, .threeBody: 21, .lindemann: 3, .troe: 26] && mechanism.reactions.filter { !$0.reversible }.count == 16)
    }

    @Test func theRatesAreCanterasAtThreeStates() throws {
        // A lean flame's radicals at 1500 K, a hydrogen flame at 2000 K and 10 atm, methane's oxidation at 1100 K and 5 atm: each
        // species made at Cantera's rate within 10⁻⁸ of the largest rate there.
        let kinetics = ChemKinetics(.gri30), names = ChemMechanism.gri30.species.map(\.name)
        for state in try Self.ruler().rates {
            let fractions = names.map { state.moleFractions[$0] ?? 0 }
            let made = try kinetics.netProduction(temperature: state.temperature, pressure: state.pressure, moleFractions: fractions)
            let largest = state.netProduction.values.map(abs).max() ?? 0
            for (index, name) in names.enumerated() {
                let theirs = state.netProduction[name] ?? .nan
                #expect(abs(made[index] - theirs) <= 1e-8 * largest, "\(state.temperature) K \(name): \(made[index]) against \(theirs)")
            }
        }
    }

    @Test func aReactionThatDoesNotRunBackMakesNothingFromItsProducts() throws {
        // GRI's H + O2 <=> O + OH written one way only, with nothing but its products in the gas: nothing is made; written both
        // ways, its products make its reactants.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let gri = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: "Sources/CrucibleChem/Resources/gri30.json"))) as? [String: Any]
        let species = (gri?["species"] as? [[String: Any]] ?? []).filter { ["H", "O2", "O", "OH"].contains($0["name"] as? String) }
        func mechanism(reversible: Bool) throws -> ChemMechanism {
            let reaction: [String: Any] = [
                "equation": "H + O2 => O + OH", "reactants": ["H": 1, "O2": 1], "products": ["O": 1, "OH": 1], "reversible": reversible,
                "kind": "elementary", "rate": [2.65e13, -0.6707, 71_299_544],
            ]
            return try JSONDecoder().decode(ChemMechanism.self, from: JSONSerialization.data(withJSONObject: ["source": "test", "species": species, "reactions": [reaction]]))
        }
        let products = try mechanism(reversible: false).species.map { ["O", "OH"].contains($0.name) ? 0.5 : 0.0 }
        let oneWay = try ChemKinetics(mechanism(reversible: false)).netProduction(temperature: 2000, pressure: 101_325, moleFractions: products)
        let bothWays = try ChemKinetics(mechanism(reversible: true)).netProduction(temperature: 2000, pressure: 101_325, moleFractions: products)
        #expect(oneWay.allSatisfy { $0 == 0 } && bothWays.contains { $0 > 0 }, "\(oneWay) \(bothWays)")
    }

    @Test func theAtomsAreKeptAndTheInertGasesOnlyCollide() throws {
        // Whatever is made of each element is unmade elsewhere: the sum over species of the rate times the atoms is nought, to 10⁻¹²
        // of the largest rate; argon is made by no reaction.
        let kinetics = ChemKinetics(.gri30), mechanism = ChemMechanism.gri30
        for state in try Self.ruler().rates {
            let fractions = mechanism.species.map { state.moleFractions[$0.name] ?? 0 }
            let made = try kinetics.netProduction(temperature: state.temperature, pressure: state.pressure, moleFractions: fractions)
            let largest = made.map(abs).max() ?? 0
            for element in ["H", "O", "C", "N", "Ar"] {
                let balance = zip(mechanism.species, made).map { ($0.composition[element] ?? 0) * $1 }.reduce(0, +)
                #expect(abs(balance) <= 1e-12 * largest, "\(element) \(balance)")
            }
            #expect(made[mechanism.species.firstIndex { $0.name == "AR" } ?? 0] == 0)
        }
    }
}
