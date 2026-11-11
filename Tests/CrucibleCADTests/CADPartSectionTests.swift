import CrucibleCore
import CrucibleGeometry
import Testing

@testable import CrucibleCAD

/// How a section along the length of a CAD part draws it: cut and hatched, or left whole as a shaft, a key or a pin is.
@Suite struct CADPartSectionTests {
    @Test func theChoicesAreCutAndWholeAndAPartIsCutUntilItIsMarked() throws {
        let spec = try #require(ShapeKinds.cadPart.parameters.first { $0.key == "section" })
        guard case .choice(let options) = spec.domain else {
            Issue.record("the section is a choice: \(spec.domain)")
            return
        }
        #expect(options.map(\.id) == ["cut", "whole"])
        #expect(spec.defaultValue == .choice("cut"))
    }

    @Test func aPartIsLeftWholeOnlyWhenItSaysSo() {
        var part = Component(id: "p", kind: CADPart.kind, name: "P")
        #expect(!CADPart.isLeftWhole(part), "nothing set is cut")
        part.values["section"] = .choice("cut")
        #expect(!CADPart.isLeftWhole(part))
        part.values["section"] = .choice("whole")
        #expect(CADPart.isLeftWhole(part))
        part.values["section"] = .choice("no such thing")
        #expect(!CADPart.isLeftWhole(part), "a name that is neither is cut, not a guess")
        var group = Component(id: "g", kind: "group", name: "G")
        group.values["section"] = .choice("whole")
        #expect(!CADPart.isLeftWhole(group), "only a CAD part is left whole")
    }
}
