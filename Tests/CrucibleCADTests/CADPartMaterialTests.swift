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

    @Test func aPartNamesItsMaterialOrHasNone() {
        var part = Component(id: "p", kind: CADPart.kind, name: "P")
        #expect(CADPart.material(of: part) == nil, "nothing set is no material")
        part.values["material"] = .choice("none")
        #expect(CADPart.material(of: part) == nil)
        part.values["material"] = .choice("aluminium")
        #expect(CADPart.material(of: part)?.density == 2700)
        part.values["material"] = .choice("no such metal")
        #expect(CADPart.material(of: part) == nil, "a name that is no material is none, not a guess")
    }
}
