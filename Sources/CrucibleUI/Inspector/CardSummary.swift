import CrucibleCAD
import CrucibleChem
import CrucibleCore
import CrucibleGeometry
import Foundation

/// What a substance or a material card of one's own comes to, in the words of the window: each estimate with its spread or as typed,
/// what is withheld, and what is wrong or odd; nil for a component of another kind.
enum CardSummary {
    /// The section's title and its lines for `id`.
    static func lines(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> (title: String, lines: [String])? {
        switch graph.components[id]?.kind {
        case ChemKinds.substance.kind?: ("Оценки", substance(id, in: graph, registry: registry))
        case MaterialKinds.material.kind?: ("Карточка", material(id, in: graph, registry: registry))
        default: nil
        }
    }

    /// Each property's words and unit, and how its SI number is shown: a scale, per kilogram rather than per mole where `perMass`, and a
    /// shift for a temperature.
    private static let shown: [(property: ChemProperty, words: String, unit: String, scale: Double, perMass: Bool, shift: Double)] = [
        (.boiling, "Кипение", "°C", 1, false, -273.15), (.density, "Плотность при 20 °C", "кг/м³", 1, false, 0),
        (.evaporationHeat, "Теплота испарения при 25 °C", "кДж/кг", 1e-3, true, 0), (.formationEnthalpy, "Теплота образования, газ", "кДж/моль", 1e-3, false, 0),
        (.formationEnthalpyLiquid, "Теплота образования, жидкость", "кДж/моль", 1e-3, false, 0),
        (.heatCapacityLiquid, "Теплоёмкость жидкости при 25 °C", "Дж/(кг·К)", 1, true, 0), (.heatCapacityGas, "Теплоёмкость газа при 25 °C", "Дж/(кг·К)", 1, true, 0),
        (.viscosity, "Вязкость при 25 °C", "мПа·с", 1e3, false, 0), (.conductivity, "Теплопроводность при 25 °C", "Вт/(м·К)", 1, false, 0),
        (.criticalTemperature, "Критическая температура", "°C", 1, false, -273.15), (.criticalPressure, "Критическое давление", "бар", 1e-5, false, 0),
    ]

    static func substance(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> [String] {
        let substance: ChemSubstance
        do { substance = try ChemKinds.substance(of: id, in: graph, registry: registry) } catch { return ["Не читается: \(error.description)"] }
        let molar = substance.molarMass
        // Elements in the table's order, a count of one left out.
        let formula = ChemElement.allCases.compactMap { element in substance.formula[element].map { "\(element.rawValue)\($0 == 1 ? "" : number($0))" } }.joined()
        var lines = ["\(formula), \(number(molar * 1000)) г/моль, \(substance.liquid == nil ? "газ" : "жидкость") при комнатной температуре"]
        for row in shown {
            guard let estimate = substance.estimated[row.property] else { continue }
            let scale = row.perMass ? row.scale / molar : row.scale, value = number(estimate.value * scale + row.shift)
            lines.append(estimate.typed ? "\(row.words) \(value) \(row.unit), введено" : "\(row.words) ≈ \(value) ± \(number(estimate.spread * scale)) \(row.unit), оценка")
        }
        if substance.estimated[.formationEnthalpy] == nil {
            lines.append("Теплота образования не оценивается: связи вне групп метода; без неё вещество не сжечь — введите её")
        }
        if let freezing = substance.liquid?.freezing {
            lines.append("Замерзание \(number(freezing - 273.15)) °C, введено")
        } else {
            lines.append("Замерзание не оценивается: метод групп ошибается в среднем на 25 К — введите измеренное")
        }
        return lines
    }

    static func material(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> [String] {
        let card: CADMaterial
        do { card = try CADMaterialCard.read(id, in: graph, registry: registry) } catch { return ["Не читается: \(error.description)"] }
        var lines = [
            "Модуль упругости \(number(card.youngs / 1e9)) ГПа, коэффициент Пуассона \(number(card.poisson)), плотность \(number(card.density)) кг/м³",
            "Предел текучести \(number(card.yieldStrength / 1e6)) МПа",
        ]
        if let fatigue = card.fatigue {
            lines.append("Предел прочности \(number(fatigue.ultimate / 1e6)) МПа, выносливость \(number(fatigue.endurance / 1e6)) МПа на \(number(fatigue.enduranceCycles / 1e6)) млн циклов")
        }
        if let conductivity = card.conductivity { lines.append("Теплопроводность \(number(conductivity)) Вт/(м·К)") }
        return lines + card.notes
    }

    /// Three significant digits in the window's locale.
    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...3)).locale(Locale(identifier: "ru_RU")))
    }
}
