import CrucibleCore

/// A substance of one's own as a component of the model: its structure as SMILES, or its formula alone, the measured values typed
/// for it, and, inside a fuel, its share there. What is not typed is estimated (`ChemEstimates`, `ChemFormula`), each number with its
/// spread.
public enum ChemKinds {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// A measured value that may be typed: 0 stands for "not typed", none of them being 0 for a real substance.
    private static func typed(_ key: String, _ dimension: Dimension, _ display: UnitSymbol, _ hard: ClosedRange<Double>, ru: [String], en: [String], doc: String) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: dimension, display: display, hard: hard, typical: hard), defaultValue: .number(0),
            names: [.ru: ru, .en: en], doc: [.ru: doc + " 0 — не задано."], group: "Измерено", level: .engineer)
    }

    public static let substance = ComponentSpec(
        kind: "substance", names: [.ru: "Вещество", .uk: "Речовина", .en: "Substance"],
        parameters: [
            ParameterSpec(
                key: "structure", domain: .words, defaultValue: .text(""), names: [.ru: ["структура", "SMILES"], .en: ["structure", "SMILES"]],
                doc: [.ru: "Строение молекулы в записи SMILES, например CCO для этанола: по нему оцениваются свойства."], group: "Вещество"),
            ParameterSpec(
                key: "formula", domain: .words, defaultValue: .text(""), names: [.ru: ["формула"], .en: ["formula"]],
                doc: [.ru: "Формула, например C19H36O2, когда строение неизвестно: тогда плотность и теплота испарения жидкости вводятся."], group: "Вещество"),
            ParameterSpec(
                key: "share", domain: .number(dimension: .dimensionless, display: "%", hard: 0...1, typical: 0...1), defaultValue: .number(1),
                names: [.ru: ["доля"], .en: ["share"]], doc: [.ru: "Доля вещества в топливе, внутри которого оно лежит, по основе его смеси."], group: "Вещество"),
            typed("boilingPoint", .temperature, "degC", 0...1500, ru: ["температура кипения"], en: ["boiling point"], doc: "Температура кипения при одной атмосфере."),
            typed("heatingValue", .specificEnergy, "MJ/kg", 0...150e6, ru: ["теплота сгорания", "низшая теплота сгорания"], en: ["lower heating value", "heating value"],
                  doc: "Низшая теплота сгорания вещества как оно есть при комнатной температуре."),
            ParameterSpec(
                key: "formationKnown", domain: .flag, defaultValue: .flag(false), names: [.ru: ["теплота образования задана"], .en: ["heat of formation typed"]],
                doc: [.ru: "Задана ли теплота образования газа: она может быть и нулём, поэтому отмечается отдельно."], group: "Измерено", level: .expert),
            ParameterSpec(
                key: "formationHeat", domain: .number(dimension: .molarEnergy, display: "kJ/mol", hard: -5e6...5e6, typical: -2e6...1e6), defaultValue: .number(0),
                names: [.ru: ["теплота образования"], .en: ["heat of formation"]], doc: [.ru: "Теплота образования газа при 25 °C."], group: "Измерено", level: .expert),
            typed("density", .density, "kg/m3", 0...5000, ru: ["плотность"], en: ["density"], doc: "Плотность жидкости при 20 °C."),
            typed("evaporationHeat", .specificEnergy, "kJ/kg", 0...5e6, ru: ["теплота испарения"], en: ["heat of evaporation"], doc: "Теплота испарения при 25 °C."),
            typed("liquidHeatCapacity", .specificHeat, "J/(kg*K)", 0...1e4, ru: ["теплоёмкость жидкости"], en: ["liquid heat capacity"], doc: "Теплоёмкость жидкости при 25 °C."),
            typed("viscosity", .viscosity, "mPa*s", 0...1e3, ru: ["вязкость"], en: ["viscosity"], doc: "Вязкость жидкости при 25 °C."),
            typed("conductivity", .conductivity, "W/(m*K)", 0...100, ru: ["теплопроводность"], en: ["thermal conductivity"], doc: "Теплопроводность жидкости при 25 °C."),
            typed("freezingPoint", .temperature, "degC", 0...1500, ru: ["температура замерзания"], en: ["freezing point"], doc: "Температура замерзания; по структуре не оценивается."),
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(substance)
    }

    /// The substance `id` names, by its structure when it has one, else by its formula, with what was typed for it; its name is the
    /// component's.
    public static func substance(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws(Problem) -> ChemSubstance {
        guard let component = graph.components[id] else { throw Problem("there is no component \(id.raw)") }
        guard component.kind == substance.kind else { throw Problem("\(id.raw) is a \(component.kind), not a substance") }
        let read = ComponentValues(graph: graph, registry: registry, id: id)
        func number(_ key: String) -> Double? { read.number(key) > 0 ? read.number(key) : nil }
        let (structure, formula) = (read.text("structure").trimmingCharacters(in: .whitespaces), read.text("formula").trimmingCharacters(in: .whitespaces))
        do {
            if !structure.isEmpty {
                let typed = ChemEstimates.Typed(
                    boiling: number("boilingPoint"), formationEnthalpy: read.flag("formationKnown") ? read.number("formationHeat") : nil,
                    lowerHeatingValue: number("heatingValue"), density: number("density"), evaporationHeat: number("evaporationHeat"),
                    heatCapacityLiquid: number("liquidHeatCapacity"), viscosity: number("viscosity"), conductivity: number("conductivity"), freezing: number("freezingPoint"))
                return try ChemEstimates(try ChemStructure(smiles: structure), typed: typed).substance(name: component.name, aliases: [id.raw])
            }
            guard !formula.isEmpty else { throw Problem("substance \(id.raw) has neither a structure nor a formula yet: give its SMILES, like CCO for ethanol") }
            // A formula has no boiling point: it is a liquid when its density and heat of evaporation are typed.
            let liquid = number("density").flatMap { density in number("evaporationHeat").map { ChemFormula.Liquid(density: density, evaporationHeat: $0) } }
            return try ChemFormula(formula, liquid: liquid, lowerHeatingValue: number("heatingValue")).substance(name: component.name, aliases: [id.raw])
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem("substance \(id.raw): \(error)")
        }
    }
}
