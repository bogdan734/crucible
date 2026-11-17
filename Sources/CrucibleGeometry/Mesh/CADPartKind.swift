import CrucibleCore
import CryptoKit
import Foundation

/// A part drawn as a CAD recipe: FreeCAD builds its solid, and the wind tunnel sees the mesh it gives, like an imported file.
/// The recipe is text the CrucibleCAD module writes and reads; the numbers it names are the component's own parameters.
extension ShapeKinds {
    public static let cadPart = ComponentSpec(
        kind: "cad_part", names: [.ru: "Деталь CAD", .uk: "Деталь CAD", .en: "CAD part"],
        parameters: [
            ParameterSpec(
                key: "recipe", domain: .text, defaultValue: .text(""), names: [.ru: ["рецепт"], .uk: ["рецепт"], .en: ["recipe"]],
                doc: [.ru: "Список операций детали: эскизы, выдавливание, вырезы, скругления."], group: "CAD", level: .expert),
            ParameterSpec(
                key: "material",
                domain: .choice([
                    ChoiceOption(id: "none", names: [.ru: ["не задан", "без материала"], .uk: ["не задано"], .en: ["none", "no material"]]),
                    ChoiceOption(id: "steel", names: [.ru: ["сталь"], .uk: ["сталь"], .en: ["steel"]]),
                    ChoiceOption(id: "stainless steel", names: [.ru: ["нержавеющая сталь", "нержавейка"], .uk: ["нержавіюча сталь"], .en: ["stainless steel"]]),
                    ChoiceOption(id: "aluminium", names: [.ru: ["алюминий"], .uk: ["алюміній"], .en: ["aluminium", "aluminum"]]),
                    ChoiceOption(id: "titanium", names: [.ru: ["титан"], .uk: ["титан"], .en: ["titanium"]]),
                    ChoiceOption(id: "ABS", names: [.ru: ["ABS-пластик", "пластик"], .uk: ["ABS-пластик", "пластик"], .en: ["ABS", "plastic"]]),
                ]),
                defaultValue: .choice("none"), names: [.ru: ["материал"], .uk: ["матеріал"], .en: ["material"]],
                doc: [.ru: "Из чего деталь: по плотности считаются масса и моменты инерции, по пределу текучести — запас прочности."],
                group: "CAD", level: .engineer),
            ParameterSpec(
                key: "materialCard", domain: .words, defaultValue: .text(""),
                names: [.ru: ["карточка материала", "свой материал"], .uk: ["картка матеріалу", "свій матеріал"], .en: ["material card", "own material"]],
                doc: [.ru: "Id своего материала (компонент «Материал»): если задан, деталь сделана из него, а не из материала списка."],
                group: "CAD", level: .engineer),
            ParameterSpec(
                key: "section",
                domain: .choice([
                    ChoiceOption(id: "cut", names: [.ru: ["разрезать", "штриховать"], .uk: ["розрізати", "штрихувати"], .en: ["cut", "hatched"]]),
                    ChoiceOption(id: "whole", names: [.ru: ["целиком", "не разрезать"], .uk: ["цілком", "не розрізати"], .en: ["whole", "unhatched"]]),
                ]),
                defaultValue: .choice("cut"), names: [.ru: ["продольный разрез"], .uk: ["поздовжній розріз"], .en: ["section", "lengthwise section"]],
                doc: [.ru: "Как деталь выглядит на разрезе вдоль её длины: «целиком» — вал, шпонка и штифт не штрихуются, как принято на чертежах (болты, гайки и шайбы так рисуются сами)."],
                group: "CAD", level: .engineer),
            ParameterSpec(
                key: "cells", domain: .integer(32...512), defaultValue: .integer(128),
                names: [.ru: ["точность сетки", "ячеек по длине"], .uk: ["точність сітки"], .en: ["volume cells"]],
                doc: [.ru: "Сколько ячеек поля расстояний на длинную сторону: больше — точнее и медленнее."],
                group: "CAD", level: .engineer),
        ] + common)

    /// The numbers the recipe sees, one per parameter the owner added to the part: lengths in millimetres, angles in
    /// degrees, anything else as stored. Nil while a formula does not evaluate.
    public static func cadNumbers(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> [String: Double]? {
        guard let component = graph.components[id] else { return nil }
        var numbers: [String: Double] = [:]
        for parameter in component.custom {
            guard case .number(let si)? = graph.value(of: id, key: parameter.key, registry: registry),
                case let .number(dimension, display, _, _)? = parameter.spec?.domain
            else { return nil }
            numbers[parameter.key.raw] = dimension == .length ? si * 1000 : display == "deg" ? si * 180 / .pi : si
        }
        return numbers
    }

    /// What the part's mesh is stored under: the same recipe and numbers always give the same key, so a change that is
    /// undone finds its old mesh again and nothing is built twice.
    public static func cadPartKey(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> String? {
        guard case .text(let recipe)? = graph.value(of: id, key: "recipe", registry: registry),
            let numbers = cadNumbers(of: id, in: graph, registry: registry)
        else { return nil }
        let lines = numbers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let digest = SHA256.hash(data: Data((["cad-part-1", recipe] + lines).joined(separator: "\n").utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
