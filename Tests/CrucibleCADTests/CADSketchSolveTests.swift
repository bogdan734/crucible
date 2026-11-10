import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A sketch solved on its own, with FreeCAD: where its elements end up and what is left or wrong.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADSketchSolveTests {
    /// Where the four corners of a rectangle stand, as the solver reports them, to a millionth of a millimetre.
    private func corners(_ solution: CADSketchSolution) -> [[Double]] {
        solution.elements.filter { $0.kind == .line }.map { line in
            line.points[0].map { value -> Double in
                guard case .number(let number) = value else { return .nan }
                return (number * 1e6).rounded() / 1e6
            }
        }
    }

    /// Four lines that start skew, joined end to start, two horizontal and two vertical, with no size or place given.
    private var skewRectangle: CADSketch {
        CADSketch(
            elements: [.line([0, 0], [20, 1]), .line([20, 1], [21, 10]), .line([21, 10], [0, 11]), .line([0, 11], [0, 0])],
            constraints: [
                .init(.coincident, .init(0, 2), .init(1, 1)), .init(.coincident, .init(1, 2), .init(2, 1)),
                .init(.coincident, .init(2, 2), .init(3, 1)), .init(.coincident, .init(3, 2), .init(0, 1)),
                .init(.horizontal, .init(0)), .init(.horizontal, .init(2)), .init(.vertical, .init(1)), .init(.vertical, .init(3)),
            ])
    }

    @Test func theSolverSquaresASketchAndCountsWhatItLeavesFree() async throws {
        let engine = CADEngine()
        let solution = try await engine.solve(skewRectangle)
        #expect(corners(solution) == [[0, 0], [20, 0], [20, 10], [0, 10]])
        #expect(solution.solved && solution.closed && solution.buildable)
        #expect(solution.freedom == 4, "where it stands, and how wide and how high it is")
        #expect(solution.conflicting.isEmpty && solution.redundant.isEmpty)
        await engine.stop()
    }

    @Test func aSketchWithEverySizeAndPlaceGivenHasNoFreedom() async throws {
        let engine = CADEngine()
        let solution = try await engine.solve(.rectangle(width: 30, height: 12, at: [5, 2]))
        #expect(corners(solution) == [[5, 2], [35, 2], [35, 14], [5, 14]])
        #expect(solution.freedom == 0 && solution.buildable)
        await engine.stop()
    }

    @Test func formulasAreReadWithThePartsNumbers() async throws {
        let engine = CADEngine()
        let solution = try await engine.solve(.rectangle(width: "w * 2", height: 10), parameters: ["w": 15])
        #expect(corners(solution)[1] == [30, 0])
        await engine.stop()
    }

    @Test func twoLengthsOfOneLineContradictEachOther() async throws {
        let engine = CADEngine()
        let line = CADSketch(
            elements: [.line([0, 0], [5, 0])], constraints: [.init(.distance, .init(0), value: 10), .init(.distance, .init(0), value: 12)])
        let solution = try await engine.solve(line)
        #expect(!solution.solved && !solution.buildable)
        #expect(solution.conflicting == [0, 1])
        await engine.stop()
    }

    @Test func aLengthGivenTwiceIsRedundant() async throws {
        let engine = CADEngine()
        let line = CADSketch(
            elements: [.line([0, 0], [5, 0])],
            constraints: [.init(.horizontal, .init(0)), .init(.distance, .init(0), value: 10), .init(.distance, .init(0), value: 10)])
        let solution = try await engine.solve(line)
        #expect(!solution.solved)
        #expect(solution.redundant == [2], "the third constraint repeats the second")
        await engine.stop()
    }

    @Test func aLineAloneHoldsButMakesNoFace() async throws {
        let engine = CADEngine()
        let solution = try await engine.solve(CADSketch(elements: [.line([0, 0], [5, 0])]))
        #expect(solution.solved && !solution.closed && !solution.buildable)
        #expect(solution.freedom == 4)
        await engine.stop()
    }

    @Test func aCircleIsAClosedOutlineAndConstructionLinesStayOutOfIt() async throws {
        let engine = CADEngine()
        let sketch = CADSketch(
            elements: [.line([0, 0], [5, 0], construction: true), .circle(center: [3, 3], radius: 2)],
            constraints: [.init(.radius, .init(1), value: 4)])
        let solution = try await engine.solve(sketch)
        #expect(solution.closed)
        #expect(solution.elements.map(\.construction) == [true, false])
        #expect(solution.elements[1].radius == .number(4))
        #expect(solution.elements[1].points == [[3, 3]])
        await engine.stop()
    }

    @Test func aConstraintOnAnElementThatIsNotThereIsAnError() async throws {
        let engine = CADEngine()
        let sketch = CADSketch(elements: [.line([0, 0], [5, 0])], constraints: [.init(.horizontal, .init(5))])
        await #expect(throws: CADError.self) { _ = try await engine.solve(sketch) }
        await engine.stop()
    }

    @Test func aFormulaThatDoesNotEvaluateIsAnError() async throws {
        let engine = CADEngine()
        await #expect(throws: CADError.self) { _ = try await engine.solve(.rectangle(width: "missing", height: 10)) }
        await engine.stop()
    }
}
