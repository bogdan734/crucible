public enum FormulaError: Error, Equatable, Sendable {
    /// What the parser expected and the text left at that point.
    case syntax(String)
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
