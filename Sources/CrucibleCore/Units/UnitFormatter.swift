import Foundation

/// Formats a quantity in a chosen unit with significant digits and a localized label.
public struct UnitFormatter: Sendable {
    public var lang: Lang

    public init(lang: Lang = .ru) { self.lang = lang }

    /// Value and label, for example `108 км/ч`.
    public func string(_ q: Quantity, in unit: UnitSymbol, digits: Int) -> String {
        let value = value(q, in: unit, digits: digits)
        let label = label(for: unit)
        if label.isEmpty { return value }
        return label == "°" ? value + label : value + " " + label
    }

    /// The number alone, for example `108`.
    public func value(_ q: Quantity, in unit: UnitSymbol, digits: Int) -> String {
        number(definition(unit, matching: q.dimension).fromSI(q.si), digits: digits)
    }

    public func label(for unit: UnitSymbol) -> String {
        guard let definition = UnitCatalog.definition(for: unit) else {
            preconditionFailure("unknown unit \(unit.id)")
        }
        return definition.label(lang)
    }

    private func definition(_ unit: UnitSymbol, matching dimension: Dimension) -> UnitDefinition {
        guard let definition = UnitCatalog.definition(for: unit), definition.dimension == dimension else {
            preconditionFailure("unit \(unit.id) does not match the dimension of the quantity")
        }
        return definition
    }

    func number(_ value: Double, digits: Int) -> String {
        guard value.isFinite else { return value.isNaN ? "—" : value > 0 ? "∞" : "−∞" }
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
