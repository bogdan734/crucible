public enum FormulaError: Error, Equatable, Sendable {
    /// The parser stopped here; the text left from that point, empty at the end.
    case syntax(at: String)
    /// A function got the wrong number of arguments.
    case arguments(String)
    case unknownName(String)
    case unknownFunction(String)
    /// The name is a choice or a flag, not a number.
    case notANumber(String)
    case dimensionMismatch(expected: Dimension, got: Dimension)
    /// Division by zero, the root of a negative number and the like.
    case notFinite
    /// The chain of `component.key` names that leads back to its start.
    case cycle([String])
}
