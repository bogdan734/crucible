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
}
