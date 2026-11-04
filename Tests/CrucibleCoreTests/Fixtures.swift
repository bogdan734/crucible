@testable import CrucibleCore

/// Small component kinds shared by the schema, model, store and search tests.
enum Fixtures {
    static func number(
        _ key: ParamKey, dimension: Dimension = .pressure, display: UnitSymbol = "bar",
        hard: ClosedRange<Double> = 0...1e6, typical: ClosedRange<Double> = 1e5...2e5, value: Double = 1e5
    ) -> ParameterSpec {
        ParameterSpec(
            key: key,
            domain: .number(dimension: dimension, display: display, hard: hard, typical: typical),
            defaultValue: .number(value), names: [.en: [key.raw]])
    }

    static func component(_ kind: String = "part", parameters: [ParameterSpec] = [], ports: [PortSpec] = []) -> ComponentSpec {
        ComponentSpec(kind: kind, names: [.en: kind], parameters: parameters, ports: ports)
    }

    static let engine = ComponentSpec(
        kind: "engine",
        names: [.ru: "Двигатель", .uk: "Двигун", .en: "Engine"],
        parameters: [
            ParameterSpec(
                key: "compressionRatio",
                domain: .number(dimension: .dimensionless, display: "1", hard: 4...20, typical: 8...13),
                defaultValue: .number(10.5),
                names: [.ru: ["степень сжатия"], .uk: ["ступінь стиснення"], .en: ["compression ratio"]]),
            ParameterSpec(
                key: "bore",
                domain: .number(dimension: .length, display: "mm", hard: 0.01...0.2, typical: 0.06...0.12),
                defaultValue: .number(0.086),
                names: [.ru: ["диаметр цилиндра"], .uk: ["діаметр циліндра"], .en: ["bore"]]),
            ParameterSpec(
                key: "cylinders", domain: .integer(1...16), defaultValue: .integer(4),
                names: [.ru: ["число цилиндров"], .uk: ["кількість циліндрів"], .en: ["cylinders"]]),
            ParameterSpec(
                key: "fuel",
                domain: .choice([
                    ChoiceOption(id: "gasoline", names: [.ru: ["бензин"], .uk: ["бензин"], .en: ["gasoline", "petrol"]]),
                    ChoiceOption(id: "diesel", names: [.ru: ["дизель"], .uk: ["дизель"], .en: ["diesel"]]),
                ]),
                defaultValue: .choice("gasoline"),
                names: [.ru: ["топливо"], .uk: ["пальне"], .en: ["fuel"]]),
            ParameterSpec(
                key: "turbo", domain: .flag, defaultValue: .flag(false),
                names: [.ru: ["турбина", "наддув"], .uk: ["турбіна"], .en: ["turbo"]]),
        ],
        ports: [PortSpec(name: "crank", kind: .shaft), PortSpec(name: "intake", kind: .fluid)])

    static let gearbox = ComponentSpec(
        kind: "gearbox",
        names: [.ru: "Коробка передач", .uk: "Коробка передач", .en: "Gearbox"],
        parameters: [
            ParameterSpec(
                key: "ratio",
                domain: .number(dimension: .dimensionless, display: "1", hard: 0.5...6, typical: 2...4),
                defaultValue: .number(3),
                names: [.ru: ["передаточное число"], .uk: ["передавальне число"], .en: ["ratio"]])
        ],
        ports: [PortSpec(name: "input", kind: .shaft), PortSpec(name: "output", kind: .shaft)])

    /// Shares two parameters with `engine`; has a crank port but no intake.
    static let rotary = ComponentSpec(
        kind: "rotary",
        names: [.ru: "Роторный двигатель", .uk: "Роторний двигун", .en: "Rotary engine"],
        parameters: [
            engine.parameter("compressionRatio")!,
            engine.parameter("fuel")!,
            ParameterSpec(
                key: "eccentricity",
                domain: .number(dimension: .length, display: "mm", hard: 0.005...0.05, typical: 0.01...0.02),
                defaultValue: .number(0.015), names: [.en: ["eccentricity"]]),
        ],
        ports: [PortSpec(name: "crank", kind: .shaft)])

    static let plenum = ComponentSpec(
        kind: "plenum", names: [.en: "Plenum"], ports: [PortSpec(name: "inlet", kind: .fluid)])

    static let registry: ComponentRegistry = {
        var registry = ComponentRegistry()
        for spec in [engine, gearbox, rotary, plenum] { try! registry.register(spec) }
        return registry
    }()
}
