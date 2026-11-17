/// The elements the substances of the table are made of.
public enum ChemElement: String, CaseIterable, Codable, Sendable {
    case C, H, O, N, Ar, He, Cl

    /// kg/mol: IUPAC's conventional atomic weights (2013), the ones the tables are worked in.
    public var atomicMass: Double {
        switch self {
        case .C: 12.011e-3
        case .H: 1.008e-3
        case .O: 15.999e-3
        case .N: 14.007e-3
        case .Ar: 39.95e-3
        case .He: 4.0026e-3
        case .Cl: 35.45e-3
        }
    }

    /// kg/mol of a formula. The elements are added in the table's order: a dictionary's order changes from one copy to the next, and
    /// the same formula must give the same last digit every time.
    public static func molarMass(of formula: [ChemElement: Double]) -> Double { sum(over: formula) { $0.atomicMass } }

    /// Σ `weight(element)` × atoms over a formula, in the table's order.
    static func sum(over formula: [ChemElement: Double], _ weight: (ChemElement) -> Double) -> Double {
        allCases.reduce(0) { total, element in formula[element].map { total + weight(element) * $0 } ?? total }
    }
}
