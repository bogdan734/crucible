import Foundation

/// A unit: `si = value * factor + offset`. Offsets exist only for absolute temperatures.
struct UnitDefinition: Sendable {
    let symbol: UnitSymbol
    let dimension: Dimension
    let factor: Double
    let offset: Double
    let labels: [Lang: String]
    let aliases: [String]

    func toSI(_ value: Double) -> Double { value * factor + offset }
    func fromSI(_ si: Double) -> Double { (si - offset) / factor }
    func label(_ lang: Lang) -> String { labels[lang] ?? symbol.id }
}

enum UnitCatalog {
    static func definition(for symbol: UnitSymbol) -> UnitDefinition? { bySymbol[symbol] }

    /// Exact spelling first; a case-insensitive spelling only when it names one unit.
    static func lookup(alias: String) -> UnitDefinition? {
        if let exact = byAlias[alias] { return exact }
        let folded = byFoldedAlias[alias.lowercased()] ?? []
        return folded.count == 1 ? folded[0] : nil
    }

    private static func unit(
        _ id: String, _ dimension: Dimension, _ factor: Double, offset: Double = 0,
        en: String, ru: String? = nil, uk: String? = nil, aliases: [String] = []
    ) -> UnitDefinition {
        let labels: [Lang: String] = [.en: en, .ru: ru ?? en, .uk: uk ?? ru ?? en]
        let spellings = Set(labels.values).union(aliases).filter { !$0.isEmpty }.sorted()
        return UnitDefinition(
            symbol: UnitSymbol(id), dimension: dimension, factor: factor, offset: offset,
            labels: labels, aliases: spellings)
    }

