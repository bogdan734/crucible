import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleCAD

/// A material card of one's own read into what the studies take: its numbers, what is refused and what is said about them.
@Suite struct CADMaterialCardTests {
    private var registry: ComponentRegistry {
        var registry = ComponentRegistry()
        do { try MaterialKinds.register(in: &registry) } catch { Issue.record("\(error)") }
        return registry
    }

    /// 42CrMo4, quenched and tempered, as a supplier's sheet might give it.
    private let steel: [ParamKey: ParamValue] = [
        "youngs": .number(210e9), "poisson": .number(0.3), "density": .number(7850), "yieldStrength": .number(750e6), "ultimate": .number(1000e6),
        "endurance": .number(480e6), "enduranceCycles": .number(1e7), "enduranceLimit": .flag(true), "conductivity": .number(42), "expansion": .number(11.1e-6),
        "specificHeat": .number(460), "family": .choice("carbonSteel"), "source": .text("supplier's sheet"),
    ]

    private func read(_ values: [ParamKey: ParamValue], name: String = "42CrMo4") throws -> CADMaterialCard.Read {
        let graph = try ModelGraph().applying(.add(Component(id: "material1", kind: "material", name: name, values: values)), registry: registry).graph
        return try CADMaterialCard.read("material1", in: graph, registry: registry)
    }

