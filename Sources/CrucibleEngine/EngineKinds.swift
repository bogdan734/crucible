import CrucibleChem
import CrucibleCore
import Foundation

/// The engine and the fuel as components of the model: every number the bench reads is a parameter with its unit and range, and
/// an engine burns the preset its `fuel` names unless a fuel of one's own stands under it.
public enum EngineKinds {
    private static func number(
        _ key: String, _ dimension: CrucibleCore.Dimension, _ display: UnitSymbol, hard: ClosedRange<Double>, typical: ClosedRange<Double>, _ value: Double,
        ru: [String], en: [String], doc: String, group: String, level: Level = .novice
    ) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: dimension, display: display, hard: hard, typical: typical), defaultValue: .number(value),
            names: [.ru: ru, .en: en], doc: [.ru: doc], group: group, level: level)
    }

    private static func millimetres(_ key: String, _ value: Double, hard: ClosedRange<Double>, typical: ClosedRange<Double>, ru: [String], en: [String], doc: String, group: String, level: Level = .novice) -> ParameterSpec {
        number(key, .length, "mm", hard: hard.lowerBound / 1000...hard.upperBound / 1000, typical: typical.lowerBound / 1000...typical.upperBound / 1000, value / 1000, ru: ru, en: en, doc: doc, group: group, level: level)
    }

    private static func degrees(_ key: String, _ value: Double, hard: ClosedRange<Double>, typical: ClosedRange<Double>, ru: [String], en: [String], doc: String, group: String, level: Level = .engineer) -> ParameterSpec {
        let radian = Double.pi / 180
        return number(key, .dimensionless, "deg", hard: hard.lowerBound * radian...hard.upperBound * radian, typical: typical.lowerBound * radian...typical.upperBound * radian, value * radian, ru: ru, en: en, doc: doc, group: group, level: level)
    }

    private static func choice(_ key: String, _ options: [(String, [String], [String])], _ value: String, ru: [String], en: [String], doc: String, group: String, level: Level = .novice) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .choice(options.map { ChoiceOption(id: $0.0, names: [.ru: $0.1, .en: $0.2]) }), defaultValue: .choice(value),
            names: [.ru: ru, .en: en], doc: [.ru: doc], group: group, level: level)
    }

    private static let geometry: [ParameterSpec] = [
            millimetres("bore", 86, hard: 20...300, typical: 60...110, ru: ["диаметр цилиндра", "диаметр"], en: ["bore"], doc: "Диаметр цилиндра.", group: "Геометрия"),
            millimetres("stroke", 86, hard: 20...300, typical: 60...110, ru: ["ход поршня", "ход"], en: ["stroke"], doc: "Ход поршня, удвоенный радиус кривошипа.", group: "Геометрия"),
            millimetres("rod", 143, hard: 40...600, typical: 100...200, ru: ["длина шатуна", "шатун"], en: ["rod length", "connecting rod"], doc: "Межосевое расстояние шатуна.", group: "Геометрия", level: .engineer),
            number("compressionRatio", .dimensionless, "1", hard: 4...25, typical: 8...14, 10, ru: ["степень сжатия"], en: ["compression ratio"], doc: "Полный объём цилиндра к объёму камеры сгорания.", group: "Геометрия"),
    ]

    private static let arrangement: [ParameterSpec] = [
            ParameterSpec(key: "cylinders", domain: .integer(1...16), defaultValue: .integer(4), names: [.ru: ["число цилиндров", "цилиндры"], .en: ["cylinders"]], doc: [.ru: "Сколько цилиндров; какие числа строятся, зависит от компоновки."], group: "Компоновка"),
            choice("layout", [("inline", ["рядный"], ["inline"]), ("vee", ["V-образный", "V"], ["vee", "V"]), ("boxer", ["оппозитный", "оппозит"], ["boxer", "flat"])], "inline", ru: ["компоновка"], en: ["layout"], doc: "Как стоят цилиндры: в ряд, двумя рядами под углом, или напротив друг друга.", group: "Компоновка"),
            degrees("bankAngle", 90, hard: 10...180, typical: 60...120, ru: ["угол развала"], en: ["bank angle", "vee angle"], doc: "Угол между рядами V-образного мотора.", group: "Компоновка"),
            millimetres("cylinderSpacing", 90, hard: 30...400, typical: 80...130, ru: ["шаг цилиндров"], en: ["cylinder spacing", "bore spacing"], doc: "Расстояние между соседними шейками или цилиндрами вдоль вала: от него моменты неуравновешенности.", group: "Компоновка", level: .expert),
            number("reciprocatingMass", .mass, "kg", hard: 0.01...50, typical: 0.2...1.5, 0.5, ru: ["возвратно-поступательная масса"], en: ["reciprocating mass"], doc: "Поршень, палец, кольца и верхняя часть шатуна одного цилиндра: от неё силы инерции.", group: "Компоновка", level: .expert),
    ]

    private static let valves: [ParameterSpec] = [
            ParameterSpec(key: "valvesPerCylinder", domain: .integer(1...3), defaultValue: .integer(2), names: [.ru: ["клапанов каждого вида на цилиндр"], .en: ["valves of each kind per cylinder"]], doc: [.ru: "2 у четырёхклапанной головки, 1 у двухклапанной."], group: "Клапаны", level: .engineer),
            millimetres("intakeValve", 32, hard: 5...120, typical: 25...60, ru: ["диаметр впускного клапана"], en: ["intake valve diameter"], doc: "Диаметр тарелки впускного клапана.", group: "Клапаны", level: .engineer),
            millimetres("exhaustValve", 28, hard: 5...120, typical: 20...50, ru: ["диаметр выпускного клапана"], en: ["exhaust valve diameter"], doc: "Диаметр тарелки выпускного клапана.", group: "Клапаны", level: .engineer),
            millimetres("intakeLift", 9.5, hard: 1...30, typical: 6...14, ru: ["подъём впускного клапана"], en: ["intake lift"], doc: "Наибольший подъём впускного клапана.", group: "Клапаны", level: .engineer),
            millimetres("exhaustLift", 8.5, hard: 1...30, typical: 6...14, ru: ["подъём выпускного клапана"], en: ["exhaust lift"], doc: "Наибольший подъём выпускного клапана.", group: "Клапаны", level: .engineer),
            number("valveDischarge", .dimensionless, "1", hard: 0.2...1, typical: 0.4...0.75, 0.45, ru: ["коэффициент расхода клапана"], en: ["valve discharge coefficient"], doc: "Доля площади завесы, через которую газ проходит как через чистое отверстие. 0,45 подобрано вместе с длительностью горения и трением по паспортам трёх моторов (Validation/refs/engines.json).", group: "Клапаны", level: .expert),
    ]

    private static let timing: [ParameterSpec] = [
            degrees("intakeOpens", 10, hard: -60...90, typical: 0...40, ru: ["открытие впуска до ВМТ"], en: ["intake opens before top dead centre"], doc: "Угол коленвала до верхней мёртвой точки, когда открывается впуск.", group: "Фазы"),
            degrees("intakeCloses", 50, hard: -40...120, typical: 30...80, ru: ["закрытие впуска после НМТ"], en: ["intake closes after bottom dead centre"], doc: "Угол после нижней мёртвой точки, когда закрывается впуск.", group: "Фазы"),
            degrees("exhaustOpens", 50, hard: 0...120, typical: 30...80, ru: ["открытие выпуска до НМТ"], en: ["exhaust opens before bottom dead centre"], doc: "Угол до нижней мёртвой точки, когда открывается выпуск.", group: "Фазы"),
            degrees("exhaustCloses", 10, hard: -60...90, typical: 0...40, ru: ["закрытие выпуска после ВМТ"], en: ["exhaust closes after top dead centre"], doc: "Угол после верхней мёртвой точки, когда закрывается выпуск.", group: "Фазы"),
    ]

    private static let breathing: [ParameterSpec] = [
            number("intakePressure", .pressure, "bar", hard: 0.1e5...6e5, typical: 0.3e5...2.5e5, 1e5, ru: ["давление во впуске", "наддув"], en: ["intake pressure", "manifold pressure", "boost"], doc: "Давление во впускном коллекторе: меньше атмосферного — дроссель прикрыт, больше — наддув.", group: "Впуск и выпуск"),
            number("intakeTemperature", .temperature, "degC", hard: 230...450, typical: 260...340, 300, ru: ["температура во впуске"], en: ["intake temperature"], doc: "Температура воздуха во впускном коллекторе.", group: "Впуск и выпуск"),
            number("exhaustPressure", .pressure, "bar", hard: 0.5e5...6e5, typical: 0.95e5...1.5e5, 1.05e5, ru: ["давление в выпуске"], en: ["exhaust pressure", "back pressure"], doc: "Давление в выпускном коллекторе.", group: "Впуск и выпуск", level: .engineer),
    ]

    private static let fueling: [ParameterSpec] = [
            choice("fuel", fuelOptions, "95", ru: ["топливо", "горючее"], en: ["fuel"], doc: "Пресет топлива; своё топливо — компонент «Топливо» внутри двигателя.", group: "Топливо"),
            choice("delivery", [("port", ["во впуск", "распределённый впрыск"], ["port", "port injection"]), ("direct", ["в цилиндр", "непосредственный впрыск"], ["direct", "direct injection"])], "port", ru: ["подача топлива", "впрыск"], en: ["fuel delivery", "injection"], doc: "Во впуск: газ вытесняет воздух, испарение жидкости отчасти охлаждает заряд. В цилиндр: двигатель дышит воздухом, топливо входит после закрытия впуска.", group: "Топливо"),
            number("lambda", .dimensionless, "1", hard: 0.4...4, typical: 0.8...1.5, 1, ru: ["лямбда", "коэффициент избытка воздуха"], en: ["lambda", "excess air ratio"], doc: "Воздух к нужному для полного сгорания: 1 — стехиометрия, меньше — богато, больше — бедно.", group: "Топливо"),
            number("portCooling", .dimensionless, "%", hard: 0...1, typical: 0.1...0.6, 0.3, ru: ["доля охлаждения заряда при впрыске во впуск"], en: ["port cooling share"], doc: "Какую долю теплоты испарения жидкое топливо берёт у заряда во впуске; остальное — у стенок канала и клапана. 0,3 — оценка, не проверено.", group: "Топливо", level: .expert),
    ]

    private static let cooling: [ParameterSpec] = [
            choice("coolant", [("water", ["вода"], ["water"]), ("ethylene", ["этиленгликоль с водой", "тосол", "антифриз"], ["ethylene glycol", "antifreeze"]), ("propylene", ["пропиленгликоль с водой"], ["propylene glycol"])], "ethylene", ru: ["охлаждающая жидкость", "охлаждение"], en: ["coolant"], doc: "Вода или вода с гликолем: от неё теплоотдача со стенки, замерзание и кипение.", group: "Охлаждение"),
            number("glycolShare", .dimensionless, "%", hard: 0...0.6, typical: 0.3...0.6, 0.5, ru: ["доля гликоля"], en: ["glycol share"], doc: "Доля гликоля по объёму; таблицы замерзания и кипения кончаются на 60 %.", group: "Охлаждение"),
            number("coolantTemperature", .temperature, "degC", hard: 273.15...420, typical: 343...383, 363.15, ru: ["температура охлаждающей жидкости"], en: ["coolant temperature"], doc: "Температура жидкости в рубашке.", group: "Охлаждение", level: .engineer),
    ]

    private static let burning: [ParameterSpec] = [
            degrees("burnDuration", 40, hard: 5...150, typical: 30...70, ru: ["длительность горения"], en: ["burn duration"], doc: "Углы коленвала от искры до конца горения по Вибе; искра ставится так, чтобы половина сгорела на 8° после ВМТ. 40° подобрано по паспортам трёх моторов.", group: "Горение"),
            number("combustionEfficiency", .dimensionless, "%", hard: 0.5...1, typical: 0.9...0.99, 0.98, ru: ["полнота сгорания"], en: ["combustion efficiency"], doc: "Доля заряда, которая сгорает.", group: "Горение", level: .engineer),
            number("wallTemperature", .temperature, "degC", hard: 300...800, typical: 380...550, 450, ru: ["температура стенок"], en: ["wall temperature"], doc: "Средняя температура стенок камеры для теплоотдачи по Вошни.", group: "Горение", level: .engineer),
    ]

    private static let limits: [ParameterSpec] = [
            number("frictionScale", .dimensionless, "1", hard: 0.2...4, typical: 0.3...1.6, 0.5, ru: ["множитель трения"], en: ["friction scale"], doc: "Во сколько раз трение больше, чем по Чену–Флинну с ходовыми константами. 0,5 подобрано по паспортам трёх моторов: часть его покрывает наполнение, которого не хватает без волн во впуске (S5).", group: "Пределы", level: .expert),
            number("pressureLimit", .pressure, "bar", hard: 10e5...400e5, typical: 60e5...200e5, 120e5, ru: ["предел давления"], en: ["peak pressure limit"], doc: "Пиковое давление в цилиндре, на которое он рассчитан.", group: "Пределы", level: .engineer),
            number("idle", .angularVelocity, "rpm", hard: 100 * .pi / 30...3000 * .pi / 30, typical: 600 * .pi / 30...1200 * .pi / 30, 1000 * .pi / 30, ru: ["нижние обороты стенда", "холостой ход"], en: ["lowest bench speed", "idle"], doc: "С каких оборотов стенд снимает кривые.", group: "Пределы"),
            number("redline", .angularVelocity, "rpm", hard: 500 * .pi / 30...20000 * .pi / 30, typical: 4000 * .pi / 30...9000 * .pi / 30, 7000 * .pi / 30, ru: ["отсечка", "максимальные обороты"], en: ["redline", "rev limit"], doc: "До каких оборотов стенд снимает кривые.", group: "Пределы"),
    ]

    public static let engine = ComponentSpec(
        kind: "engine", names: [.ru: "Двигатель", .uk: "Двигун", .en: "Engine"],
        parameters: geometry + arrangement + valves + timing + breathing + fueling + burning + cooling + limits)

    /// The fuel presets, each by its name and the first of its names in Cyrillic.
    private static let fuelOptions: [(String, [String], [String])] = ChemFuels.all.map { fuel in
        let russian = fuel.aliases.first { $0.range(of: "[А-Яа-я]", options: .regularExpression) != nil } ?? fuel.name
        return (fuel.name, [russian], [fuel.name] + fuel.aliases)
    }

    /// The substances a fuel of one's own may be made of, with "none" for an empty place.
    private static let substances: [(String, [String], [String])] =
        [("none", ["нет"], ["none"])] + ChemSubstances.all.map { substance in (substance.name, Array(substance.aliases.suffix(1)), [substance.name] + substance.aliases) }

    private static let parts: [ParameterSpec] = (1...4).flatMap { index -> [ParameterSpec] in
        [
            choice("part\(index)", substances, index == 1 ? "C8H18" : "none", ru: ["вещество \(index)"], en: ["substance \(index)"], doc: "Вещество из таблицы.", group: "Состав"),
            number("share\(index)", .dimensionless, "%", hard: 0...1, typical: 0...1, index == 1 ? 1 : 0, ru: ["доля \(index)"], en: ["share \(index)"], doc: "Доля вещества по основе смеси.", group: "Состав"),
        ]
    }

    private static let makeUp: [ParameterSpec] = [
        choice("basis", [("mass", ["по массе"], ["by mass"]), ("volume", ["по объёму"], ["by volume"]), ("mole", ["по молям"], ["by mole"])], "mass", ru: ["основа долей"], en: ["basis"], doc: "В чём заданы доли.", group: "Состав"),
        choice("state", [("liquid", ["жидкость"], ["liquid"]), ("gas", ["газ"], ["gas"])], "liquid", ru: ["агрегатное состояние"], en: ["state"], doc: "Жидкость испаряется, газ — нет.", group: "Состав"),
    ]

    private static let ratings: [ParameterSpec] = [("ron", "октановое число по исследовательскому методу", "RON"), ("mon", "октановое число по моторному методу", "MON"), ("cetane", "цетановое число", "cetane number"), ("methaneNumber", "метановое число", "methane number")].map { (key: String, ru: String, en: String) -> ParameterSpec in
        number(key, .dimensionless, "1", hard: 0...150, typical: 0...130, 0, ru: [ru], en: [en], doc: "Измеряется на топливе, не считается из состава; 0 — не задано.", group: "Оценки")
    }

    public static let fuel = ComponentSpec(kind: "fuel", names: [.ru: "Топливо", .uk: "Паливо", .en: "Fuel"], parameters: parts + makeUp + ratings)

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(engine)
        try registry.register(fuel)
    }
}
