import CrucibleCore
import Foundation

/// Kinds of shape nodes. A node is an ordinary component; the shape nodes under it add to it, cut it or intersect it,
/// each by its own `mode` and `blend`, so the order of children does not matter.
public enum ShapeKinds {
    /// A group is also an assembly when it holds CAD parts: `assembly` is the text the CrucibleCAD module reads, naming the
    /// part that stays put and the mates between the others.
    public static let group = kind(
        "group", ru: "Группа", uk: "Група", en: "Group",
        [
            ParameterSpec(
                key: "assembly", domain: .text, defaultValue: .text(""),
                names: [.ru: ["сопряжения", "сборка"], .uk: ["спряження", "збірка"], .en: ["mates", "assembly"]],
                doc: [.ru: "Какая деталь неподвижна и как остальные сопряжены с ней и друг с другом."], group: "CAD", level: .expert)
        ])

    public static let sphere = kind(
        "sphere", ru: "Сфера", uk: "Сфера", en: "Sphere",
        [length("radius", 0.5, ru: ["радиус"], uk: ["радіус"], en: ["radius"])])

    public static let box = kind(
        "box", ru: "Брусок", uk: "Брусок", en: "Box",
        [
            length("sizeX", 1, ru: ["длина", "размер по x"], uk: ["довжина", "розмір за x"], en: ["length", "size x"]),
            length("sizeY", 0.6, ru: ["ширина", "размер по y"], uk: ["ширина", "розмір за y"], en: ["width", "size y"]),
            length("sizeZ", 0.4, ru: ["высота", "размер по z"], uk: ["висота", "розмір за z"], en: ["height", "size z"]),
        ])

    public static let cylinder = kind(
        "cylinder", ru: "Цилиндр", uk: "Циліндр", en: "Cylinder",
        [
            length("radius", 0.25, ru: ["радиус"], uk: ["радіус"], en: ["radius"]),
            length("length", 1, ru: ["длина", "высота"], uk: ["довжина", "висота"], en: ["length", "height"]),
        ])

    public static let cone = kind(
        "cone", ru: "Конус", uk: "Конус", en: "Cone",
        [
            length("radius1", 0.3, ru: ["нижний радиус", "радиус основания"], uk: ["нижній радіус"], en: ["bottom radius"]),
            length("radius2", 0, ru: ["верхний радиус", "радиус вершины"], uk: ["верхній радіус"], en: ["top radius"], allowsZero: true),
            length("length", 0.8, ru: ["высота", "длина"], uk: ["висота", "довжина"], en: ["height", "length"]),
        ])

    public static let torus = kind(
        "torus", ru: "Тор", uk: "Тор", en: "Torus",
        [
            length("majorRadius", 0.4, ru: ["радиус кольца"], uk: ["радіус кільця"], en: ["ring radius", "major radius"]),
            length("minorRadius", 0.12, ru: ["радиус сечения", "толщина кольца"], uk: ["радіус перерізу"], en: ["tube radius", "minor radius"]),
        ])

    public static let capsule = kind(
        "capsule", ru: "Капсула", uk: "Капсула", en: "Capsule",
        [
            length("radius", 0.2, ru: ["радиус"], uk: ["радіус"], en: ["radius"]),
            length("length", 0.8, ru: ["длина прямой части"], uk: ["довжина прямої частини"], en: ["straight length"], allowsZero: true),
        ])

    public static let ellipsoid = kind(
        "ellipsoid", ru: "Эллипсоид", uk: "Еліпсоїд", en: "Ellipsoid",
        [
            length("sizeX", 1, ru: ["длина", "размер по x"], uk: ["довжина"], en: ["length", "size x"]),
            length("sizeY", 0.6, ru: ["ширина", "размер по y"], uk: ["ширина"], en: ["width", "size y"]),
            length("sizeZ", 0.4, ru: ["высота", "размер по z"], uk: ["висота"], en: ["height", "size z"]),
        ])

    public static let extrude = kind(
        "extrude", ru: "Вытягивание эскиза", uk: "Витягування ескізу", en: "Extrusion",
        [
            profile("profile", [[-0.5, -0.3], [0.5, -0.3], [0.5, -0.1], [-0.3, -0.1], [-0.3, 0.3], [-0.5, 0.3]],
                    ru: ["эскиз", "профиль", "контур"], uk: ["ескіз", "профіль"], en: ["sketch", "profile"]),
            length("depth", 0.2, ru: ["глубина", "толщина", "длина вытягивания", "высота"], uk: ["глибина", "товщина", "висота"], en: ["depth", "thickness", "height"]),
            smooth,
        ])

