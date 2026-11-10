import Testing

@testable import CrucibleCAD

@Suite struct CADSketchEditingTests {
    private let rectangle = CADSketch.rectangle(width: 30, height: 12, at: [5, 2])

    @Test func removingAnElementDropsItsConstraintsAndRenumbersTheRest() {
        let cut = rectangle.removingElement(at: 1)
        #expect(cut.elements.count == 3)
        #expect(cut.elements == [rectangle.elements[0], rectangle.elements[2], rectangle.elements[3]])
        // Line 1 joined line 0 and line 2, was vertical and was the height: four constraints go.
        #expect(cut.constraints.count == rectangle.constraints.count - 4)
        #expect(cut.constraints.allSatisfy { [$0.first, $0.second].compactMap { $0 }.allSatisfy { $0.element < 3 } })
        // The joint of the old lines 2 and 3 now joins lines 1 and 2.
        #expect(cut.constraints.contains(.init(.coincident, .init(1, 2), .init(2, 1))))
        // The vertical one on the old line 3 is on line 2.
        #expect(cut.constraints.contains(.init(.vertical, .init(2))))
    }

    @Test func theOriginStaysTheOriginWhenElementsMoveUp() {
        let corner = CADSketch(
            elements: [.line([0, 0], [5, 0]), .line([0, 3], [5, 3])],
            constraints: [.init(.coincident, .init(1, 1), .init(-1, 1)), .init(.distance, .init(1), value: 5)])
        let cut = corner.removingElement(at: 0)
        #expect(cut.constraints == [.init(.coincident, .init(0, 1), .init(-1, 1)), .init(.distance, .init(0), value: 5)])
    }

    @Test func anIndexThatIsNoElementLeavesTheSketchAlone() {
        #expect(rectangle.removingElement(at: 4) == rectangle)
        #expect(rectangle.removingElement(at: -1) == rectangle)
    }

    @Test func removingAConstraintTakesOnlyThatOne() {
        let last = rectangle.constraints.count - 1
        let cut = rectangle.removingConstraint(at: last)
        #expect(cut.constraints == Array(rectangle.constraints.dropLast()))
        #expect(cut.elements == rectangle.elements)
        #expect(rectangle.removingConstraint(at: last + 1) == rectangle)
    }

    @Test func aPlainValueIsANumberAndAFormulaIsNot() {
        #expect(CADValue.number(3).plain == 3)
        #expect(CADValue.formula("w").plain == nil)
    }
}
