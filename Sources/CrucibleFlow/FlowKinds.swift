import CrucibleCore
import CrucibleGeometry

/// Component kinds of the wind tunnel. S0 defines only what can be edited and drawn; the solver arrives in S1.
public enum FlowKinds {
    public static let windTunnel = ComponentSpec(
        kind: "wind_tunnel",
        names: [.ru: "Аэродинамическая труба", .uk: "Аеродинамічна труба", .en: "Wind tunnel"],
        parameters: [
            ParameterSpec(
                key: "speed",
                domain: .number(dimension: .velocity, display: "km/h", hard: 0...120, typical: 10...70),
                defaultValue: .number(30),
                names: [
                    .ru: ["скорость потока", "скорость ветра", "скорость"],
                    .uk: ["швидкість потоку", "швидкість вітру", "швидкість"],
                    .en: ["flow speed", "wind speed", "speed", "velocity"],
                ],
                doc: [.ru: "Скорость набегающего воздуха далеко от тела."], group: "Поток"),
            ParameterSpec(
                key: "temperature",
                domain: .number(dimension: .temperature, display: "degC", hard: 233.15...333.15, typical: 273.15...308.15),
                defaultValue: .number(288.15),
                names: [
                    .ru: ["температура воздуха", "температура"],
                    .uk: ["температура повітря", "температура"],
                    .en: ["air temperature", "temperature"],
                ],
                doc: [.ru: "От температуры зависят плотность и вязкость воздуха."], group: "Воздух"),
            ParameterSpec(
                key: "pressure",
                domain: .number(dimension: .pressure, display: "kPa", hard: 30_000...200_000, typical: 90_000...105_000),
                defaultValue: .number(101_325),
                names: [
                    .ru: ["давление воздуха", "атмосферное давление", "давление"],
                    .uk: ["тиск повітря", "атмосферний тиск", "тиск"],
                    .en: ["air pressure", "ambient pressure", "pressure"],
                ],
                doc: [.ru: "Давление воздуха на высоте трубы: на уровне моря около 101 кПа."], group: "Воздух"),
        ])

    public static let primitive = ComponentSpec(
        kind: "primitive",
        names: [.ru: "Тело", .uk: "Тіло", .en: "Body"],
        parameters: [
            ParameterSpec(
                key: "shape",
                domain: .choice([
                    ChoiceOption(id: "sphere", names: [.ru: ["сфера", "шар"], .uk: ["сфера", "куля"], .en: ["sphere", "ball"]]),
                    ChoiceOption(id: "cylinder", names: [.ru: ["цилиндр"], .uk: ["циліндр"], .en: ["cylinder"]]),
                    ChoiceOption(
                        id: "box",
                        names: [.ru: ["коробка", "параллелепипед", "куб"], .uk: ["коробка", "куб"], .en: ["box", "cube"]]),
                ]),
                defaultValue: .choice("sphere"),
                names: [.ru: ["форма", "тип формы"], .uk: ["форма", "тип форми"], .en: ["shape", "type"]],
                group: "Форма"),
            size("sizeX", ru: "длина", uk: "довжина", en: "length", axis: "x"),
            size("sizeY", ru: "ширина", uk: "ширина", en: "width", axis: "y"),
            size("sizeZ", ru: "высота", uk: "висота", en: "height", axis: "z"),
            position("x", axis: "x", defaultValue: 0),
            position("y", axis: "y", defaultValue: 0),
            position("z", axis: "z", defaultValue: 0.5),
        ])

    private static func size(_ key: ParamKey, ru: String, uk: String, en: String, axis: String) -> ParameterSpec {
        ParameterSpec(
            key: key,
            domain: .number(dimension: .length, display: "m", hard: 0.001...100, typical: 0.05...10),
            defaultValue: .number(1),
            names: [.ru: [ru, "размер по \(axis)"], .uk: [uk, "розмір за \(axis)"], .en: [en, "size \(axis)"]],
            group: "Размеры")
    }

    private static func position(_ key: ParamKey, axis: String, defaultValue: Double) -> ParameterSpec {
        ParameterSpec(
            key: key,
            domain: .number(dimension: .length, display: "m", hard: -100...100, typical: -20...20),
            defaultValue: .number(defaultValue),
            names: [.ru: ["положение \(axis)", "позиция \(axis)"], .uk: ["положення \(axis)", "позиція \(axis)"], .en: ["position \(axis)"]],
            group: "Положение", level: .engineer)
    }

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(windTunnel)
        try registry.register(primitive)
        try ShapeKinds.register(in: &registry)
    }

    /// Every kind the app knows, for the app and for tests.
    public static let registry: ComponentRegistry = {
        var registry = ComponentRegistry()
        do { try register(in: &registry) } catch { preconditionFailure("flow kinds contradict themselves: \(error)") }
        return registry
    }()

    /// A tunnel with one sphere in it: what a new project starts from.
    public static func starterGraph() -> ModelGraph {
        let commands: [Command] = [
            .add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")),
            .add(Component(id: "body1", kind: "primitive", name: "Тело 1", parent: "tunnel")),
        ]
        var graph = ModelGraph()
        for command in commands {
            do { graph = try graph.applying(command, registry: registry).graph } catch {
                preconditionFailure("starter graph is invalid: \(error)")
            }
        }
        return graph
    }
}
