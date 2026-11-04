import CrucibleCore

/// A shape from an imported mesh file: its distance volume, scaled from the file's units to metres.
extension ShapeKinds {
    public static let fileUnits: [(id: String, metres: Double, names: [Lang: [String]])] = [
        ("mm", 0.001, [.ru: ["мм", "миллиметры"], .uk: ["мм"], .en: ["mm", "millimetres"]]),
        ("cm", 0.01, [.ru: ["см", "сантиметры"], .uk: ["см"], .en: ["cm", "centimetres"]]),
        ("m", 1, [.ru: ["м", "метры"], .uk: ["м"], .en: ["m", "metres"]]),
        ("in", 0.0254, [.ru: ["дюймы"], .uk: ["дюйми"], .en: ["in", "inches"]]),
    ]

    public static let mesh = ComponentSpec(
        kind: "mesh", names: [.ru: "Сетка из файла", .uk: "Сітка з файлу", .en: "Imported mesh"],
        parameters: [
            ParameterSpec(
                key: "fileName", domain: .text, defaultValue: .text(""), names: [.ru: ["файл"], .uk: ["файл"], .en: ["file"]],
                group: "Сетка"),
            ParameterSpec(
                key: "asset", domain: .text, defaultValue: .text(""), names: [.ru: ["отпечаток файла"], .uk: ["відбиток файлу"], .en: ["file hash"]],
                group: "Сетка", level: .expert),
            ParameterSpec(
                key: "unit", domain: .choice(fileUnits.map { ChoiceOption(id: $0.id, names: $0.names) }), defaultValue: .choice("mm"),
                names: [.ru: ["единицы файла"], .uk: ["одиниці файлу"], .en: ["file units"]],
                doc: [.ru: "В STL единиц нет: обычно это миллиметры."], group: "Сетка"),
            ParameterSpec(
                key: "cells", domain: .integer(32...512), defaultValue: .integer(128),
                names: [.ru: ["точность сетки", "ячеек по длине"], .uk: ["точність сітки"], .en: ["volume cells"]],
                doc: [.ru: "Сколько ячеек поля расстояний на длинную сторону: больше — точнее и медленнее."],
                group: "Сетка", level: .engineer),
        ] + common)
}
