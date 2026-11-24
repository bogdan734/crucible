import CrucibleCore
import Foundation

/// The rocket as a component of the model: a single stage, its nose, body and fins, its mass without the motor, a motor from the
/// catalog that sits flush with the tail, and the parachute it comes down on.
public enum RocketKinds {
    private static func number(
        _ key: String, _ dimension: CrucibleCore.Dimension, _ display: UnitSymbol, hard: ClosedRange<Double>, typical: ClosedRange<Double>, _ value: Double,
        ru: [String], en: [String], doc: String, group: String, level: Level = .novice
    ) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: dimension, display: display, hard: hard, typical: typical), defaultValue: .number(value),
            names: [.ru: ru, .en: en], doc: [.ru: doc], group: group, level: level)
    }

    /// A length given and shown in mm, its ranges in mm.
    private static func millimetres(
        _ key: String, _ value: Double, hard: ClosedRange<Double>, typical: ClosedRange<Double>, ru: [String], en: [String], doc: String, group: String,
        level: Level = .novice
    ) -> ParameterSpec {
        number(
            key, .length, "mm", hard: hard.lowerBound / 1000...hard.upperBound / 1000, typical: typical.lowerBound / 1000...typical.upperBound / 1000,
            value / 1000, ru: ru, en: en, doc: doc, group: group, level: level)
    }

    private static let nose: [ParameterSpec] = [
        ParameterSpec(
            key: "noseShape",
            domain: .choice([
                ChoiceOption(id: "cone", names: [.ru: ["конус"], .en: ["cone", "conical"]]),
                ChoiceOption(id: "ogive", names: [.ru: ["оживало", "оживальный"], .en: ["ogive", "tangent ogive"]]),
                ChoiceOption(id: "parabola", names: [.ru: ["парабола", "параболический"], .en: ["parabola", "parabolic"]]),
            ]),
            defaultValue: .choice("ogive"), names: [.ru: ["форма обтекателя", "обтекатель"], .en: ["nose shape", "nose cone"]],
            doc: [.ru: "Форма головного обтекателя; по Барроумену от неё зависит только, где действует его подъёмная сила."], group: "Обтекатель"),
        millimetres("noseLength", 70, hard: 5...5000, typical: 30...1000, ru: ["длина обтекателя"], en: ["nose length"], doc: "Длина головного обтекателя от острия до корпуса.", group: "Обтекатель"),
    ]

    private static let body: [ParameterSpec] = [
        millimetres("diameter", 25, hard: 5...3000, typical: 18...160, ru: ["диаметр корпуса", "калибр"], en: ["body diameter", "caliber"], doc: "Наружный диаметр корпуса; запас устойчивости считается в нём.", group: "Корпус"),
        millimetres("bodyLength", 300, hard: 10...50_000, typical: 150...3000, ru: ["длина корпуса"], en: ["body length", "body tube length"], doc: "Длина корпусной трубы за обтекателем; мотор стоит заподлицо с её задним торцом.", group: "Корпус"),
        number(
            "roughness", .length, "um", hard: 0...1e-3, typical: 2e-6...100e-6, 20e-6, ru: ["шероховатость"], en: ["surface roughness"],
            doc: "Высота неровностей поверхности: 2–5 мкм гладкая краска, 20–60 мкм обычная, 100 мкм грубая.", group: "Корпус", level: .engineer),
        ParameterSpec(
            key: "waveDrag", domain: .words, defaultValue: .text(""), names: [.ru: ["волновое сопротивление"], .en: ["wave drag"]],
            doc: [.ru: "Сопротивление давления на обтекатель выше Маха 1 из расчёта потока (rocket_wave_drag): пары «Мах коэффициент» через точку с запятой, например «1.5 0.11; 2 0.10». Пусто — как у конуса длины и диаметра обтекателя."],
            group: "Корпус", level: .expert),
    ]

    private static let fins: [ParameterSpec] = [
        ParameterSpec(
            key: "finCount", domain: .integer(0...8), defaultValue: .integer(3), names: [.ru: ["число стабилизаторов", "стабилизаторы"], .en: ["fin count", "fins"]],
            doc: [.ru: "3, 4 или 6 — для них верны формулы Барроумена; 0 — корпус без оперения."], group: "Стабилизаторы"),
        millimetres("finRoot", 50, hard: 2...5000, typical: 30...400, ru: ["корневая хорда"], en: ["root chord"], doc: "Хорда стабилизатора у корпуса; его задняя кромка — у заднего торца.", group: "Стабилизаторы"),
        millimetres("finTip", 25, hard: 0...5000, typical: 0...300, ru: ["концевая хорда"], en: ["tip chord"], doc: "Хорда на конце стабилизатора.", group: "Стабилизаторы"),
        millimetres("finSpan", 40, hard: 2...3000, typical: 20...300, ru: ["размах стабилизатора", "высота стабилизатора"], en: ["fin span", "semi-span"], doc: "Высота стабилизатора от корпуса.", group: "Стабилизаторы"),
        millimetres("finSweep", 25, hard: -1000...5000, typical: 0...300, ru: ["стреловидность", "вынос передней кромки"], en: ["sweep length", "leading edge sweep"], doc: "Насколько передняя кромка на конце отстоит назад от её начала у корпуса.", group: "Стабилизаторы"),
        millimetres("finThickness", 2, hard: 0.2...50, typical: 1...8, ru: ["толщина стабилизатора"], en: ["fin thickness"], doc: "Толщина пластины стабилизатора.", group: "Стабилизаторы"),
    ]

    private static let masses: [ParameterSpec] = [
        number("dryMass", .mass, "g", hard: 0.001...100_000, typical: 0.01...30, 0.04, ru: ["масса без мотора", "масса"], en: ["mass without motor", "empty mass"], doc: "Масса ракеты без мотора, с парашютом.", group: "Массы"),
        millimetres("dryCentre", 200, hard: 1...50_000, typical: 50...3000, ru: ["центр масс без мотора", "центр масс"], en: ["centre of mass without motor"], doc: "Центр масс ракеты без мотора, от острия обтекателя.", group: "Массы"),
    ]

    private static let propulsion: [ParameterSpec] = [
        ParameterSpec(
            key: "motor", domain: .choice(RocketMotorCatalog.motors.map { ChoiceOption(id: $0.designation, names: [.ru: [$0.commonName], .en: [$0.commonName, $0.designation]]) }),
            defaultValue: .choice("C6"), names: [.ru: ["мотор", "двигатель"], .en: ["motor"]],
            doc: [.ru: "Мотор из каталога ThrustCurve.org с его кривой тяги и массами; корпус мотора добавляется к массе ракеты."], group: "Мотор"),
    ]

    private static let recovery: [ParameterSpec] = [
        number("parachuteArea", .area, "m2", hard: 0...2000, typical: 0.03...20, 0.1, ru: ["площадь парашюта", "парашют"], en: ["parachute area"], doc: "Площадь купола; 0 — без парашюта.", group: "Парашют"),
        number("parachuteDrag", .dimensionless, "1", hard: 0.1...3, typical: 0.5...1.5, 0.8, ru: ["коэффициент сопротивления парашюта"], en: ["parachute drag coefficient"], doc: "Отнесён к площади купола: около 0,8 у плоского, до 1,5 у крестообразного и купольного.", group: "Парашют", level: .engineer),
        number("parachuteDelay", .time, "s", hard: 0...600, typical: 0...5, 1, ru: ["задержка раскрытия"], en: ["deployment delay"], doc: "Секунды после апогея до раскрытия.", group: "Парашют"),
    ]

    public static let rocket = ComponentSpec(
        kind: "rocket", names: [.ru: "Ракета", .uk: "Ракета", .en: "Rocket"], parameters: nose + body + fins + masses + propulsion + recovery)

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(rocket)
    }
}
