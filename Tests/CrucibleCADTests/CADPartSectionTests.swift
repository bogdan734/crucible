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

    @Test func aPartThatIsOnlyAKeyIsLeftWholeWithoutBeingTold() throws {
        func part(_ features: [CADFeature]) throws -> Component {
            var part = Component(id: "p", kind: CADPart.kind, name: "P")
            part.values["recipe"] = .text(try CADPart.text(of: CADPartRecipe(features: features)))
            return part
        }
        let key = CADFeature.key("k", shaft: 20, length: 30)
        #expect(CADPart.isLeftWhole(try part([key])), "a key is never hatched where a section runs along it")
        #expect(!CADPart.isLeftWhole(try part([key, .box("b", size: [1, 1, 1])])), "a part that has more than a key is cut unless it is marked")
        #expect(!CADPart.isLeftWhole(try part([])), "a part with no steps is cut")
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
