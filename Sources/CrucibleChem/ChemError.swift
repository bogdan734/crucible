/// What the chemistry refuses, said so that the caller can name the substance and the place.
public enum ChemError: Error, Equatable, Sendable {
    /// A fit asked at a temperature it was not made for, K.
    case outOfRange(temperature: Double, lowest: Double, highest: Double)
    /// A substance used as a liquid that the table knows only as a gas.
    case noLiquid(String)
    /// A substance whose heat the table does not know as a gas.
    case noGas(String)
    /// Liquids and gases shared out by volume in one mixture: their volumes do not add.
    case mixedStates
    /// Shares that are negative, not numbers, or all zero.
    case badShares
    /// Atoms of an element that none of the species offered can hold.
    case noCarrier(ChemElement)
    /// The search for the least Gibbs energy did not settle.
    case noEquilibrium
    /// A liquid reactant away from 298.15 K: the table knows a liquid's heat only there.
    case warmLiquid(String)
    /// The entropy asked of a fit that has none: an estimated substance's whose groups give no entropy.
    case noEntropy
    /// A flame whose equations Newton's method and the steps in time found no solution of, with where they gave up.
    case noFlame(String)
}

extension ChemError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .outOfRange(temperature, lowest, highest):
            String(format: "%.0f K is outside the %.0f–%.0f K the fit was made for", temperature, lowest, highest)
        case .noLiquid(let name): "\(name) is known here only as a gas: give its state as gas"
        case .noGas(let name): "\(name) has no gas data in the table"
        case .mixedStates: "liquids and gases cannot be shared out by volume in one mixture: give the shares by mass or by mole"
        case .badShares: "the shares must be numbers of 0 or more, not all 0"
        case .noCarrier(let element): "no species offered can hold the \(element.rawValue)"
        case .noEquilibrium: "the search for chemical equilibrium did not settle"
        case .warmLiquid(let name): "\(name) as a liquid is known only at 25 °C"
        case .noEntropy: "this substance's entropy is not known: it can be burnt, but cannot stand among the products of a flame"
        case .noFlame(let reason): "the flame did not settle: \(reason)"
        }
    }
}
