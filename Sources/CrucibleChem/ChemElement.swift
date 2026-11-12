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
}
