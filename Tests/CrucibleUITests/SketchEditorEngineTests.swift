import Testing
import simd

@testable import CrucibleCAD
@testable import CrucibleUI

private let engineIsThere = CADEngine.isAvailable()

/// The sketch editor against FreeCAD's solver: what is drawn and dimensioned ends up where the dimensions say.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct SketchEditorEngineTests {
    private func editor(
        _ engine: CADEngine, sketch: CADSketch = CADSketch(elements: []), parameters: [String: CADValue] = [:]
    ) async -> SketchEditorModel {
        let model = SketchEditorModel(sketch: sketch) { try await engine.solve($0, parameters: parameters) }
        await model.start()
        return model
    }

    private func at(_ model: SketchEditorModel, _ ref: CADSketch.Ref) -> SIMD2<Double> {
        model.geometry.position(of: ref) ?? [.nan, .nan]
    }

    private func choose(_ title: String, in model: SketchEditorModel) async {
        guard let option = model.options.first(where: { $0.title == title }) else {
            Issue.record("no \(title) among \(model.options.map(\.title))")
            return
        }
        await model.add(option)
    }

    @Test func aRectangleOfTwoClicksIsFreeInFourWaysUntilItIsDimensioned() async {
        let engine = CADEngine()
        let model = await editor(engine)
        model.use(.rectangle)
        await model.click(at: [5, 5], within: 1)
        await model.click(at: [25, 15], within: 1)
        #expect(model.solution?.freedom == 4 && model.canFinish, "where it stands, how wide, how high")
        #expect(model.summary == "Контур замкнут · степеней свободы: 4")

        model.use(.select)
        await model.click(at: [15, 5.2], within: 1)
        await choose("Длина", in: model)
        #expect(model.solution?.freedom == 3)
        await model.setValue("32", ofConstraint: model.sketch.constraints.count - 1)
        #expect(abs(at(model, .init(0, 2)).x - at(model, .init(0, 1)).x - 32) < 1e-6)
        #expect(model.problem == nil && model.canFinish)
        await engine.stop()
    }

    @Test func aFormulaIsReadWithThePartsNumbers() async {
        let engine = CADEngine()
        let model = await editor(engine, sketch: CADSketch(elements: [.line([0, 0], [10, 0])]), parameters: ["w": 15])
        await model.click(at: [5, 0.2], within: 1)
        await choose("Длина", in: model)
        await model.setValue("= w * 2", ofConstraint: 0)
        #expect(abs(simd_distance(at(model, .init(0, 1)), at(model, .init(0, 2))) - 30) < 1e-6)
        #expect(await !model.setValue("nothing", ofConstraint: 0), "a name the part does not have")
        #expect(model.problem != nil && model.sketch.constraints[0].value == .formula("w * 2"))
        await engine.stop()
    }

    @Test func twoDifferentLengthsAreShownAsAConflictAndRemovingOneHealsIt() async {
        let engine = CADEngine()
        let model = await editor(engine, sketch: CADSketch(elements: [.line([0, 0], [10, 0])]))
        await model.click(at: [5, 0.2], within: 1)
        await choose("Длина", in: model)
        await model.setValue("12", ofConstraint: 0)
        await choose("Длина", in: model)
        await model.setValue("15", ofConstraint: 1)
        #expect(model.solution?.conflicting == [0, 1] && !model.canFinish)
        #expect(model.summary == "Ограничения противоречат друг другу: 2")
        #expect(model.constraintRows.map(\.trouble) == [.conflicting, .conflicting])
        await model.removeConstraint(1)
        #expect(model.solution?.solved == true)
        #expect(model.constraintRows.map(\.trouble) == [nil])
        await engine.stop()
    }

    @Test func aPointLeftOfTheOriginCanBeGivenItsDistance() async {
        let engine = CADEngine()
        let model = await editor(engine, sketch: CADSketch(elements: [.line([-12.5, 4], [10, 4])]))
        await model.click(at: [-12.4, 4.1], within: 1)
        await choose("Расстояние по x", in: model)
        #expect(model.sketch.constraints == [.init(.distanceX, .init(0, 1), value: -12.5)])
        #expect(model.solution?.solved == true)
        #expect(abs(at(model, .init(0, 1)).x + 12.5) < 1e-6)
        await engine.stop()
    }

    @Test func twoPointsAboveEachOtherAreGivenTheirDistanceAlongY() async {
        let engine = CADEngine()
        let model = await editor(engine, sketch: CADSketch(elements: [.line([20, 10], [30, 10]), .line([20, 0], [30, 0])]))
        await model.click(at: [20.1, 10.1], within: 1)
        await model.click(at: [20.1, 0.1], within: 1, adding: true)
        await choose("Расстояние по y", in: model)
        #expect(model.solution?.solved == true)
        #expect(abs(at(model, .init(0, 1)).y - at(model, .init(1, 1)).y - 10) < 1e-6)
        await engine.stop()
    }

    @Test func twoLinesMadeParallelAndACircleGivenADiameter() async {
        let engine = CADEngine()
        let sketch = CADSketch(elements: [.line([10, 10], [30, 10]), .line([10, 20], [30, 25]), .circle(center: [50, 10], radius: 5)])
        let model = await editor(engine, sketch: sketch)
        await model.click(at: [20, 10.2], within: 1)
        await model.click(at: [20, 22.5], within: 1, adding: true)
        await choose("Параллельно", in: model)
        // The first line is not held level, so the solver turns them to meet: what is asked is that they point the same way.
        #expect(model.solution?.solved == true)
        let first = at(model, .init(0, 2)) - at(model, .init(0, 1)), second = at(model, .init(1, 2)) - at(model, .init(1, 1))
        #expect(abs(first.x * second.y - first.y * second.x) < 1e-6)
        await model.click(at: [50, 15], within: 1)
        await choose("Диаметр", in: model)
        await model.setValue("14", ofConstraint: model.sketch.constraints.count - 1)
        #expect(model.solution?.elements[2].radius == .number(7))
        await engine.stop()
    }

    @Test func anArcOfThreeClicksIsSolvedAsAnArcAndGivenItsRadius() async {
        let engine = CADEngine()
        let model = await editor(engine)
        model.use(.arc)
        await model.click(at: [10, 10], within: 1)
        await model.click(at: [20, 10], within: 1)
        await model.click(at: [10, 30], within: 1)
        #expect(model.sketch.elements.count == 1 && model.sketch.elements[0].kind == .arc && model.problem == nil)
        // The solver has it as it was drawn: a quarter of a circle of 10 mm about (10, 10), from (20, 10) up to (10, 20).
        #expect(simd_distance(at(model, .init(0, 3)), SIMD2(10, 10)) < 1e-6)
        #expect(simd_distance(at(model, .init(0, 1)), SIMD2(20, 10)) < 1e-6)
        #expect(simd_distance(at(model, .init(0, 2)), SIMD2(10, 20)) < 1e-6)

        model.use(.select)
        await model.click(at: [17.1, 17.1], within: 1)
        #expect(model.selection == [.init(0, 0)])
        await choose("Радиус", in: model)
        await model.setValue("15", ofConstraint: model.sketch.constraints.count - 1)
        #expect(model.problem == nil)
        #expect(abs(simd_distance(at(model, .init(0, 3)), at(model, .init(0, 1))) - 15) < 1e-6, "the radius is the one typed")
        #expect(abs(simd_distance(at(model, .init(0, 3)), at(model, .init(0, 2))) - 15) < 1e-6, "and the end stays on the circle")
        await engine.stop()
    }

    @Test func aLooseLineSpoilsAClosedOutlineAndTheDraftCannotGoBackUntilItIsRemoved() async {
        let engine = CADEngine()
        let model = await editor(engine, sketch: .rectangle(width: 30, height: 12, at: [5, 2]))
        #expect(model.finished() == model.sketch)
        model.use(.line)
        await model.click(at: [60, 60], within: 1)
        await model.click(at: [70, 80], within: 1)
        #expect(model.solution?.closed == false && model.finished() == nil)
        #expect(model.summary == "Контур не замкнут · степеней свободы: 4")
        model.use(.select)
        await model.click(at: [65, 70], within: 1)
        await model.deleteSelection()
        #expect(model.finished() == .rectangle(width: 30, height: 12, at: [5, 2]))
        await engine.stop()
    }
}
