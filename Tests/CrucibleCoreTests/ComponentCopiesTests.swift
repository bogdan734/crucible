import Testing

@testable import CrucibleCore

/// Copies of a part: new ids, a formula that follows the copy when it names a part that was copied.
@Suite struct ComponentCopiesTests {
    private func tree() -> [Component] {
        [
            Component(id: "wheel", kind: "part", name: "Wheel", parent: "car", formulas: ["x": Formula("car.length / 2")]),
            Component(id: "hub", kind: "part", name: "Hub", parent: "wheel", formulas: ["x": Formula("wheel.x * 2 + hub2.x"), "y": Formula("car.y")]),
            Component(id: "hub2", kind: "part", name: "Hub two", parent: "wheel"),
        ]
    }

    @Test func theRootGoesUnderTheGivenParentAndThePartsUnderTheirCopies() {
        let copies = Component.copies(of: tree(), as: ["wheel": "wheel_2", "hub": "wheel_2_hub", "hub2": "wheel_2_hub2"], under: "body")
        #expect(copies.map(\.id) == ["wheel_2", "wheel_2_hub", "wheel_2_hub2"])
        #expect(copies.map(\.parent) == ["body", "wheel_2", "wheel_2"])
        #expect(copies.map(\.name) == ["Wheel", "Hub", "Hub two"])
        // A copy may stand at the top of the project.
        #expect(Component.copies(of: tree(), as: ["wheel": "w"], under: nil).first?.parent == nil)
    }

    @Test func aFormulaFollowsTheCopiesItNamesAndKeepsTheOthers() {
        let copies = Component.copies(of: tree(), as: ["wheel": "wheel_2", "hub": "wheel_2_hub", "hub2": "wheel_2_hub2"], under: "car")
        #expect(copies[0].formulas["x"]?.text == "car.length / 2")
        #expect(copies[1].formulas["x"]?.text == "wheel_2.x * 2 + wheel_2_hub2.x")
        #expect(copies[1].formulas["y"]?.text == "car.y")
    }

    @Test func aNameIsRenamedOnlyAsAWholeWord() {
        let parts = [
            Component(id: "a", kind: "part", name: "A", formulas: ["x": Formula("a.x + ab.x + b.a + xa.x")]),
            Component(id: "ab", kind: "part", name: "AB", parent: "a"),
        ]
        let copies = Component.copies(of: parts, as: ["a": "c", "ab": "cd"], under: nil)
        #expect(copies[0].formulas["x"]?.text == "c.x + cd.x + b.a + xa.x")
    }

    @Test func aNameBecomesAnIDAFormulaCanUse() {
        #expect(ModelGraph.slug("Плита 1") == "plita_1" && ModelGraph.slug("  Open CASCADE (6.3)  ") == "open_cascade_6_3")
        #expect(ModelGraph.slug("3 ножки") == "p3_nozki", "a formula name does not start with a digit")
        #expect(ModelGraph.slug("!!!").isEmpty && ModelGraph.slug("").isEmpty)
    }

    @Test func uniqueIDsNumberFromTwo() throws {
        var graph = ModelGraph()
        #expect(graph.uniqueID("leg") == "leg")
        for id in ["leg", "leg_2"] {
            graph = try graph.applying(.add(Component(id: ComponentID(id), kind: "plenum", name: id)), registry: Fixtures.registry).graph
        }
        #expect(graph.uniqueID("leg") == "leg_3" && graph.uniqueID("arm") == "arm")
        #expect(graph.uniqueID("arm", avoiding: ["arm", "arm_2"]) == "arm_3")
    }
}
