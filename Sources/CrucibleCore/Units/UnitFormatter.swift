import Foundation

/// Formats a quantity in a chosen unit with significant digits and a localized label.
public struct UnitFormatter: Sendable {
    public var lang: Lang

    public init(lang: Lang = .ru) { self.lang = lang }

    public func string(_ q: Quantity, in unit: UnitSymbol, digits: Int) -> String {
        guard let definition = UnitCatalog.definition(for: unit), definition.dimension == q.dimension else {
            preconditionFailure("unit \(unit.id) does not match the dimension of the quantity")
        }
        let value = number(definition.fromSI(q.si), digits: digits)
        let label = definition.label(lang)
        return label.isEmpty ? value : value + " " + label
    }

    func number(_ value: Double, digits: Int) -> String {
        guard value != 0 else { return "0" }
        let magnitude = Int(floor(log10(abs(value))))
        let decimals = min(max(digits - 1 - magnitude, 0), 9)
        var text = String(format: "%.\(decimals)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return lang == .en ? text : text.replacingOccurrences(of: ".", with: ",")
    }
}
