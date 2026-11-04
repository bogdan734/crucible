import CrucibleCore
import Foundation

/// Shapes made from a few engineering numbers: a NACA wing, the Ahmed body, a car body and a wheel.
/// They are ordinary shape nodes: they take children, modes, blends, transforms and formulas like any other.
extension ShapeKinds {
    public static let nacaWing = generator(
        "naca_wing", ru: "Крыло NACA", uk: "Крило NACA", en: "NACA wing",
        [
            ParameterSpec(
                key: "series",
                domain: .choice([
                    ChoiceOption(id: "four", names: [.ru: ["4 цифры", "четырёхзначный"], .uk: ["4 цифри"], .en: ["4-digit", "four digit"]]),
                    ChoiceOption(id: "five", names: [.ru: ["5 цифр", "пятизначный"], .uk: ["5 цифр"], .en: ["5-digit", "five digit"]]),
                ]),
                defaultValue: .choice("four"), names: [.ru: ["серия профиля"], .uk: ["серія профілю"], .en: ["series"]],
                group: "Профиль"),
            fraction("camber", 0, max: 0.095, ru: ["кривизна", "вогнутость"], uk: ["кривизна"], en: ["camber"],
                     doc: "Наибольшая кривизна средней линии, доля хорды (2412: 2 %)."),
            fraction("camberPosition", 0.4, max: 0.9, ru: ["положение кривизны"], uk: ["положення кривизни"], en: ["camber position"],
                     doc: "Где кривизна наибольшая, доля хорды (2412: 40 %)."),
            fraction("thickness", 0.12, max: 0.4, ru: ["толщина профиля", "относительная толщина"], uk: ["товщина профілю"], en: ["thickness"],
                     doc: "Наибольшая толщина, доля хорды (0012: 12 %).", minimum: 0.01),
            ParameterSpec(
                key: "meanLine",
                domain: .choice([210, 220, 230, 240, 250].map {
                    ChoiceOption(id: String($0), names: [.ru: [String($0)], .uk: [String($0)], .en: [String($0)]])
                }),
                defaultValue: .choice("230"), names: [.ru: ["средняя линия 5 цифр"], .uk: ["середня лінія"], .en: ["mean line"]],
                doc: [.ru: "Первые три цифры пятизначного профиля: 230 — наибольшая кривизна на 15 % хорды."], group: "Профиль"),
            ParameterSpec(
                key: "designLift", domain: .number(dimension: .dimensionless, display: "1", hard: 0...1.5, typical: 0.05...0.6),
                defaultValue: .number(0.3), names: [.ru: ["расчётный коэффициент подъёмной силы"], .uk: ["розрахунковий Cy"], .en: ["design lift"]],
                group: "Профиль", level: .expert),
            length("chord", 0.3, ru: ["хорда", "хорда у корня"], uk: ["хорда"], en: ["chord", "root chord"]),
            length("span", 1.2, ru: ["размах"], uk: ["розмах"], en: ["span", "wingspan"]),
            ParameterSpec(
                key: "taper", domain: .number(dimension: .dimensionless, display: "1", hard: 0.05...2, typical: 0.2...1),
                defaultValue: .number(1), names: [.ru: ["сужение"], .uk: ["звуження"], .en: ["taper ratio"]],
                doc: [.ru: "Хорда на конце к хорде у корня."], group: "Крыло"),
            angle("sweep", ru: ["стреловидность"], uk: ["стрілоподібність"], en: ["sweep"], limit: 1.2, doc: "Угол передней кромки назад."),
            angle("twist", ru: ["крутка"], uk: ["крутка"], en: ["twist", "washout"], limit: 0.35,
                  doc: "Поворот концевого профиля вокруг четверти хорды; минус — нос вниз."),
            angle("dihedral", ru: ["поперечное V"], uk: ["поперечне V"], en: ["dihedral"], limit: 0.8, doc: "Подъём консолей."),
        ])

    public static let ahmedBody = generator(
        "ahmed_body", ru: "Тело Ахмеда", uk: "Тіло Ахмеда", en: "Ahmed body",
        [
            length("length", 1.044, ru: ["длина"], uk: ["довжина"], en: ["length"], doc: "С горизонтальным скосом (Ahmed 1984)."),
            length("width", 0.389, ru: ["ширина"], uk: ["ширина"], en: ["width"]),
            length("height", 0.288, ru: ["высота"], uk: ["висота"], en: ["height"]),
            length("frontRadius", 0.1, ru: ["радиус носа"], uk: ["радіус носа"], en: ["front radius"]),
            length("slantLength", 0.222, ru: ["длина скоса"], uk: ["довжина скосу"], en: ["slant length"], doc: "По поверхности скоса."),
            angle("slantAngle", ru: ["угол скоса"], uk: ["кут скосу"], en: ["slant angle"], limit: 1.3, value: 25 * .pi / 180,
                  doc: "Ahmed 1984: 25° — поток почти прилегает, 35° — срывается."),
        ])

    public static let carStyles = [
        ChoiceOption(id: "hatch", names: [.ru: ["хэтчбек"], .uk: ["хетчбек"], .en: ["hatchback"]]),
        ChoiceOption(id: "fastback", names: [.ru: ["фастбэк", "лифтбек"], .uk: ["фастбек"], .en: ["fastback"]]),
        ChoiceOption(id: "sedan", names: [.ru: ["седан"], .uk: ["седан"], .en: ["sedan", "saloon"]]),
    ]

