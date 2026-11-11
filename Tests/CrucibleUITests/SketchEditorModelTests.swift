import Testing
import simd

@testable import CrucibleCAD
@testable import CrucibleUI

/// The sketch editor's drawing, picking and constraints, with a solver that leaves every element where it was drawn, so that
/// what is checked is the editor and not FreeCAD (`SketchEditorEngineTests` runs it against FreeCAD).
@MainActor @Suite struct SketchEditorModelTests {
    private struct Refusal: Error, CustomStringConvertible {
        let description: String
    }

    private static func solution(_ sketch: CADSketch, freedom: Int = 0, closed: Bool = true) -> CADSketchSolution {
        CADSketchSolution(elements: sketch.elements, freedom: freedom, conflicting: [], redundant: [], solved: true, closed: closed)
    }

    private func editor(_ sketch: CADSketch = CADSketch(elements: []), tool: SketchEditorModel.Tool = .select) async -> SketchEditorModel {
        let model = SketchEditorModel(sketch: sketch) { Self.solution($0) }
        await model.start()
        model.use(tool)
        return model
    }

    /// Four lines (0, 0) (20, 0) (20, 10) (0, 10) and a circle of 5 mm at (40, 5).
    private var plate: CADSketch {
        var sketch = CADSketch.rectangle(width: 20, height: 10)
        sketch.elements.append(.circle(center: [40, 5], radius: 5))
        return sketch
    }

    private func clicks(_ model: SketchEditorModel, _ points: [SIMD2<Double>], tolerance: Double = 1) async {
        for point in points { await model.click(at: point, within: tolerance) }
    }

    // MARK: Drawing

    @Test func aLineIsTwoClicksAndTheNextStartsWhereItEnds() async {
        let model = await editor(tool: .line)
        await clicks(model, [[10, 5], [30, 20]])
        #expect(model.sketch.elements == [.line([10, 5], [30, 20])])
        #expect(model.sketch.constraints.isEmpty)
        #expect(model.anchor == .init(point: [30, 20], on: .init(0, 2), chainStart: [10, 5]))
    }

    @Test func aLineNearAnAxisLiesOnIt() async {
        let model = await editor(tool: .line)
        // 0.5 mm off over 20 is within three degrees; 5 mm is not.
        await clicks(model, [[10, 10], [30, 10.5]])
        #expect(model.sketch.elements == [.line([10, 10], [30, 10])])
        #expect(model.sketch.constraints == [.init(.horizontal, .init(0))])
        model.escape()
        await clicks(model, [[50, 10], [50.4, 30]])
        #expect(model.sketch.elements[1] == .line([50, 10], [50, 30]))
        #expect(model.sketch.constraints.last == .init(.vertical, .init(1)))
        model.escape()
        await clicks(model, [[70, 10], [75, 30]])
        #expect(model.sketch.elements[2] == .line([70, 10], [75, 30]), "a slope stays a slope")
        #expect(model.sketch.constraints.count == 2)
    }

