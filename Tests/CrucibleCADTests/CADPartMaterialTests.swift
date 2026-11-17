import CrucibleCore
import CrucibleGeometry
import Testing

@testable import CrucibleCAD

/// The material a CAD part is made of: a choice on the part, from the list the strength study knows, so that the mass, the strength
/// and the window all read the same one.
@Suite struct CADPartMaterialTests {
    @Test func theChoicesAreNoneAndTheMaterialsTheStudyKnows() throws {
        let spec = try #require(ShapeKinds.cadPart.parameters.first { $0.key == "material" })
        guard case .choice(let options) = spec.domain else {
            Issue.record("the material is a choice: \(spec.domain)")
            return
        }
        #expect(options.map(\.id) == ["none"] + CADMaterials.all.map(\.name))
        #expect(spec.defaultValue == .choice("none"))
    }

    @Test func aPartNamesItsMaterialOrHasNone() throws {
        var part = Component(id: "p", kind: CADPart.kind, name: "P")
        func material() throws -> CADMaterial? { try CADPart.material(of: part, in: ModelGraph(), registry: ShapeKinds.registry) }
        #expect(try material() == nil, "nothing set is no material")
        part.values["material"] = .choice("none")
        #expect(try material() == nil)
        part.values["material"] = .choice("aluminium")
        #expect(try material()?.density == 2700)
        part.values["material"] = .choice("no such metal")
        #expect(try material() == nil, "a name that is no material is none, not a guess")
    }
}
