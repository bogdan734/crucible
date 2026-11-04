import Foundation

public enum UnitError: Error, Equatable, Sendable {
    case empty
    case invalidNumber(String)
    case missingUnit(expected: Dimension)
    case unknownUnit(String)
    case dimensionMismatch(expected: Dimension, got: Dimension)
}

/// Parses text such as `2 бар`, `5,5 мм` or `95 °C` into SI.
/// A comma is always the decimal separator (ru and uk style).
public enum UnitParser {
    public static func parse(_ text: String, expecting: Dimension, defaultUnit: UnitSymbol?) throws(UnitError) -> Quantity {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .empty }
        let (value, rest) = try scanNumber(trimmed)
        let unitText = rest.trimmingCharacters(in: .whitespaces)

        let definition: UnitDefinition
        if unitText.isEmpty {
            guard let defaultUnit else { throw .missingUnit(expected: expecting) }
            guard let found = UnitCatalog.definition(for: defaultUnit) else { throw .unknownUnit(defaultUnit.id) }
            definition = found
        } else {
            guard let found = UnitCatalog.lookup(alias: unitText) else { throw .unknownUnit(unitText) }
            definition = found
        }
        guard definition.dimension == expecting else {
            throw .dimensionMismatch(expected: expecting, got: definition.dimension)
        }
        return Quantity(si: definition.toSI(value), dimension: expecting)
    }

    private static func scanNumber(_ text: String) throws(UnitError) -> (Double, String) {
        let chars = Array(text)
        var i = 0
        if i < chars.count, "+-−".contains(chars[i]) { i += 1 }
        var digits = 0
        var seenSeparator = false
        while i < chars.count {
            let c = chars[i]
            if c.isASCII, c.isNumber {
                digits += 1
            } else if (c == "," || c == "."), !seenSeparator {
                seenSeparator = true
            } else {
                break
            }
            i += 1
        }
        guard digits > 0 else { throw .invalidNumber(text) }
        if i + 1 < chars.count, chars[i] == "e" || chars[i] == "E" {
            var j = i + 1
            if "+-".contains(chars[j]), j + 1 < chars.count { j += 1 }
            if chars[j].isASCII, chars[j].isNumber {
                while j < chars.count, chars[j].isASCII, chars[j].isNumber { j += 1 }
                i = j
            }
        }
        let literal = String(chars[..<i]).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard let value = Double(literal) else { throw .invalidNumber(text) }
        return (value, String(chars[i...]))
    }
}