    @Test func aFullCardIsReadIntoEveryStudysNumbers() throws {
        let found = try read(steel), material = found.material
        #expect(material == CADMaterial(
            name: "42CrMo4", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 750e6, conductivity: 42, expansion: 11.1e-6, specificHeat: 460,
            fatigue: CADFatigueData(ultimate: 1000e6, endurance: 480e6, enduranceCycles: 1e7, limit: true, aluminium: false, source: "supplier's sheet"),
            family: .carbonSteel))
        #expect(found.warnings.isEmpty)
        // An aluminium card's fatigue line is an aluminium's.
        var alloy = steel
        alloy["family"] = .choice("aluminium")
        (alloy["youngs"], alloy["density"], alloy["yieldStrength"], alloy["ultimate"], alloy["endurance"]) = (.number(71e9), .number(2810), .number(460e6), .number(540e6), .number(160e6))
        #expect(try read(alloy, name: "7075-T6").material.fatigue?.aluminium == true)
    }

    @Test func onlyTheFourNumbersAreNeeded() throws {
        // Modulus, Poisson's ratio, density and yield: no heat, no fatigue, no family, no hot table, and the source said to be by hand.
        let bare = try read(["youngs": .number(3.3e9), "poisson": .number(0.37), "density": .number(1240), "yieldStrength": .number(50e6)], name: "PLA")
        #expect(bare.material == CADMaterial(name: "PLA", youngs: 3.3e9, poisson: 0.37, density: 1240, yieldStrength: 50e6))
        // A missing one is named with the others missing.
        #expect(throws: CADMaterialCard.Problem("material PLA needs its Poisson's ratio, yield strength: a card of one's own is filled from measured numbers")) {
            try read(["youngs": .number(3.3e9), "density": .number(1240)], name: "PLA")
        }
    }

    @Test func numbersThatCannotBeAreRefused() throws {
        var card = steel
        card["ultimate"] = .number(700e6)
        #expect(throws: CADMaterialCard.Problem("material 42CrMo4: its ultimate strength is below its yield strength")) { try read(card) }
        card = steel
        card["endurance"] = .number(1100e6)
        #expect(throws: CADMaterialCard.Problem("material 42CrMo4: its endurance is above its ultimate strength")) { try read(card) }
        card = steel
        card["ultimate"] = .number(0)
        #expect(throws: CADMaterialCard.Problem("material 42CrMo4: an endurance needs the ultimate strength too, to draw its fatigue line")) { try read(card) }
        card = steel
        card["poisson"] = .number(0.499)
        #expect(throws: CADMaterialCard.Problem("material 42CrMo4 needs a positive modulus, density and yield strength and a Poisson's ratio between 0 and 0.5")) {
            try read(card.merging(["poisson": .number(-0.2)]) { $1 })
        }
        #expect(try read(card).material.poisson == 0.499)
        // At the limits it still reads: an ultimate strength equal to the yield (a brittle material's), an endurance equal to the ultimate.
        card = steel
        card["ultimate"] = .number(750e6)
        card["endurance"] = .number(750e6)
        #expect(try read(card).material.fatigue?.endurance == 750e6)
        let graph = try ModelGraph().applying(.add(Component(id: "material1", kind: "material", name: "x", values: steel)), registry: registry).graph
        #expect(throws: CADMaterialCard.Problem("there is no component other")) { try CADMaterialCard.read("other", in: graph, registry: registry) }
        // A component of another kind is no card.
        var shapes = ShapeKinds.registry
        try MaterialKinds.register(in: &shapes)
        let boxed = try ModelGraph().applying(.add(Component(id: "box1", kind: "box", name: "Куб")), registry: shapes).graph
        #expect(throws: CADMaterialCard.Problem("box1 is a box, not a material")) { try CADMaterialCard.read("box1", in: boxed, registry: shapes) }
    }

    @Test func aHotTableIsReadAndChecked() throws {
        var card = steel
        card["hotStrength"] = .text("20 1; 200 0,89; 400 0.65 ;600 0.3")
        let hot = try #require(try read(card).material.hot)
        #expect(hot.rows.map(\.celsius) == [20, 200, 400, 600] && hot.rows.map(\.share) == [1, 0.89, 0.65, 0.3] && hot.source == "supplier's sheet")
        // Without a source the card says it was typed by hand.
        var unsourced = card
        unsourced["source"] = .text(" ")
        #expect(try read(unsourced).material.hot?.source == "the card of 42CrMo4, typed by hand" && read(unsourced).material.fatigue?.source == "the card of 42CrMo4, typed by hand")
        #expect(abs(try #require(hot.share(atKelvin: 300 + CADHeatStudy.zeroCelsius)) - 0.77) < 1e-12)
        let wrong: [(String, String)] = [
            ("20 0.9; 200 0.8", "material 42CrMo4: its hot strength starts at a share of 1, the yield at room temperature"),
            ("20 1; 200 0.9; 150 0.8", "material 42CrMo4: the temperatures of its hot strength must rise"),
            ("20 1; 200 0.8; 400 0.9", "material 42CrMo4: its hot strength never rises with temperature and stays 0 or more"),
            ("20 1; 200 hot", "material 42CrMo4: row 2 of its hot strength, \"200 hot\", is not \"°C share\""),
            ("20 1; 200 -0.1", "material 42CrMo4: its hot strength never rises with temperature and stays 0 or more"),
        ]
        for (text, reason) in wrong {
            card["hotStrength"] = .text(text)
            #expect(throws: CADMaterialCard.Problem(reason), "\(text)") { try read(card) }
        }
    }

    @Test func oddNumbersAreSaid() throws {
        // A modulus typed in MPa as if GPa: the stiffness over the density is far below any solid's. An endurance over 0.6 of the
        // ultimate strength is more than metals reach. Both still read.
        var card = steel
        card["youngs"] = .number(210e6)
        #expect(try read(card).warnings == ["material 42CrMo4: its stiffness over its density, 0.0268 MN·m/kg, is outside 0.1 to 200, where the solids one knows lie: a slipped unit?"])
        card = steel
        card["endurance"] = .number(700e6)
        #expect(try read(card).warnings == ["material 42CrMo4: its endurance is over 0.6 of its ultimate strength, more than metals reach"])
        // A density typed in g/cm³: far above any solid's stiffness over density.
        card = steel
        card["density"] = .number(7.85)
        #expect(try read(card).warnings == ["material 42CrMo4: its stiffness over its density, 2.68e+04 MN·m/kg, is outside 0.1 to 200, where the solids one knows lie: a slipped unit?"])
    }

    @Test func theProjectsCardsAreFoundByNameAndTheBrokenLeftOut() throws {
        var graph = ModelGraph()
        for (id, name, values) in [("material2", "Второй", steel), ("material1", "Первый", steel), ("material3", "Пустой", [:])] {
            graph = try graph.applying(.add(Component(id: ComponentID(id), kind: "material", name: name, values: values)), registry: registry).graph
        }
        #expect(CADMaterialCard.all(in: graph, registry: registry).map(\.name) == ["Первый", "Второй"])
    }

    @Test func aCardIsTypedInItsUnits() throws {
        // Each number as a person writes it from a sheet, in its unit or with none (then its display unit).
        let cases: [(String, String, Double)] = [
            ("youngs", "210 ГПа", 210e9), ("youngs", "210", 210e9), ("youngs", "210000 MPa", 210e9), ("density", "7850 кг/м³", 7850), ("yieldStrength", "750", 750e6),
            ("ultimate", "1 GPa", 1e9), ("expansion", "11,1 мкм/(м·К)", 11.1e-6), ("expansion", "1.11e-5 1/K", 11.1e-6), ("conductivity", "42 Вт/(м·К)", 42),
            ("specificHeat", "0,46 кДж/(кг·К)", 460), ("enduranceCycles", "1e7", 1e7),
        ]
        for (key, text, si) in cases {
            let parameter = try #require(MaterialKinds.material.parameters.first { $0.key.raw == key })
            guard case .number(let value) = try parameter.domain.value(from: text) else { Issue.record("\(key) \(text)"); continue }
            #expect(abs(value - si) <= 1e-9 * abs(si), "\(key) \(text): \(value)")
        }
        // The hot table and the source are words, typed as written.
        for (key, text) in [("hotStrength", "20 1; 200 0,89"), ("source", "паспорт поставщика")] {
            let parameter = try #require(MaterialKinds.material.parameters.first { $0.key.raw == key })
            #expect(try parameter.domain.value(from: text) == .text(text), "\(key)")
        }
    }

    @Test func everyNameOfACardParameterFindsIt() throws {
        // Fourteen parameters, each found by each of its names; a new card holds nothing but the endurance's usual 1e7 cycles.
        let spec = MaterialKinds.material
        #expect(spec.parameters.count == 14 && Set(spec.parameters.map(\.key.raw)).count == 14)
        let graph = try ModelGraph().applying(.add(Component(id: "material1", kind: "material", name: "Новый")), registry: registry).graph
        let component = try #require(graph.components["material1"])
        for parameter in spec.parameters {
            for name in parameter.names.values.flatMap({ $0 }) {
                #expect(graph.parameter(named: name, of: component, registry: registry)?.key == parameter.key, "\(name)")
            }
        }
        let values = ComponentValues(graph: graph, registry: registry, id: "material1")
        #expect(values.number("youngs") == 0 && values.number("enduranceCycles") == 1e7 && !values.flag("enduranceLimit") && values.choice("family") == "none")
        #expect(throws: CADMaterialCard.Problem("material Новый needs its Young's modulus, Poisson's ratio, density, yield strength: a card of one's own is filled from measured numbers")) {
            try CADMaterialCard.read("material1", in: graph, registry: registry)
        }
    }

    @Test func aPartIsMadeOfTheCardItNames() throws {
        // The card it names wins over the table's material it chose; without a card the choice holds; with neither, nothing. A card
        // that is not there, or a component that is no card, is said.
        var registry = ShapeKinds.registry
        try MaterialKinds.register(in: &registry)
        var graph = ModelGraph()
        for component in [
            Component(id: "material1", kind: "material", name: "42CrMo4", values: steel),
            Component(id: "part1", kind: "cad_part", name: "Вал", values: ["materialCard": .text(" material1 "), "material": .choice("aluminium")]),
            Component(id: "part2", kind: "cad_part", name: "Ось", values: ["material": .choice("steel")]),
            Component(id: "part3", kind: "cad_part", name: "Пустая"),
            Component(id: "part4", kind: "cad_part", name: "Чужая", values: ["materialCard": .text("nope")]),
            Component(id: "part5", kind: "cad_part", name: "Не та", values: ["materialCard": .text("part2")]),
        ] {
            graph = try graph.applying(.add(component), registry: registry).graph
        }
        func material(_ id: ComponentID) throws -> CADMaterial? {
            guard let component = graph.components[id] else { throw CADMaterialCard.Problem("missing \(id.raw)") }
            return try CADPart.material(of: component, in: graph, registry: registry)
        }
        #expect(try material("part1")?.name == "42CrMo4" && material("part1")?.yieldStrength == 750e6)
        #expect(try material("part2") == CADMaterials.named("steel") && material("part3") == nil)
        #expect(throws: CADMaterialCard.Problem("there is no component nope")) { try material("part4") }
        #expect(throws: CADMaterialCard.Problem("part2 is a cad_part, not a material")) { try material("part5") }
        // A component that is no part is made of nothing, whatever it holds.
        #expect(try material("material1") == nil)
        let stray = Component(id: "box1", kind: "box", name: "Брусок", values: ["material": .choice("steel"), "materialCard": .text("material1")])
        #expect(try CADPart.material(of: stray, in: graph, registry: registry) == nil)
    }
}