    public static let carBody = generator(
        "car_body", ru: "Кузов", uk: "Кузов", en: "Car body",
        [
            ParameterSpec(
                key: "style", domain: .choice(carStyles), defaultValue: .choice("hatch"),
                names: [.ru: ["тип кузова", "кузов"], .uk: ["тип кузова"], .en: ["body style"]], group: "Кузов"),
            length("length", 4.3, ru: ["длина"], uk: ["довжина"], en: ["length"]),
            length("width", 1.8, ru: ["ширина"], uk: ["ширина"], en: ["width"]),
            length("height", 1.45, ru: ["высота"], uk: ["висота"], en: ["height"]),
            length("clearance", 0.15, ru: ["дорожный просвет", "клиренс"], uk: ["кліренс"], en: ["ground clearance"]),
            length("wheelbase", 2.65, ru: ["колёсная база", "база"], uk: ["колісна база"], en: ["wheelbase"]),
            length("frontOverhang", 0.85, ru: ["передний свес"], uk: ["передній звис"], en: ["front overhang"]),
            length("wheelRadius", 0.32, ru: ["радиус колеса"], uk: ["радіус колеса"], en: ["wheel radius"]),
            length("noseHeight", 0.65, ru: ["высота носа"], uk: ["висота носа"], en: ["nose height"]),
            length("hoodLength", 1.15, ru: ["длина капота"], uk: ["довжина капота"], en: ["hood length"]),
            length("hoodHeight", 0.98, ru: ["высота капота у стекла"], uk: ["висота капота"], en: ["hood height"]),
            angle("windshieldAngle", ru: ["наклон лобового стекла"], uk: ["нахил лобового скла"], en: ["windshield angle"],
                  limit: 1.4, value: 28 * .pi / 180, doc: "От горизонтали.", minimum: 0.2),
            angle("rearWindowAngle", ru: ["наклон заднего стекла"], uk: ["нахил заднього скла"], en: ["rear window angle"],
                  limit: 1.5, value: 55 * .pi / 180, doc: "От горизонтали: хэтч круто, фастбэк полого.", minimum: 0.1),
            length("deckLength", 0.45, ru: ["длина багажника"], uk: ["довжина багажника"], en: ["deck length"], doc: "Только у седана."),
            length("tailHeight", 1.0, ru: ["высота задка"], uk: ["висота задка"], en: ["tail height"]),
            angle("diffuserAngle", ru: ["угол диффузора"], uk: ["кут дифузора"], en: ["diffuser angle"], limit: 0.4, value: 6 * .pi / 180),
            length("beltLine", 0.98, ru: ["линия окон"], uk: ["лінія вікон"], en: ["belt line"]),
            angle("tumblehome", ru: ["завал боковин"], uk: ["завал боковин"], en: ["tumblehome"], limit: 0.6, value: 12 * .pi / 180,
                  doc: "Наклон боковых стёкол внутрь."),
            length("cornerRadius", 0.3, ru: ["скругление углов в плане"], uk: ["заокруглення кутів"], en: ["plan corner radius"]),
            length("archDepth", 0.3, ru: ["глубина колёсной арки"], uk: ["глибина арки"], en: ["wheel arch depth"]),
        ])

    public static let wheel = generator(
        "wheel", ru: "Колесо", uk: "Колесо", en: "Wheel",
        [
            length("radius", 0.32, ru: ["радиус"], uk: ["радіус"], en: ["radius"]),
            length("width", 0.22, ru: ["ширина шины"], uk: ["ширина шини"], en: ["tyre width"]),
            length("shoulder", 0.05, ru: ["скругление шины"], uk: ["заокруглення шини"], en: ["shoulder radius"]),
            ParameterSpec(
                key: "contactPatch", domain: .number(dimension: .length, display: "mm", hard: 0...0.2, typical: 0...0.05),
                defaultValue: .number(0.015),
                names: [.ru: ["высота пятна контакта"], .uk: ["висота плями контакту"], .en: ["contact patch height"]],
                doc: [.ru: "Площадка под шиной до этой высоты: закрывает клин между шиной и дорогой, где вращающаяся стенка иначе загоняет воздух в никуда; 0 — без площадки."],
                group: "Размеры", level: .engineer),
        ])

    static let generators = [nacaWing, ahmedBody, carBody, wheel]

    private static func generator(_ kind: String, ru: String, uk: String, en: String, _ parameters: [ParameterSpec]) -> ComponentSpec {
        ComponentSpec(kind: kind, names: [.ru: ru, .uk: uk, .en: en], parameters: parameters + common)
    }

    private static func length(
        _ key: ParamKey, _ value: Double, ru: [String], uk: [String], en: [String], doc: String? = nil
    ) -> ParameterSpec {
        ParameterSpec(
            key: key, domain: .number(dimension: .length, display: "m", hard: 1e-4...1000, typical: 0.001...20),
            defaultValue: .number(value), names: [.ru: ru, .uk: uk, .en: en], doc: doc.map { [.ru: $0] } ?? [:], group: "Размеры")
    }

    private static func fraction(
        _ key: ParamKey, _ value: Double, max: Double, ru: [String], uk: [String], en: [String], doc: String, minimum: Double = 0
    ) -> ParameterSpec {
        ParameterSpec(
            key: key, domain: .number(dimension: .dimensionless, display: "%", hard: minimum...max, typical: minimum...max),
            defaultValue: .number(value), names: [.ru: ru, .uk: uk, .en: en], doc: [.ru: doc], group: "Профиль")
    }

    private static func angle(
        _ key: ParamKey, ru: [String], uk: [String], en: [String], limit: Double, value: Double = 0, doc: String? = nil,
        minimum: Double? = nil
    ) -> ParameterSpec {
        ParameterSpec(
            key: key, domain: .number(dimension: .dimensionless, display: "deg", hard: (minimum ?? -limit)...limit, typical: (minimum ?? -limit)...limit),
            defaultValue: .number(value), names: [.ru: ru, .uk: uk, .en: en], doc: doc.map { [.ru: $0] } ?? [:], group: "Форма")
    }
}