    private static let all: [UnitDefinition] = [
        unit("1", .dimensionless, 1, en: ""),
        unit("deg", .dimensionless, Double.pi / 180, en: "°", aliases: ["deg", "град"]),
        unit("rad", .dimensionless, 1, en: "rad", ru: "рад"),
        unit("%", .dimensionless, 0.01, en: "%"),
        unit("m", .length, 1, en: "m", ru: "м"),
        unit("cm", .length, 0.01, en: "cm", ru: "см"),
        unit("mm", .length, 0.001, en: "mm", ru: "мм"),
        unit("km", .length, 1000, en: "km", ru: "км"),
        unit("um", .length, 1e-6, en: "µm", ru: "мкм", aliases: ["um"]),
        unit("m2", .area, 1, en: "m²", ru: "м²", aliases: ["m2", "м2"]),
        unit("m3", .volume, 1, en: "m³", ru: "м³", aliases: ["m3", "м3"]),
        unit("L", .volume, 1e-3, en: "L", ru: "л", aliases: ["l"]),
        unit("cm3", .volume, 1e-6, en: "cm³", ru: "см³", aliases: ["cm3", "см3", "cc"]),
        unit("kg", .mass, 1, en: "kg", ru: "кг"),
        unit("g", .mass, 1e-3, en: "g", ru: "г"),
        unit("t", .mass, 1000, en: "t", ru: "т"),
        unit("kg/s", .massFlow, 1, en: "kg/s", ru: "кг/с"),
        unit("g/s", .massFlow, 1e-3, en: "g/s", ru: "г/с"),
        unit("kg/h", .massFlow, 1 / 3600, en: "kg/h", ru: "кг/ч"),
        unit("m3/s", .volumeFlow, 1, en: "m³/s", ru: "м³/с", aliases: ["m3/s", "м3/с"]),
        unit("L/s", .volumeFlow, 1e-3, en: "L/s", ru: "л/с", aliases: ["l/s"]),
        unit("L/min", .volumeFlow, 1e-3 / 60, en: "L/min", ru: "л/мин", aliases: ["l/min"]),
        unit("m3/h", .volumeFlow, 1.0 / 3600, en: "m³/h", ru: "м³/ч", aliases: ["m3/h", "м3/ч"]),
        unit("cfm", .volumeFlow, 0.028316846592 / 60, en: "CFM", ru: "CFM", aliases: ["cfm", "ft3/min"]),
        unit("kg/m3", .density, 1, en: "kg/m³", ru: "кг/м³", aliases: ["kg/m3", "кг/м3"]),
        unit("J/kg", .specificEnergy, 1, en: "J/kg", ru: "Дж/кг"),
        unit("kJ/kg", .specificEnergy, 1e3, en: "kJ/kg", ru: "кДж/кг"),
        unit("MJ/kg", .specificEnergy, 1e6, en: "MJ/kg", ru: "МДж/кг"),
        unit("J/(kg*K)", .specificHeat, 1, en: "J/(kg·K)", ru: "Дж/(кг·К)", aliases: ["J/(kg*K)", "J/kg/K", "Дж/(кг*К)"]),
        unit("kJ/(kg*K)", .specificHeat, 1e3, en: "kJ/(kg·K)", ru: "кДж/(кг·К)", aliases: ["kJ/(kg*K)", "kJ/kg/K", "кДж/(кг*К)"]),
        unit("kJ/mol", .molarEnergy, 1e3, en: "kJ/mol", ru: "кДж/моль"),
        unit("Pa*s", .viscosity, 1, en: "Pa·s", ru: "Па·с", aliases: ["Pa*s", "Па*с"]),
        unit("mPa*s", .viscosity, 1e-3, en: "mPa·s", ru: "мПа·с", aliases: ["mPa*s", "мПа*с", "cP", "сП"]),
        unit("W/(m*K)", .conductivity, 1, en: "W/(m·K)", ru: "Вт/(м·К)", aliases: ["W/(m*K)", "W/m/K", "Вт/(м*К)"]),
        unit("K/W", .thermalResistance, 1, en: "K/W", ru: "К/Вт"),
        unit("1/K", .expansion, 1, en: "1/K", ru: "1/К"),
        unit("um/(m*K)", .expansion, 1e-6, en: "µm/(m·K)", ru: "мкм/(м·К)", aliases: ["um/(m*K)", "мкм/(м*К)", "um/m/K"]),
        unit("W/K", .thermalConductance, 1, en: "W/K", ru: "Вт/К"),
        unit("kW/K", .thermalConductance, 1000, en: "kW/K", ru: "кВт/К"),
        unit("s", .time, 1, en: "s", ru: "с"),
        unit("ms", .time, 1e-3, en: "ms", ru: "мс"),
        unit("m/s", .velocity, 1, en: "m/s", ru: "м/с"),
        unit("km/h", .velocity, 1 / 3.6, en: "km/h", ru: "км/ч", uk: "км/год", aliases: ["kph", "kmh"]),
        unit("m/s2", .acceleration, 1, en: "m/s²", ru: "м/с²", aliases: ["m/s2", "м/с2", "m/s^2"]),
        unit("N", .force, 1, en: "N", ru: "Н"),
        unit("kN", .force, 1000, en: "kN", ru: "кН"),
        unit("Pa", .pressure, 1, en: "Pa", ru: "Па"),
        unit("kPa", .pressure, 1000, en: "kPa", ru: "кПа"),
        unit("MPa", .pressure, 1e6, en: "MPa", ru: "МПа"),
        unit("GPa", .pressure, 1e9, en: "GPa", ru: "ГПа"),
        unit("bar", .pressure, 1e5, en: "bar", ru: "бар"),
        unit("atm", .pressure, 101_325, en: "atm", ru: "атм"),
        unit("psi", .pressure, 6894.757_293_168, en: "psi", ru: "psi", aliases: ["пси"]),
        unit("J", .energy, 1, en: "J", ru: "Дж"),
        unit("kJ", .energy, 1000, en: "kJ", ru: "кДж"),
        unit("N*m", .torque, 1, en: "N·m", ru: "Н·м", aliases: ["N*m", "Nm", "Н*м", "Нм"]),
        unit("W", .power, 1, en: "W", ru: "Вт"),
        unit("kW", .power, 1000, en: "kW", ru: "кВт"),
        unit("PS", .power, 735.498_75, en: "PS", ru: "л.с.", uk: "к.с.", aliases: ["л.с", "лс", "к.с", "кс", "ps"]),
        unit("hp", .power, 745.699_871_582_270_2, en: "hp", aliases: ["HP", "bhp"]),
        unit("K", .temperature, 1, en: "K", ru: "К"),
        unit("degC", .temperature, 1, offset: 273.15, en: "°C", aliases: ["°С", "degC", "C", "С"]),
        unit("rpm", .angularVelocity, 2 * Double.pi / 60, en: "rpm", ru: "об/мин", uk: "об/хв", aliases: ["RPM"]),
        unit("rad/s", .angularVelocity, 1, en: "rad/s", ru: "рад/с"),
        unit("Hz", .angularVelocity, 2 * Double.pi, en: "Hz", ru: "Гц"),
    ]

    /// Every exact spelling with its unit, longest first, for units written after a number in a formula.
    static let spellings: [(String, UnitDefinition)] =
        all.flatMap { def in def.aliases.map { ($0, def) } }.sorted { ($0.0.count, $0.0) > ($1.0.count, $1.0) }

    private static let bySymbol: [UnitSymbol: UnitDefinition] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.symbol, $0) })

    private static let byAlias: [String: UnitDefinition] =
        Dictionary(uniqueKeysWithValues: all.flatMap { def in def.aliases.map { ($0, def) } })

    private static let byFoldedAlias: [String: [UnitDefinition]] =
        Dictionary(grouping: all.flatMap { def in def.aliases.map { ($0.lowercased(), def) } }, by: \.0)
            .mapValues { pairs in Array(Set(pairs.map(\.1.symbol.id))).sorted().compactMap { bySymbol[UnitSymbol($0)] } }
}
