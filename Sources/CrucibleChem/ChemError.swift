/// What the chemistry refuses, said so that the caller can name the substance and the place.
public enum ChemError: Error, Equatable, Sendable {
    /// A fit asked at a temperature it was not made for, K.
    case outOfRange(temperature: Double, lowest: Double, highest: Double)
}
