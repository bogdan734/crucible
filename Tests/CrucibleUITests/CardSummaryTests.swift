import CrucibleCore
import CrucibleFlow
import Testing

@testable import CrucibleUI

/// What the inspector shows of a substance or a material card of one's own: the estimates with their spreads, the card as the
/// studies read it, and why one does not read.
@Suite struct CardSummaryTests {
    private let registry = FlowKinds.registry

    /// The lines for `id` in a project of `components`, the locale's narrow spaces made plain.
    private func shown(_ id: ComponentID, _ components: [Component]) throws -> (title: String, lines: [String])? {
        var graph = ModelGraph()
        for component in components { graph = try graph.applying(.add(component), registry: registry).graph }
        return CardSummary.lines(of: id, in: graph, registry: registry).map { found in
            (found.title, found.lines.map { $0.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{A0}", with: " ") })
        }
    }

    @Test func aSubstanceIsShownWithItsSpreads() throws {
        // Isobutanol from its structure: each estimate with its spread, the freezing point withheld; typed values said as typed.
        let estimated = try #require(try shown("substance1", [Component(id: "substance1", kind: "substance", name: "Изобутанол", values: ["structure": .text("CC(C)CO")])]))
        #expect(estimated.title == "Оценки" && estimated.lines.first == "C4H10O, 74,1 г/моль, жидкость при комнатной температуре")
        #expect(estimated.lines.contains("Кипение ≈ 115 ± 15 °C, оценка") && estimated.lines.contains("Плотность при 20 °C ≈ 831 ± 41,6 кг/м³, оценка"), "\(estimated.lines)")
        #expect(estimated.lines.contains("Теплоёмкость жидкости при 25 °C ≈ 2 410 ± 379 Дж/(кг·К), оценка"), "\(estimated.lines)")
        #expect(estimated.lines.last == "Замерзание не оценивается: метод групп ошибается в среднем на 25 К — введите измеренное")
        let typed = try #require(try shown("substance1", [
            Component(id: "substance1", kind: "substance", name: "Изобутанол", values: ["structure": .text("CC(C)CO"), "boilingPoint": .number(381.15), "freezingPoint": .number(165.15)]),
        ]))
        #expect(typed.lines.contains("Кипение 108 °C, введено") && typed.lines.last == "Замерзание -108 °C, введено", "\(typed.lines)")
        // A bond outside the groups' thermochemistry leaves the heat of formation unestimated, and the line says what that costs.
        let hydrazine = try #require(try shown("substance1", [Component(id: "substance1", kind: "substance", name: "ММГ", values: ["structure": .text("CNN")])]))
        #expect(hydrazine.lines.contains("Теплота образования не оценивается: связи вне групп метода; без неё вещество не сжечь — введите её"), "\(hydrazine.lines)")
        #expect(!hydrazine.lines.contains { $0.hasPrefix("Теплота образования, газ") })
    }

    @Test func aCardIsShownAsTheStudiesReadIt() throws {
        let steel = Component(
            id: "material1", kind: "material", name: "42CrMo4",
            values: [
                "youngs": .number(210e9), "poisson": .number(0.3), "density": .number(7850), "yieldStrength": .number(750e6), "ultimate": .number(1000e6),
                "endurance": .number(480e6), "conductivity": .number(42),
            ])
        let card = try #require(try shown("material1", [steel]))
        #expect(card.title == "Карточка" && card.lines == [
            "Модуль упругости 210 ГПа, коэффициент Пуассона 0,3, плотность 7 850 кг/м³", "Предел текучести 750 МПа",
            "Предел прочности 1 000 МПа, выносливость 480 МПа на 10 млн циклов", "Теплопроводность 42 Вт/(м·К)",
        ], "\(card.lines)")
        // A composite: its laminate's numbers and what its mixing rules cannot see.
        let glass = Component(
            id: "material1", kind: "material", name: "Стеклопластик",
            values: ["reinforcement": .text("E-glass"), "matrix": .text("epoxy"), "share": .number(0.6), "yieldStrength": .number(200e6)])
        let laminate = try #require(try shown("material1", [glass]))
        #expect(laminate.lines.first == "Модуль упругости 23,4 ГПа, коэффициент Пуассона 0,326, плотность 2 000 кг/м³", "\(laminate.lines)")
        #expect(laminate.lines.last?.contains("delamination") == true)
        // A card that does not read says why.
        let empty = try #require(try shown("material1", [Component(id: "material1", kind: "material", name: "Пустой")]))
        #expect(empty.lines == [
            "Не читается: material Пустой needs its Young's modulus, Poisson's ratio, density, yield strength: a card of one's own is filled from measured numbers",
        ])
    }

    @Test func otherComponentsHaveNoCard() throws {
        #expect(try shown("tunnel", [Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")]) == nil)
        #expect(try shown("nothing", []) == nil)
    }
}
