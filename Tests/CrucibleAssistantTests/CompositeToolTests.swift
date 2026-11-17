import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `composite`: a composite from its constituents, said with its bounds, and kept as a material card only with its strength.
@MainActor @Suite struct CompositeToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "composite", arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aCompositeIsSaidWithItsBounds() async throws {
        // The note's worked numbers, E-glass in epoxy at 0.60 by volume; nothing is kept.
        let before = store.graph.components.count
        let found = await call(["reinforcement": "E-glass", "matrix": "epoxy", "share": 0.6])
        #expect(found["error"] == nil && found["id"] == nil && store.graph.components.count == before, "\(found)")
        #expect(number(found["densityKgM3"]) == 2004 && number(found["massShare"]) == 0.7605 && number(found["specificHeatJkgK"]) == 871.9, "\(found)")
        let layer = try #require(found["unidirectional"]), plate = try #require(found["quasiIsotropic"])
        let expected: [(JSONValue?, Double)] = [
            (layer["alongGPa"], 44.6), (layer["acrossGPa"], 14.89), (layer["acrossLowerGPa"], 8.155), (layer["shearGPa"], 4.459), (layer["shearLowerGPa"], 3.04),
            (layer["poisson"], 0.272), (plate["youngsGPa"], 23.37), (plate["poisson"], 0.3255), (plate["shearGPa"], 8.816),
        ]
        for (value, figure) in expected { #expect(number(value) == figure, "\(String(describing: value)) \(figure)") }
        #expect(layer["expansionAlongUmMK"] != nil && plate["conductivityWmK"] != nil && found["particles"] == nil)
        #expect(found["note"]?.string?.contains("delamination") == true && found["constituents"]?.string?.contains("не проверено") == true)
        // By mass: 76.05 % of glass is 60 % by volume.
        let byMass = await call(["reinforcement": "e-glass", "matrix": "Epoxy", "share": 0.7605, "basis": "mass"])
        #expect(abs(number(byMass["volumeShare"]) - 0.6) < 1e-4, "\(byMass)")
        // Particles: the lower bound, the upper beside it.
        let beads = await call(["reinforcement": "glass beads", "matrix": "epoxy", "share": 0.3])
        #expect(number(beads["particles"]?["youngsGPa"]) == 6.222 && number(beads["particles"]?["youngsUpperGPa"]) == 16.28, "\(beads)")
        #expect(beads["unidirectional"] == nil && beads["note"]?.string?.contains("Hashin") == true)
    }

    @Test func aCompositeIsKeptOnlyWithItsStrength() async throws {
        // Without a strength, or laid up one way, nothing is kept and the reason is said.
        let carbon: [String: JSONValue] = ["reinforcement": "carbon", "matrix": "epoxy", "share": 0.55, "voids": 0.02, "name": "CFRP"]
        let bare = await call(.object(carbon))
        #expect(bare["error"]?.string == "to keep it as a card give strengthMPa, the design stress of this lay-up from a coupon or the supplier: it is never worked out")
        let oneWay = await call(.object(carbon.merging(["layup": "unidirectional", "strengthMPa": 600]) { $1 }))
        #expect(oneWay["error"]?.string == "a unidirectional layer is not isotropic and the studies take one modulus: keep a quasiIsotropic lay-up as the card")
        // A wrong part keeps nothing.
        try store.apply(.add(Component(id: "part1", kind: "cad_part", name: "Панель")), origin: .user)
        try store.apply(.add(Component(id: "box1", kind: "box", name: "Брусок")), origin: .user)
        for wrong in ["nope", "box1"] {
            let refused = await call(.object(carbon.merging(["strengthMPa": 600, "parts": ["part1", .string(wrong)]]) { $1 }))
            #expect(refused["error"]?.string == "parts are ids of CAD parts; \(wrong) is not one", "\(refused)")
        }
        #expect(!store.graph.components.values.contains { $0.kind == "material" })
        // With it, the card holds the constituents and the strength, reads as the laminate, and the part is made of it.
        let kept = await call(.object(carbon.merging(["strengthMPa": 600, "parts": ["part1"]]) { $1 }))
        let id = try #require(kept["id"]?.string)
        #expect(kept["parts"] == ["part1"], "\(kept)")
        let card = try CADMaterialCard.read(ComponentID(id), in: store.graph, registry: store.registry)
        #expect(card.name == "CFRP" && card.yieldStrength == 600e6 && Digits.significant(card.youngs / 1e9) == number(kept["quasiIsotropic"]?["youngsGPa"]))
        let part = try #require(store.graph.components["part1"])
        #expect(try CADPart.material(of: part, in: store.graph, registry: store.registry) == card)
        // Particles are kept too, without parts; a share by mass is kept by volume.
        let filled = await call(["reinforcement": "alumina", "matrix": "epoxy", "share": 0.4, "basis": "mass", "name": "Наполненная", "strengthMPa": 60])
        let resin = try CADMaterialCard.read(ComponentID(try #require(filled["id"]?.string)), in: store.graph, registry: store.registry)
        #expect(filled["parts"] == nil && Digits.significant(resin.youngs / 1e9) == number(filled["particles"]?["youngsGPa"]), "\(filled)")
    }

    @Test func whatIsNoCompositeIsRefused() async throws {
        let fibres = (CADConstituents.fibres + CADConstituents.particles).map(\.name).joined(separator: ", ")
        let cases: [(JSONValue, String)] = [
            (["reinforcement": "hemp", "matrix": "epoxy", "share": 0.3], "reinforcement hemp is none of \(fibres)"),
            (["reinforcement": "carbon", "matrix": "glue", "share": 0.3], "matrix glue is none of \(CADConstituents.matrices.map(\.name).joined(separator: ", "))"),
            (["reinforcement": "carbon", "matrix": "epoxy", "share": 1], "share must be above 0 and below 1"),
            (["reinforcement": "carbon", "matrix": "epoxy", "share": 0], "share must be above 0 and below 1"),
            (["reinforcement": "carbon", "matrix": "epoxy", "share": 0.5, "basis": "weight"], "basis is volume or mass"),
            (["reinforcement": "carbon", "matrix": "epoxy", "share": 0.5, "layup": "woven"], "layup is unidirectional, quasiIsotropic or particles"),
            (["reinforcement": "carbon", "matrix": "epoxy", "share": 0.5, "layup": "particles"], "carbon is a fibre: lay it up unidirectional or quasiIsotropic"),
            (["reinforcement": "alumina", "matrix": "epoxy", "share": 0.5, "layup": "quasiIsotropic"], "alumina are particles: their layup is particles"),
            (["reinforcement": "carbon", "matrix": "epoxy", "share": 0.6, "voids": 0.5], "the shares of the fibre and of the voids must be 0 or more and together 1 at most"),
        ]
        for (arguments, reason) in cases {
            let answer = await call(arguments)
            #expect(answer["error"]?.string == reason, "\(arguments)")
        }
    }
}