    @Test func aChainOfLinesIsJoinedEndToStartAndClosesWhereItBegan() async {
        let model = await editor(tool: .line)
        await clicks(model, [[10, 10], [30, 10], [30, 30], [10, 30]])
        #expect(model.anchor != nil, "not closed yet")
        await clicks(model, [[10.2, 10.1]])
        #expect(model.anchor == nil, "the last line ended on the start of the first")
        #expect(model.sketch.elements.count == 4)
        #expect(model.sketch.elements[3] == .line([10, 30], [10, 10]))
        #expect(model.sketch.constraints == [
            .init(.horizontal, .init(0)),
            .init(.coincident, .init(1, 1), .init(0, 2)), .init(.vertical, .init(1)),
            .init(.coincident, .init(2, 1), .init(1, 2)), .init(.horizontal, .init(2)),
            .init(.coincident, .init(3, 1), .init(2, 2)), .init(.coincident, .init(3, 2), .init(0, 1)),
        ])
    }

    @Test func aPointNearAnotherJoinsItAndTheOriginCountsAsAPoint() async {
        let model = await editor(CADSketch(elements: [.line([10, 10], [30, 10])]), tool: .line)
        await clicks(model, [[30.3, 10.2], [50, 40]])
        #expect(model.sketch.elements[1] == .line([30, 10], [50, 40]), "the start is where the other line ends")
        #expect(model.sketch.constraints == [.init(.coincident, .init(1, 1), .init(0, 2))])
        model.escape()
        await clicks(model, [[60, 40], [0.3, -0.2]])
        #expect(model.sketch.elements[2] == .line([60, 40], [0, 0]))
        #expect(model.sketch.constraints.last == .init(.coincident, .init(2, 2), .init(-1, 1)))
    }

    @Test func aLineOfNoLengthIsNotDrawn() async {
        let model = await editor(tool: .line)
        await clicks(model, [[10, 10], [10, 10]])
        #expect(model.sketch.elements.isEmpty)
        #expect(model.anchor?.point == SIMD2(10, 10), "the start waits for an end")
    }

    @Test func aRectangleIsTwoCornersAndFourJoinedSidesWithNoSize() async {
        let model = await editor(tool: .rectangle)
        await clicks(model, [[5, 5], [25, 15]])
        #expect(model.sketch.elements == [
            .line([5, 5], [25, 5]), .line([25, 5], [25, 15]), .line([25, 15], [5, 15]), .line([5, 15], [5, 5]),
        ])
        #expect(model.sketch.constraints == [
            .init(.coincident, .init(0, 2), .init(1, 1)), .init(.coincident, .init(1, 2), .init(2, 1)),
            .init(.coincident, .init(2, 2), .init(3, 1)), .init(.coincident, .init(3, 2), .init(0, 1)),
            .init(.horizontal, .init(0)), .init(.horizontal, .init(2)), .init(.vertical, .init(1)), .init(.vertical, .init(3)),
        ])
        #expect(model.anchor == nil)
    }

    @Test func aRectangleCornerOnTheOriginIsJoinedToIt() async {
        let model = await editor(tool: .rectangle)
        await clicks(model, [[0.2, 0.1], [20, 10]])
        #expect(model.sketch.elements[0] == .line([0, 0], [20, 0]))
        #expect(model.sketch.constraints.last == .init(.coincident, .init(0, 1), .init(-1, 1)))
        #expect(model.sketch.constraints.count == 9)
    }

    @Test func aRectangleWithNoWidthIsNotDrawn() async {
        let model = await editor(tool: .rectangle)
        await clicks(model, [[5, 5], [5, 15]])
        #expect(model.sketch.elements.isEmpty)
    }

    @Test func aCircleIsACentreAndAPointOnIt() async {
        let model = await editor(tool: .circle)
        await clicks(model, [[10, 10], [13, 14]])
        #expect(model.sketch.elements == [.circle(center: [10, 10], radius: 5)])
        #expect(model.sketch.constraints.isEmpty && model.anchor == nil)
    }

    @Test func aCircleCentredOnAPointIsJoinedToIt() async {
        let model = await editor(CADSketch(elements: [.line([0, 0], [20, 0])]), tool: .circle)
        await clicks(model, [[20.3, 0.2], [25, 0]])
        #expect(model.sketch.elements[1] == .circle(center: [20, 0], radius: 5))
        #expect(model.sketch.constraints == [.init(.coincident, .init(1, 3), .init(0, 2))])
    }

    @Test func anArcIsACentreAStartAndAnEndAndRunsCounterClockwise() async {
        let model = await editor(tool: .arc)
        await clicks(model, [[10, 10], [20, 10]])
        #expect(model.sketch.elements.isEmpty && model.anchor == .init(point: [10, 10], start: [20, 10]), "two clicks are not yet an arc")
        // The end only gives the direction: straight up from the centre, 30 away, so the arc stops 10 up on its circle.
        await model.click(at: [10, 40], within: 1)
        #expect(model.sketch.elements == [.arc(center: [10, 10], start: [20, 10], end: [10, 20])])
        #expect(model.sketch.constraints.isEmpty && model.anchor == nil)
    }

    @Test func anArcCentredAndStartedOnPointsIsJoinedToBoth() async {
        let model = await editor(CADSketch(elements: [.line([10, 10], [30, 10])]), tool: .arc)
        await clicks(model, [[10.2, 10.1], [30, 9.8], [10, 40]])
        #expect(model.sketch.elements[1] == .arc(center: [10, 10], start: [30, 10], end: [10, 30]))
        #expect(model.sketch.constraints == [.init(.coincident, .init(1, 3), .init(0, 1)), .init(.coincident, .init(1, 1), .init(0, 2))])
    }

    @Test func theEndOfAnArcIsJoinedOnlyToAPointThatIsOnItsCircle() async {
        let model = await editor(CADSketch(elements: [.line([10, 20], [10, 40])]), tool: .arc)
        // Near (10, 20), which is 10 from the centre, as the radius is: joined.
        await clicks(model, [[10, 10], [20, 10], [10.1, 20.1]])
        #expect(model.sketch.elements[1] == .arc(center: [10, 10], start: [20, 10], end: [10, 20]))
        #expect(model.sketch.constraints == [.init(.coincident, .init(1, 2), .init(0, 1))])
        // Near (10, 40), which is 50 from the next centre: the arc runs in the direction of that point and stops on its own circle.
        await clicks(model, [[50, 10], [60, 10], [10.1, 39.9]])
        #expect(model.sketch.elements[2] == .arc(center: [50, 10], start: [60, 10], end: [42, 16]))
        #expect(model.sketch.constraints.count == 1)
    }

    @Test func anArcWithNoRadiusOrNoDirectionIsNotDrawn() async {
        let model = await editor(tool: .arc)
        await clicks(model, [[10, 10], [10.0004, 10]])
        #expect(model.anchor == .init(point: [10, 10]), "a start on the centre is no start")
        await clicks(model, [[20, 10], [10, 10]])
        #expect(model.sketch.elements.isEmpty && model.anchor?.start == [20, 10], "an end on the centre gives no direction")
    }

    @Test func escapeOrAnotherToolDropsAHalfDrawnArc() async {
        let model = await editor(tool: .arc)
        await clicks(model, [[10, 10], [20, 10]])
        model.escape()
        #expect(model.anchor == nil)
        await clicks(model, [[10, 10], [20, 10]])
        model.use(.line)
        model.use(.arc)
        await model.click(at: [30, 30], within: 1)
        #expect(model.anchor == .init(point: [30, 30]), "the next click is a centre again")
    }

    @Test func takingAnotherToolDropsTheHalfDrawnElement() async {
        let model = await editor(tool: .line)
        await clicks(model, [[10, 10]])
        model.use(.circle)
        #expect(model.anchor == nil)
    }

    @Test func aChangeTheSolverRefusesIsNotMade() async {
        let model = SketchEditorModel(sketch: CADSketch(elements: [])) { sketch in
            if sketch.elements.count > 1 { throw Refusal(description: "no more than one line") }
            return Self.solution(sketch)
        }
        await model.start()
        model.use(.line)
        await clicks(model, [[10, 10], [30, 10], [30, 30]])
        #expect(model.sketch.elements == [.line([10, 10], [30, 10])])
        #expect(model.problem == "no more than one line")
        #expect(model.anchor?.point == SIMD2(30, 10), "the person can click again")
        #expect(model.summary == "no more than one line")
    }

    // MARK: Picking and editing

    @Test func theSelectToolPicksPointsBeforeElementsAndAddsWithShift() async {
        let model = await editor(plate)
        await model.click(at: [10, 0.3], within: 1)
        #expect(model.selection == [.init(0, 0)], "the middle of the first line")
        await model.click(at: [20.2, 0.1], within: 1)
        #expect(model.selection == [.init(0, 2)], "its end, where two lines meet, picks the first")
        await model.click(at: [20, 5], within: 1, adding: true)
        #expect(model.selection == [.init(0, 2), .init(1, 0)])
        await model.click(at: [20, 5], within: 1, adding: true)
        #expect(model.selection == [.init(0, 2)], "picked again, it is let go")
        await model.click(at: [100, 100], within: 1)
        #expect(model.selection.isEmpty)
    }

    @Test func deletingAnElementTakesItsConstraintsAndLeavesTheRestNumbered() async {
        let model = await editor(plate)
        await model.click(at: [20, 5], within: 1)
        #expect(model.selection == [.init(1, 0)])
        await model.deleteSelection()
        #expect(model.sketch.elements.count == 4, "three lines and the circle")
        #expect(model.sketch.elements.last == .circle(center: [40, 5], radius: 5))
        #expect(model.sketch.constraints.contains(.init(.coincident, .init(1, 2), .init(2, 1))))
        #expect(model.selection.isEmpty)
        await model.undo()
        #expect(model.sketch == plate)
    }

    @Test func constructionIsToggledForWhatIsPicked() async {
        let model = await editor(plate)
        await model.click(at: [10, 0.3], within: 1)
        await model.toggleConstruction()
        #expect(model.sketch.elements[0].construction)
        await model.toggleConstruction()
        #expect(!model.sketch.elements[0].construction)
    }

    @Test func undoGoesBackOneChangeAtATime() async {
        let model = await editor(tool: .line)
        #expect(!model.canUndo && !model.isChanged)
        await clicks(model, [[10, 10], [30, 30], [50, 10]])
        #expect(model.sketch.elements.count == 2 && model.canUndo && model.isChanged)
        await model.undo()
        #expect(model.sketch.elements.count == 1)
        await model.undo()
        #expect(model.sketch.elements.isEmpty && !model.canUndo && !model.isChanged)
    }

    // MARK: Constraints

    private func titles(_ model: SketchEditorModel) -> [String] { model.options.map(\.title) }

    @Test func theConstraintsOnOfferFollowWhatIsPicked() async {
        let model = await editor(plate)
        #expect(titles(model).isEmpty)
        await model.click(at: [10, 0.3], within: 1)
        #expect(titles(model) == ["Горизонтально", "Вертикально", "Длина"])
        await model.click(at: [20, 5], within: 1, adding: true)
        #expect(titles(model) == ["Параллельно", "Перпендикулярно", "Равны"])
        await model.click(at: [40, 10], within: 1)
        #expect(titles(model) == ["Радиус", "Диаметр"])
        await model.click(at: [10, 0.3], within: 1, adding: true)
        #expect(titles(model) == ["Касание"], "a circle and a line")
        await model.click(at: [20.2, 10.1], within: 1)
        #expect(titles(model) == ["Совпадение", "Расстояние по x", "Расстояние по y"], "one point: to the origin, or its place")
        await model.click(at: [20.2, 0.1], within: 1, adding: true)
        #expect(
            titles(model) == ["Совпадение", "Горизонтально", "Вертикально", "Расстояние", "Расстояние по y"],
            "no distance along x between two points above each other")
        await model.click(at: [0.1, 0.1], within: 1)
        #expect(titles(model).isEmpty, "the origin alone has nothing to be")
    }

    /// A quarter arc of 10 mm about (30, 5) from (40, 5) up to (30, 15), and a line from where it ends to (10, 15).
    private var arched: CADSketch {
        CADSketch(elements: [.arc(center: [30, 5], start: [40, 5], end: [30, 15]), .line([30, 15], [10, 15])])
    }

    @Test func anArcIsPickedByItsCurveAndSizedLikeACircle() async throws {
        let model = await editor(arched)
        await model.click(at: [37.1, 12.1], within: 1)
        #expect(model.selection == [.init(0, 0)] && model.selectionSummary == "дуга 1")
        #expect(titles(model) == ["Радиус", "Диаметр"])
        try await model.add(#require(model.options.first { $0.title == "Радиус" }))
        #expect(model.sketch.constraints.last == .init(.radius, .init(0), value: 10))
        #expect(model.constraintRows.last?.subject == "дуга 1")
        await model.click(at: [20, 15], within: 1, adding: true)
        #expect(titles(model) == ["Касание"], "an arc and a line touch, as a circle and a line do")
    }

    @Test func theThreePointsOfAnArcAreNamedByTheirPlace() async {
        let model = await editor(arched)
        await model.click(at: [40, 5], within: 1)
        #expect(model.selectionSummary == "начало дуги 1")
        await model.click(at: [30, 15.2], within: 1)
        #expect(model.selectionSummary == "конец дуги 1")
        await model.click(at: [30, 5], within: 1)
        #expect(model.selectionSummary == "центр дуги 1")
    }

    @Test func twoEndsOfWhichOneIsAnArcsMayBeMadeToRunOnIntoEachOther() async throws {
        let model = await editor(arched)
        await model.click(at: [30, 15.2], within: 1)
        await model.click(at: [10, 15], within: 1, adding: true)
        #expect(model.selectionSummary == "конец дуги 1 · конец линии 1")
        #expect(titles(model).last == "Касание")
        try await model.add(#require(model.options.first { $0.title == "Касание" }))
        #expect(model.sketch.constraints.last == .init(.tangent, .init(0, 2), .init(1, 2)))
        #expect(model.constraintRows.last?.subject == "конец дуги 1 — конец линии 1")
        // The centre of an arc does not run on into anything, and neither do two ends of lines.
        await model.click(at: [30, 5], within: 1)
        await model.click(at: [10, 15], within: 1, adding: true)
        #expect(!titles(model).contains("Касание"))
        let lines = await editor(plate)
        await lines.click(at: [20.2, 10.1], within: 1)
        await lines.click(at: [20.2, 0.1], within: 1, adding: true)
        #expect(!titles(lines).contains("Касание"))
    }

    @Test func aDimensionTakesTheNumberTheSketchHasNow() async throws {
        let model = await editor(plate)
        await model.click(at: [10, 0.3], within: 1)
        try await model.add(#require(model.options.first { $0.title == "Длина" }))
        #expect(model.sketch.constraints.last == .init(.distance, .init(0), value: 20))
        await model.click(at: [40, 10], within: 1)
        try await model.add(#require(model.options.first { $0.title == "Диаметр" }))
        #expect(model.sketch.constraints.last == .init(.diameter, .init(4), value: 10))
        await model.click(at: [20.2, 10.1], within: 1)
        try await model.add(#require(model.options.first { $0.title == "Расстояние по x" }))
        #expect(model.sketch.constraints.last == .init(.distanceX, .init(1, 2), value: 20))
    }

    @Test func aDimensionIsTypedAsANumberOrAFormula() async {
        let model = await editor(.rectangle(width: 30, height: 12, at: [5, 2]))
        let width = 10
        #expect(await model.setValue("45,5", ofConstraint: width))
        #expect(model.sketch.constraints[width].value == .number(45.5))
        #expect(await model.setValue("= w * 2", ofConstraint: width))
        #expect(model.sketch.constraints[width].value == .formula("w * 2"))
        #expect(await !model.setValue("", ofConstraint: width), "nothing typed")
        #expect(await !model.setValue("7", ofConstraint: 0), "a joint has no number")
        #expect(await !model.setValue("7", ofConstraint: 99))
    }

    @Test func aFormulaTheSolverCannotReadIsRefusedAndTheDraftKeepsItsNumber() async {
        let model = SketchEditorModel(sketch: .rectangle(width: 30, height: 12)) { sketch in
            if sketch.constraints.contains(where: { $0.value == .formula("nothing") }) { throw Refusal(description: "unknown parameter nothing") }
            return Self.solution(sketch)
        }
        await model.start()
        #expect(await !model.setValue("nothing", ofConstraint: 9))
        #expect(model.sketch.constraints[9].value == .number(30))
        #expect(model.problem == "unknown parameter nothing")
    }

    @Test func theListNamesWhatEachConstraintHoldsAndMarksTheTroubled() async {
        let sketch = CADSketch.rectangle(width: 30, height: 12, at: [5, 2])
        let model = SketchEditorModel(sketch: sketch) { sketch in
            CADSketchSolution(elements: sketch.elements, freedom: 0, conflicting: [10], redundant: [11], solved: false, closed: true)
        }
        await model.start()
        let rows = model.constraintRows
        #expect(rows.count == 12)
        #expect(rows[0].title == "Совпадение" && rows[0].subject == "конец линии 1 — начало линии 2" && rows[0].number == nil)
        #expect(rows[4].title == "Горизонтально" && rows[4].subject == "линия 1")
        #expect(rows[8].title == "Расстояние по x" && rows[8].subject == "начало координат — начало линии 1" && rows[8].number == "5")
        #expect(rows[10].title == "Длина" && rows[10].subject == "линия 1" && rows[10].number == "30")
        #expect(rows[10].trouble == .conflicting && rows[11].trouble == .redundant && rows[9].trouble == nil)
    }

    @Test func removingAConstraintTakesOnlyThatOne() async {
        let model = await editor(.rectangle(width: 30, height: 12))
        let before = model.sketch.constraints.count
        await model.removeConstraint(before - 1)
        #expect(model.sketch.constraints.count == before - 1)
        #expect(model.sketch.elements == CADSketch.rectangle(width: 30, height: 12).elements)
    }

    // MARK: Where the draft stands

    @Test func theSummaryTellsWhereTheDraftStands() async {
        func standing(_ solution: CADSketchSolution?) async -> SketchEditorModel {
            let model = SketchEditorModel(sketch: CADSketch(elements: [])) { _ in solution! }
            if solution != nil { await model.start() }
            return model
        }
        let none = await standing(nil)
        #expect(none.summary == "Решаю…" && !none.canFinish)
        let fixed = await standing(CADSketchSolution(elements: [], freedom: 0, conflicting: [], redundant: [], solved: true, closed: true))
        #expect(fixed.summary == "Контур замкнут · определён полностью" && fixed.canFinish && fixed.finished() != nil)
        let loose = await standing(CADSketchSolution(elements: [], freedom: 3, conflicting: [], redundant: [], solved: true, closed: false))
        #expect(loose.summary == "Контур не замкнут · степеней свободы: 3" && !loose.canFinish && loose.finished() == nil)
        let conflict = await standing(CADSketchSolution(elements: [], freedom: 0, conflicting: [1, 2], redundant: [], solved: false, closed: true))
        #expect(conflict.summary == "Ограничения противоречат друг другу: 2" && !conflict.canFinish)
        let repeated = await standing(CADSketchSolution(elements: [], freedom: 0, conflicting: [], redundant: [1], solved: false, closed: true))
        #expect(repeated.summary == "Лишние ограничения: 1")
        let stuck = await standing(CADSketchSolution(elements: [], freedom: 0, conflicting: [], redundant: [], solved: false, closed: true))
        #expect(stuck.summary == "Решатель не справился с эскизом")
    }
}