    public static let revolve = kind(
        "revolve", ru: "Тело вращения", uk: "Тіло обертання", en: "Revolution",
        [
            profile("profile", [[0, -0.4], [0.3, -0.4], [0.35, -0.2], [0.2, 0.2], [0.25, 0.4], [0, 0.4]],
                    ru: ["эскиз", "профиль", "контур"], uk: ["ескіз", "профіль"], en: ["sketch", "profile"]),
            ParameterSpec(
                key: "angle",
                domain: .number(dimension: .dimensionless, display: "deg", hard: 0.001...(2 * .pi), typical: 0.001...(2 * .pi)),
                defaultValue: .number(2 * .pi),
                names: [.ru: ["угол вращения", "угол"], .uk: ["кут обертання", "кут"], .en: ["sweep angle", "angle"]],
                doc: [.ru: "Эскиз лежит в плоскости (радиус, высота) и вращается вокруг оси z."], group: "Форма"),
            smooth,
        ])

    public static let loft = kind(
        "loft", ru: "Переход между эскизами", uk: "Перехід між ескізами", en: "Loft",
        [
            profile("profile", [[-0.4, -0.4], [0.4, -0.4], [0.4, 0.4], [-0.4, 0.4]],
                    ru: ["нижний эскиз", "эскиз"], uk: ["нижній ескіз"], en: ["bottom sketch"]),
            profile("profileTop", [[-0.2, -0.2], [0.2, -0.2], [0.2, 0.2], [-0.2, 0.2]],
                    ru: ["верхний эскиз"], uk: ["верхній ескіз"], en: ["top sketch"]),
            length("height", 0.6, ru: ["высота"], uk: ["висота"], en: ["height"]),
            smooth,
        ])

    public static let all = [group, sphere, box, cylinder, cone, torus, capsule, ellipsoid, extrude, revolve, loft] + generators + [mesh, cadPart]

    private static let kinds = Set(all.map(\.kind))

