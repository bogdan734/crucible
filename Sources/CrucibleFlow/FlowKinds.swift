import CrucibleCore
import CrucibleEngine
import CrucibleGeometry
import CrucibleRocket
import CrucibleWorld

/// Component kinds of the wind tunnel; the bodies in it are shape nodes (`ShapeKinds`).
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
                doc: [.ru: "Скорость набегающего потока далеко от тела."], group: "Поток"),
            ParameterSpec(
                key: "windAngle",
                domain: .number(dimension: .dimensionless, display: "deg", hard: -Double.pi...Double.pi, typical: -Double.pi / 2...Double.pi / 2),
                defaultValue: .number(0),
                names: [
                    .ru: ["угол ветра", "направление ветра", "боковой ветер", "откуда дует"], .uk: ["кут вітру", "напрям вітру", "боковий вітер"],
                    .en: ["wind angle", "wind direction", "yaw", "crosswind"],
                ],
                doc: [.ru: "Угол между ветром и осью x модели, против часовой стрелки, если смотреть сверху: 0° — поток идёт вдоль +x, 90° — вдоль +y, −90° — вдоль −y. Силы по ветру (Cd, сопротивление, боковая) и в осях модели (forceX, forceY). Бегущая дорога идёт вдоль модели со скоростью V·cos угла."],
                group: "Поток"),
            ParameterSpec(
                key: "windProfile",
                domain: .choice([
                    ChoiceOption(id: "uniform", names: [.ru: ["ровный", "одинаковый по высоте"], .uk: ["рівний"], .en: ["uniform"]]),
                    ChoiceOption(id: "log", names: [.ru: ["логарифмический", "приземный", "по высоте"], .uk: ["логарифмічний", "приземний"], .en: ["log", "atmospheric"]]),
                ]),
                defaultValue: .choice("uniform"),
                names: [.ru: ["профиль ветра", "ветер по высоте"], .uk: ["профіль вітру"], .en: ["wind profile"]],
                doc: [.ru: "Ровный поток, как в трубе, или приземный ветер, который растёт с высотой по логарифму (Richards и Hoxey 1993). Приземный — только с неподвижным полом и на точности «эталон» (OpenFOAM); скорость трубы тогда — скорость на высоте замера."],
                group: "Поток"),
            ParameterSpec(
                key: "roughness",
                domain: .number(dimension: .length, display: "m", hard: 1e-5...2, typical: 0.0002...1), defaultValue: .number(0.03),
                names: [.ru: ["шероховатость земли", "z0"], .uk: ["шорсткість землі"], .en: ["ground roughness", "roughness length", "z0"]],
                doc: [.ru: "Длина шероховатости земли для приземного ветра: вода 0,0002 м, трава 0,03 м, посевы 0,1 м, пригород 0,5–1 м (не проверено: порядки величин по памяти)."],
                group: "Поток", level: .engineer),
            ParameterSpec(
                key: "windHeight",
                domain: .number(dimension: .length, display: "m", hard: 0.1...500, typical: 1...20), defaultValue: .number(10),
                names: [.ru: ["высота замера ветра", "высота ветра"], .uk: ["висота вимірювання вітру"], .en: ["wind reference height"]],
                doc: [.ru: "Высота, на которой приземный ветер имеет скорость трубы; у метеостанций — 10 м."], group: "Поток", level: .engineer),
            ParameterSpec(
                key: "medium", domain: .choice(TunnelMedium.all.map(\.option)), defaultValue: .choice(TunnelMedium.air.id),
                names: [
                    .ru: ["среда", "жидкость", "чем заполнена труба"], .uk: ["середовище", "рідина"], .en: ["medium", "fluid", "liquid"],
                ],
                doc: [.ru: "Чем заполнена труба: воздух или жидкость. Плотность и вязкость берутся при температуре трубы: вода — по IAPWS (0–100 °C), глицерин — по Cheng 2008 (0–100 °C), масла — по классу SAE."],
                group: "Среда"),
            ParameterSpec(
                key: "temperature",
                domain: .number(dimension: .temperature, display: "degC", hard: 233.15...333.15, typical: 273.15...308.15),
                defaultValue: .number(288.15),
                names: [
                    .ru: ["температура воздуха", "температура среды", "температура жидкости", "температура"],
                    .uk: ["температура повітря", "температура середовища", "температура"],
                    .en: ["air temperature", "medium temperature", "temperature"],
                ],
                doc: [.ru: "От температуры зависят плотность и вязкость среды."], group: "Среда"),
            ParameterSpec(
                key: "pressure",
                domain: .number(dimension: .pressure, display: "kPa", hard: 30_000...200_000, typical: 90_000...105_000),
                defaultValue: .number(101_325),
                names: [
                    .ru: ["давление воздуха", "атмосферное давление", "давление"],
                    .uk: ["тиск повітря", "атмосферний тиск", "тиск"],
                    .en: ["air pressure", "ambient pressure", "pressure"],
                ],
                doc: [.ru: "Давление воздуха на высоте трубы: на уровне моря около 101 кПа. Жидкости оно безразлично."], group: "Среда"),
            ParameterSpec(
                key: "road",
                domain: .choice([
                    ChoiceOption(id: "moving", names: [.ru: ["бегущая дорога", "лента"], .uk: ["рухома дорога", "стрічка"], .en: ["moving road", "belt"]]),
                    ChoiceOption(id: "fixed", names: [.ru: ["неподвижный пол", "плита"], .uk: ["нерухома підлога"], .en: ["fixed floor", "ground plate"]]),
                    ChoiceOption(id: "none", names: [.ru: ["без пола", "свободный поток"], .uk: ["без підлоги"], .en: ["no floor", "free stream"]]),
                ]),
                defaultValue: .choice("moving"),
                names: [.ru: ["пол", "дорога", "земля"], .uk: ["підлога", "дорога"], .en: ["floor", "road", "ground"]],
                doc: [.ru: "Пол на высоте 0: лента, движущаяся с воздухом, как дорога под машиной; неподвижная плита, как в трубе с моделью на стойках; или поток без пола."],
                group: "Поток"),
            ParameterSpec(
                key: "spinWheels", domain: .flag, defaultValue: .flag(false),
                names: [.ru: ["вращать колёса"], .uk: ["обертати колеса"], .en: ["spin wheels"]],
                doc: [.ru: "Колёса крутятся с бегущей дорогой. Не проверено: на сетке грубее сантиметра силы на колёсах и кузове с ними недостоверны (задача S7)."],
                group: "Поток", level: .engineer),
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(windTunnel)
        try TankKinds.register(in: &registry)
        try FanKinds.register(in: &registry)
        try CircuitKinds.register(in: &registry)
        try DroneKinds.register(in: &registry)
        try ShapeKinds.register(in: &registry)
        try MaterialKinds.register(in: &registry)
        try EngineKinds.register(in: &registry)
        try RocketKinds.register(in: &registry)
        try WorldKinds.register(in: &registry)
    }

    /// Every kind the app knows, for the app and for tests.
    public static let registry: ComponentRegistry = {
        var registry = ComponentRegistry()
        do { try register(in: &registry) } catch { preconditionFailure("flow kinds contradict themselves: \(error)") }
        return registry
    }()

    /// A tunnel with a ball half a metre above the road: what a new project starts from.
    public static func starterGraph() -> ModelGraph {
        let commands: [Command] = [
            .add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")),
            .add(Component(id: "body1", kind: "sphere", name: "Шар", parent: "tunnel", values: ["z": .number(0.75)])),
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
