import CrucibleCore
import CrucibleGeometry
import Foundation

/// A material card of the project read into what the studies take: what is wrong with its numbers refused, what is odd about them said
/// (`docs/research/2026-11-13-chem-own-substance-material-note.md` §9).
public enum CADMaterialCard {
    public struct Problem: Error, Equatable, Sendable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// A card's material, and what is unusual about its numbers, said with every answer that uses them.
    public struct Read: Equatable, Sendable {
        public var material: CADMaterial
        public var warnings: [String]
    }

    /// The families a card may name, by the ids of the kind's choice.
    private static let families: [String: CADFamily] = [
        "carbonSteel": .carbonSteel, "stainlessSteel": .stainlessSteel, "aluminium": .aluminium, "titanium": .titanium, "abs": .abs,
    ]

    /// The card `id` names.
    public static func read(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws(Problem) -> Read {
        guard let component = graph.components[id] else { throw Problem("there is no component \(id.raw)") }
        guard component.kind == MaterialKinds.material.kind else { throw Problem("\(id.raw) is a \(component.kind), not a material") }
        let values = ComponentValues(graph: graph, registry: registry, id: id)
        func given(_ key: String) -> Double? { values.number(key) != 0 ? values.number(key) : nil }
        let name = component.name
        var missing: [String] = []
        for (key, meaning) in [("youngs", "Young's modulus"), ("poisson", "Poisson's ratio"), ("density", "density"), ("yieldStrength", "yield strength")]
        where given(key) == nil {
            missing.append(meaning)
        }
        guard missing.isEmpty else { throw Problem("material \(name) needs its \(missing.joined(separator: ", ")): a card of one's own is filled from measured numbers") }
        let (youngs, poisson, density, yield) = (values.number("youngs"), values.number("poisson"), values.number("density"), values.number("yieldStrength"))
        let source = values.text("source").trimmingCharacters(in: .whitespaces)
        var material = CADMaterial(
            name: name, youngs: youngs, poisson: poisson, density: density, yieldStrength: yield, conductivity: given("conductivity"),
            expansion: given("expansion"), specificHeat: given("specificHeat"), family: families[values.choice("family")])
        if let problem = material.problem() { throw Problem(problem) }
        let ultimate = given("ultimate"), endurance = given("endurance")
        if let ultimate, ultimate < yield { throw Problem("material \(name): its ultimate strength is below its yield strength") }
        if let endurance {
            guard let ultimate else { throw Problem("material \(name): an endurance needs the ultimate strength too, to draw its fatigue line") }
            guard endurance <= ultimate else { throw Problem("material \(name): its endurance is above its ultimate strength") }
            material.fatigue = CADFatigueData(
                ultimate: ultimate, endurance: endurance, enduranceCycles: values.number("enduranceCycles"), limit: values.flag("enduranceLimit"),
                aluminium: material.family == .aluminium, source: source.isEmpty ? "the card of \(name), typed by hand" : source)
        }
        let table = values.text("hotStrength").trimmingCharacters(in: .whitespaces)
        if !table.isEmpty { material.hot = try hotStrength(table, of: name, source: source) }
        var warnings: [String] = []
        let stiffness = youngs / density / 1e6
        if stiffness < 0.1 || stiffness > 200 {
            warnings.append(String(format: "material %@: its stiffness over its density, %.3g MN·m/kg, is outside 0.1 to 200, where the solids one knows lie: a slipped unit?", name, stiffness))
        }
        if let endurance, let ultimate, endurance > 0.6 * ultimate {
            warnings.append("material \(name): its endurance is over 0.6 of its ultimate strength, more than metals reach")
        }
        return Read(material: material, warnings: warnings)
    }

    /// "20 1; 200 0,89; 400 0,65" as the shares of the yield kept at each temperature, °C: rising, from 1, never rising again.
    static func hotStrength(_ text: String, of name: String, source: String) throws(Problem) -> CADHotStrength {
        var rows: [(celsius: Double, share: Double)] = []
        for (index, pair) in text.split(separator: ";").enumerated() {
            let numbers = pair.split(separator: " ").map { Double($0.replacingOccurrences(of: ",", with: ".")) }
            guard numbers.count == 2, let celsius = numbers[0], let share = numbers[1] else {
                throw Problem("material \(name): row \(index + 1) of its hot strength, \"\(pair.trimmingCharacters(in: .whitespaces))\", is not \"°C share\"")
            }
            rows.append((celsius, share))
        }
        guard let first = rows.first, first.share == 1 else { throw Problem("material \(name): its hot strength starts at a share of 1, the yield at room temperature") }
        for (low, high) in zip(rows, rows.dropFirst()) {
            guard high.celsius > low.celsius else { throw Problem("material \(name): the temperatures of its hot strength must rise") }
            guard high.share <= low.share, high.share >= 0 else { throw Problem("material \(name): its hot strength never rises with temperature and stays 0 or more") }
        }
        return CADHotStrength(rows, source: source.isEmpty ? "the card of \(name), typed by hand" : source)
    }

    /// Every card of the project that reads, for the studies to find by name; the cards that do not read are left out, and say why
    /// when a part or a study names them.
    public static func all(in graph: ModelGraph, registry: ComponentRegistry) -> [CADMaterial] {
        graph.components.values.filter { $0.kind == MaterialKinds.material.kind }.sorted { $0.id.raw < $1.id.raw }
            .compactMap { try? read($0.id, in: graph, registry: registry).material }
    }
}