    public static func isShape(_ kind: String) -> Bool { kinds.contains(kind) }

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        for spec in all { try registry.register(spec) }
    }

    /// The shape kinds alone, for tools and tests that need no other physics.
    public static let registry: ComponentRegistry = {
        var registry = ComponentRegistry()
        do { try register(in: &registry) } catch { preconditionFailure("shape kinds contradict themselves: \(error)") }
        return registry
    }()

    // MARK: Parameters every node has

    public static let modeOptions = [
        ChoiceOption(id: "add", names: [.ru: ["добавить", "объединить"], .uk: ["додати", "об'єднати"], .en: ["add", "union"]]),
        ChoiceOption(id: "cut", names: [.ru: ["вырезать", "вычесть", "отверстие"], .uk: ["вирізати", "відняти"], .en: ["cut", "subtract", "hole"]]),
        ChoiceOption(id: "intersect", names: [.ru: ["пересечь", "пересечение"], .uk: ["перетнути", "перетин"], .en: ["intersect"]]),
    ]

    static let common: [ParameterSpec] = [
        ParameterSpec(
            key: "mode", domain: .choice(modeOptions), defaultValue: .choice("add"),
            names: [.ru: ["действие", "режим"], .uk: ["дія", "режим"], .en: ["operation", "mode"]],
            doc: [.ru: "Что узел делает с родителем: добавляет, вырезает или оставляет только общее."], group: "Сборка"),
        ParameterSpec(
            key: "blend", domain: .number(dimension: .length, display: "mm", hard: 0...10, typical: 0...0.5),
            defaultValue: .number(0),
            names: [.ru: ["сглаживание", "радиус сглаживания"], .uk: ["згладжування"], .en: ["blend", "blend radius"]],
            doc: [.ru: "Радиус плавного перехода к родителю; 0 — острый стык."], group: "Сборка"),
        position("x"), position("y"), position("z"),
        angle("rx", "x"), angle("ry", "y"), angle("rz", "z"),
        ParameterSpec(
            key: "scale", domain: .number(dimension: .dimensionless, display: "1", hard: 0.001...1000, typical: 0.01...100),
            defaultValue: .number(1), names: [.ru: ["масштаб"], .uk: ["масштаб"], .en: ["scale"]], group: "Положение",
            level: .engineer),
        ParameterSpec(
            key: "mirror",
            domain: .choice([
                ChoiceOption(id: "none", names: [.ru: ["нет"], .uk: ["немає"], .en: ["none"]]),
                ChoiceOption(id: "x", names: [.ru: ["по x"], .uk: ["за x"], .en: ["x"]]),
                ChoiceOption(id: "y", names: [.ru: ["по y"], .uk: ["за y"], .en: ["y"]]),
                ChoiceOption(id: "z", names: [.ru: ["по z"], .uk: ["за z"], .en: ["z"]]),
            ]),
            defaultValue: .choice("none"),
            names: [.ru: ["зеркало", "отразить"], .uk: ["дзеркало"], .en: ["mirror"]],
            doc: [.ru: "Добавляет зеркальную копию относительно плоскости родителя."], group: "Сборка"),
        ParameterSpec(
            key: "shell", domain: .number(dimension: .length, display: "mm", hard: 0...10, typical: 0...0.1),
            defaultValue: .number(0),
            names: [.ru: ["толщина стенки", "оболочка", "полый"], .uk: ["товщина стінки"], .en: ["wall thickness", "shell"]],
            doc: [.ru: "0 — сплошное тело, иначе полое со стенкой этой толщины."], group: "Форма", level: .engineer),
        ParameterSpec(
            key: "round", domain: .number(dimension: .length, display: "mm", hard: 0...10, typical: 0...0.2),
            defaultValue: .number(0),
            names: [.ru: ["скругление", "радиус скругления"], .uk: ["заокруглення"], .en: ["rounding", "fillet"]],
            doc: [.ru: "Скругляет все рёбра, тело становится больше на этот радиус."], group: "Форма", level: .engineer),
        ParameterSpec(
            key: "arrayCount", domain: .integer(1...1000), defaultValue: .integer(1),
            names: [.ru: ["число копий", "массив"], .uk: ["кількість копій"], .en: ["copies", "array count"]],
            group: "Сборка", level: .engineer),
        ParameterSpec(
            key: "arraySpacing", domain: .number(dimension: .length, display: "m", hard: 0...1000, typical: 0...10),
            defaultValue: .number(0.5),
            names: [.ru: ["шаг копий"], .uk: ["крок копій"], .en: ["array spacing"]],
            doc: [.ru: "Копии идут вдоль своей оси x."], group: "Сборка", level: .engineer),
        ParameterSpec(
            key: "heat", domain: .number(dimension: .power, display: "W", hard: 0...1e6, typical: 0...1000), defaultValue: .number(0),
            names: [.ru: ["тепловыделение", "мощность нагрева", "нагрев"], .uk: ["тепловиділення", "потужність нагріву"], .en: ["heat output", "heat", "power dissipated"]],
            doc: [.ru: "Тепло, которое тело в трубе выделяет всем объёмом; 0 — не греется. Считает только эталонный прогон трубы (OpenFOAM): воздух уносит тепло, тело проводит его к поверхности."],
            group: "Тепло", level: .engineer),
        ParameterSpec(
            key: "conductivity", domain: .number(dimension: .conductivity, display: "W/(m*K)", hard: 0...5000, typical: 0.1...400), defaultValue: .number(0),
            names: [.ru: ["теплопроводность"], .uk: ["теплопровідність"], .en: ["thermal conductivity", "conductivity"]],
            doc: [.ru: "Теплопроводность материала тела; 0 — не задана, и нагретое тело без неё не считается."], group: "Тепло", level: .engineer),
    ]

    private static let smooth = ParameterSpec(
        key: "smooth", domain: .flag, defaultValue: .flag(false),
        names: [.ru: ["сгладить эскиз", "сплайн"], .uk: ["згладити ескіз"], .en: ["smooth sketch", "spline"]],
        group: "Форма")

    private static func kind(_ kind: String, ru: String, uk: String, en: String, _ parameters: [ParameterSpec] = []) -> ComponentSpec {
        ComponentSpec(kind: kind, names: [.ru: ru, .uk: uk, .en: en], parameters: parameters + common)
    }

    private static func length(
        _ key: ParamKey, _ value: Double, ru: [String], uk: [String], en: [String], allowsZero: Bool = false
    ) -> ParameterSpec {
        ParameterSpec(
            key: key,
            domain: .number(dimension: .length, display: "m", hard: (allowsZero ? 0 : 1e-5)...1000, typical: 0.001...20),
            defaultValue: .number(value), names: [.ru: ru, .uk: uk, .en: en], group: "Форма")
    }

    private static func profile(_ key: ParamKey, _ points: [SIMD2<Double>], ru: [String], uk: [String], en: [String]) -> ParameterSpec {
        ParameterSpec(
            key: key, domain: .profile(minPoints: 3, maxPoints: Profile.capacity), defaultValue: .points(points),
            names: [.ru: ru, .uk: uk, .en: en], group: "Форма")
    }

    private static func position(_ key: ParamKey) -> ParameterSpec {
        ParameterSpec(
            key: key, domain: .number(dimension: .length, display: "m", hard: -10_000...10_000, typical: -50...50),
            defaultValue: .number(0),
            names: [.ru: ["положение \(key.raw)", "сдвиг по \(key.raw)"], .uk: ["положення \(key.raw)"], .en: ["position \(key.raw)"]],
            group: "Положение")
    }

    private static func angle(_ key: ParamKey, _ axis: String) -> ParameterSpec {
        ParameterSpec(
            key: key, domain: .number(dimension: .dimensionless, display: "deg", hard: -2 * .pi...2 * .pi, typical: -2 * .pi...2 * .pi),
            defaultValue: .number(0),
            names: [.ru: ["поворот вокруг \(axis)", "угол \(axis)"], .uk: ["поворот навколо \(axis)"], .en: ["rotation \(axis)"]],
            group: "Положение")
    }
}
