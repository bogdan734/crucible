/// A number written as arithmetic over parameters and units, for example `chord * 0.12` or `wheelbase / 2 + 10 cm`.
///
/// Names are parameter keys, looked up on the component and then on its ancestors, or `component.key`.
/// A unit may follow a number (`0,5 м`, `20 deg`). A comma between digits is a decimal separator,
/// so function arguments are separated by `;` or by a comma and a space: `max(a; 2 cm)`.
public struct Formula: Hashable, Sendable {
    public let text: String

    public init(_ text: String) { self.text = text }

    /// The value in SI; `scope` answers every name the formula reads.
    public func evaluate(_ scope: (String) throws(FormulaError) -> Quantity) throws(FormulaError) -> Quantity {
        var parser = FormulaParser(text)
        return try parser.parse().evaluate(scope)
    }

    /// Every name the formula reads, in order of appearance.
    public func names() throws(FormulaError) -> [String] {
        var parser = FormulaParser(text)
        return try parser.parse().names
    }

    /// Whether `text` can be a parameter name inside a formula: a letter or `_`, then letters, digits or `_`.
    public static func isName(_ text: String) -> Bool {
        guard let first = text.first, first.isLetter || first == "_" else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}

/// Stored as its text, so a saved project shows the formula as typed.
extension Formula: Codable {
    public init(from decoder: any Decoder) throws {
        text = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
