import CrucibleCore

/// A material of one's own as a component of the model: a card of measured numbers a person fills from a supplier's sheet or a
/// handbook. Parts name it by its id; the CrucibleCAD module reads it. Nothing of it is estimated: strength, fatigue and corrosion
/// cannot be told from a composition, and a number left at 0 is one not given.
public enum MaterialKinds {
    private static func number(
        _ key: String, _ dimension: Dimension, _ display: UnitSymbol, hard: ClosedRange<Double>, typical: ClosedRange<Double>, default value: Double = 0,
        ru: [String], uk: [String], en: [String], doc: String, group: String, level: Level = .novice
    ) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: dimension, display: display, hard: hard, typical: typical), defaultValue: .number(value),
            names: [.ru: ru, .uk: uk, .en: en], doc: [.ru: doc], group: group, level: level)
    }

    /// The families whose corrosion, creep and ageing the environment rules know, with "none" for a material of no family.
    public static let families: [(id: String, ru: String, en: String)] = [
        ("none", "без семейства", "none"), ("carbonSteel", "углеродистая сталь", "carbon steel"), ("stainlessSteel", "нержавеющая сталь", "stainless steel"),
        ("aluminium", "алюминиевый сплав", "aluminium alloy"), ("titanium", "титановый сплав", "titanium alloy"), ("abs", "ABS-пластик", "ABS"),
    ]

    private static let elasticity: [ParameterSpec] = [
        number(
            "youngs", .pressure, "GPa", hard: 0...1500e9, typical: 0.5e9...450e9, ru: ["модуль упругости", "модуль Юнга"], uk: ["модуль пружності"],
            en: ["Young's modulus", "modulus"], doc: "Модуль упругости при растяжении.", group: "Упругость"),
        number(
            "poisson", .dimensionless, "1", hard: -0.99...0.499, typical: 0.2...0.45, ru: ["коэффициент Пуассона"], uk: ["коефіцієнт Пуассона"],
            en: ["Poisson's ratio"], doc: "Коэффициент Пуассона; 0 — не задан.", group: "Упругость"),
        number(
            "density", .density, "kg/m3", hard: 0...25_000, typical: 500...20_000, ru: ["плотность"], uk: ["густина"], en: ["density"],
            doc: "Плотность: по ней масса и вес детали.", group: "Упругость"),
    ]

    private static let strength: [ParameterSpec] = [
        number(
            "yieldStrength", .pressure, "MPa", hard: 0...5000e6, typical: 10e6...2500e6, ru: ["предел текучести", "допускаемое напряжение"],
            uk: ["межа текучості"], en: ["yield strength", "proof strength", "design stress"],
            doc: "Предел текучести (для металла — условный, 0,2 %); для хрупкого — допускаемое напряжение. По нему запас прочности.", group: "Прочность"),
        number(
            "ultimate", .pressure, "MPa", hard: 0...6000e6, typical: 10e6...3000e6, ru: ["предел прочности", "временное сопротивление"], uk: ["межа міцності"],
            en: ["ultimate strength", "tensile strength"], doc: "Предел прочности при растяжении; 0 — не задан, тогда нет и усталости.", group: "Прочность"),
    ]

    private static let fatigue: [ParameterSpec] = [
        number(
            "endurance", .pressure, "MPa", hard: 0...3000e6, typical: 10e6...1500e6, ru: ["предел выносливости"], uk: ["межа витривалості"],
            en: ["endurance", "fatigue strength"], doc: "Предел выносливости при симметричном цикле на гладком образце; 0 — не задан.", group: "Усталость",
            level: .engineer),
        number(
            "enduranceCycles", .dimensionless, "1", hard: 1e3...1e10, typical: 1e6...5e8, default: 1e7, ru: ["база испытаний", "циклов предела выносливости"],
            uk: ["база випробувань"], en: ["endurance cycles"], doc: "При скольких циклах измерен предел выносливости.", group: "Усталость", level: .engineer),
        ParameterSpec(
            key: "enduranceLimit", domain: .flag, defaultValue: .flag(false), names: [.ru: ["есть предел выносливости"], .uk: ["є межа витривалості"], .en: ["endurance limit"]],
            doc: [.ru: "Ниже предела выносливости материал не устаёт вовсе (сталь, титан); у алюминия такого нет, его линия падает дальше."],
            group: "Усталость", level: .engineer),
    ]

    private static let heat: [ParameterSpec] = [
        number(
            "conductivity", .conductivity, "W/(m*K)", hard: 0...3000, typical: 0.05...500, ru: ["теплопроводность"], uk: ["теплопровідність"],
            en: ["thermal conductivity"], doc: "Теплопроводность; 0 — не задана, тогда деталь не нагреть.", group: "Тепло", level: .engineer),
        number(
            "expansion", .expansion, "um/(m*K)", hard: -50e-6...500e-6, typical: 0.5e-6...200e-6, ru: ["тепловое расширение", "коэффициент расширения"],
            uk: ["теплове розширення"], en: ["thermal expansion"], doc: "Линейное тепловое расширение; 0 — не задано.", group: "Тепло", level: .engineer),
        number(
            "specificHeat", .specificHeat, "J/(kg*K)", hard: 0...20_000, typical: 100...5000, ru: ["теплоёмкость"], uk: ["теплоємність"], en: ["specific heat"],
            doc: "Удельная теплоёмкость; 0 — не задана.", group: "Тепло", level: .engineer),
        ParameterSpec(
            key: "hotStrength", domain: .words, defaultValue: .text(""), names: [.ru: ["прочность при нагреве"], .uk: ["міцність при нагріванні"], .en: ["hot strength"]],
            doc: [.ru: "Какую долю предела текучести материал сохраняет при нагреве: пары «°C доля» через точку с запятой, от 20 °C, например «20 1; 200 0,89; 400 0,65»."],
            group: "Тепло", level: .expert),
    ]

    private static let card: [ParameterSpec] = [
        ParameterSpec(
            key: "family",
            domain: .choice(families.map { ChoiceOption(id: $0.id, names: [.ru: [$0.ru], .en: [$0.en]]) }),
            defaultValue: .choice("none"), names: [.ru: ["семейство"], .uk: ["родина"], .en: ["family"]],
            doc: [.ru: "К какому семейству относится материал: от этого зависят коррозия, ползучесть и старение."], group: "Среда", level: .engineer),
        ParameterSpec(
            key: "source", domain: .words, defaultValue: .text(""), names: [.ru: ["источник"], .uk: ["джерело"], .en: ["source"]],
            doc: [.ru: "Откуда числа: паспорт поставщика, справочник, испытание."], group: "Карточка"),
    ]

    private static let composite: [ParameterSpec] = [
        ParameterSpec(
            key: "reinforcement", domain: .words, defaultValue: .text(""), names: [.ru: ["наполнитель", "волокно"], .uk: ["наповнювач", "волокно"], .en: ["reinforcement", "fibre"]],
            doc: [.ru: "Волокно или частицы композита по имени (E-glass, carbon, aramid, glass beads…): если задано, модуль, плотность и тепло считаются из составляющих."],
            group: "Композит", level: .engineer),
        ParameterSpec(
            key: "matrix", domain: .words, defaultValue: .text(""), names: [.ru: ["связующее", "матрица"], .uk: ["зв'язувальне", "матриця"], .en: ["matrix", "resin"]],
            doc: [.ru: "Связующее композита по имени (epoxy, polyester, polyamide 6, aluminium…)."], group: "Композит", level: .engineer),
        number(
            "share", .dimensionless, "1", hard: 0...1, typical: 0.05...0.7, ru: ["доля наполнителя", "доля волокна"], uk: ["частка наповнювача"],
            en: ["reinforcement share", "fibre share"], doc: "Доля волокна или частиц по объёму.", group: "Композит"),
        number(
            "voids", .dimensionless, "1", hard: 0...0.5, typical: 0...0.05, ru: ["доля пор", "пористость"], uk: ["частка пор"], en: ["voids", "void share"],
            doc: "Доля пор по объёму.", group: "Композит"),
    ]

    public static let material = ComponentSpec(
        kind: "material", names: [.ru: "Материал", .uk: "Матеріал", .en: "Material"],
        parameters: elasticity + strength + fatigue + heat + composite + card)

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(material)
    }
}
