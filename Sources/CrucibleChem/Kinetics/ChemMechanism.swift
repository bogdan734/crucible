import Foundation

/// A mechanism of gas-phase reactions: its species, each with its NASA-7 thermo and its transport data, and its reactions with
/// their rates, in Cantera's units — kmol, m, s, and J/kmol for activation energies.
public struct ChemMechanism: Sendable, Decodable {
    public struct Species: Sendable, Decodable {
        public let name: String
        /// Atoms of each element, by the element's symbol as Cantera writes it ("Ar" for argon).
        public let composition: [String: Double]
        public let ranges: [Double]
        public let coefficients: [[Double]]
        public let transport: Transport

        public var thermo: NASA7 { NASA7(ranges: ranges, coefficients: coefficients) }

        /// Its atoms by element, the argon of Cantera's "Ar" among them.
        public var formula: [ChemElement: Double] { Dictionary(uniqueKeysWithValues: composition.compactMap { key, count in ChemElement(rawValue: key).map { ($0, count) } }) }
    }

    /// A molecule as kinetic theory sees it: its shape ("atom", "linear" or "nonlinear"), its Lennard-Jones diameter, Å, and well
    /// depth over Boltzmann's constant, K, its dipole moment, Debye, its polarisability, Å³, and its rotational relaxation number
    /// at 298 K.
    public struct Transport: Sendable, Decodable {
        public let geometry: String
        public let diameter: Double
        public let wellDepth: Double
        public let dipole: Double
        public let polarizability: Double
        public let rotationalRelaxation: Double
    }

    public struct Reaction: Sendable, Decodable {
        public enum Kind: String, Sendable, Decodable {
            case elementary, threeBody, lindemann, troe
        }

        public let equation: String
        public let reactants: [String: Double]
        public let products: [String: Double]
        public let reversible: Bool
        public let kind: Kind
        /// A, b and Ea of k = A T^b exp(−Ea / RT): the high-pressure limit of a falloff, whose low one is `low`.
        public let rate: [Double]
        public let low: [Double]?
        /// Troe's a, T***, T* and, when there are four, T**.
        public let troe: [Double]?
        /// How much more than the default each listed species counts as a third body.
        public let efficiencies: [String: Double]?
        public let defaultEfficiency: Double?
    }

    public let source: String
    public let species: [Species]
    public let reactions: [Reaction]

    /// kg/kmol of each species, in the mechanism's order.
    public var molarMasses: [Double] {
        species.map { 1000 * ChemElement.molarMass(of: $0.formula) }
    }

    /// GRI-Mech 3.0 (Smith, Golden, Frenklach et al. 1999) as Cantera 3.2.0 ships it, written out by
    /// `Validation/chem/gri30_to_json.py`: natural gas's combustion and its nitrogen oxides, 53 species and 325 reactions.
    public static let gri30: ChemMechanism = {
        guard let url = Bundle.module.url(forResource: "gri30", withExtension: "json") else { preconditionFailure("gri30.json is missing from CrucibleChem's resources") }
        do { return try JSONDecoder().decode(ChemMechanism.self, from: Data(contentsOf: url)) } catch { preconditionFailure("gri30.json does not read: \(error)") }
    }()
}
