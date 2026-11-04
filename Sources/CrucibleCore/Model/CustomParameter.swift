/// A number the owner added to one component, for example the chord of a wing built from scratch.
public struct CustomParameter: Codable, Sendable, Equatable {
    public let key: ParamKey
    public var name: String
    public var unit: UnitSymbol
    /// The starting value, SI.
    public var value: Double

    public init(key: ParamKey, name: String, unit: UnitSymbol, value: Double) {
        self.key = key
        self.name = name
        self.unit = unit
        self.value = value
    }

    /// The spec the inspector, formulas and search see; nil when the unit is unknown.
    public var spec: ParameterSpec? {
        guard let definition = UnitCatalog.definition(for: unit) else { return nil }
        let anything = -Double.greatestFiniteMagnitude...Double.greatestFiniteMagnitude
        return ParameterSpec(
            key: key,
            domain: .number(dimension: definition.dimension, display: unit, hard: anything, typical: anything),
            defaultValue: .number(value), names: [.ru: [name], .uk: [name], .en: [name]], group: "custom")
    }
}
