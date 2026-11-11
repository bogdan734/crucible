import CrucibleCAD
import Foundation
import Observation
import simd

/// A sketch being edited: a draft the person draws on and constrains. The solver runs after every change, so the picture shows
/// where the elements really are, and a change the solver refuses is not made. The part is not touched; the draft goes back
/// when the person is done.
@MainActor @Observable
public final class SketchEditorModel {
    public enum Tool: Hashable, Sendable { case select, line, rectangle, circle, arc }

    /// What has been clicked toward the next element: the first point of a line, a rectangle or a circle, the centre of an arc.
    public struct Anchor: Equatable, Sendable {
        public var point: SIMD2<Double>
        /// The point of the sketch it was put on; the new element is joined to it.
        public var on: CADSketch.Ref?
        /// For a chain of lines, where the first began: a line that ends there closes the chain.
        public var chainStart: SIMD2<Double>?
        /// For an arc, where it starts once that is clicked, and the point of the sketch that was put on.
        public var start: SIMD2<Double>?
        public var startOn: CADSketch.Ref?
    }

    /// Solves a draft with the part's own numbers.
    public typealias Solver = @MainActor (CADSketch) async throws -> CADSketchSolution

    public let original: CADSketch
    /// The draft.
    public internal(set) var sketch: CADSketch
    /// The draft as the solver left it; nil before the first solve.
    public internal(set) var solution: CADSketchSolution?
    /// What is picked, in the order it was picked: whole elements, or points.
    public internal(set) var selection: [CADSketch.Ref] = []
    public internal(set) var anchor: Anchor?
    /// Why the last change was refused, or nil.
    public internal(set) var problem: String?
    public private(set) var tool = Tool.select
    /// True while a change is being solved; clicks that come meanwhile are dropped.
    public private(set) var busy = false
    private var history: [CADSketch] = []
    private let solver: Solver

    public init(sketch: CADSketch, solver: @escaping Solver) {
        original = sketch
        self.sketch = sketch
        self.solver = solver
    }

    public var isChanged: Bool { sketch != original }
    public var canUndo: Bool { !history.isEmpty }

    /// The elements as the picture shows them: where the solver put them, and before it has run where they were drawn.
    var geometry: SketchGeometry { SketchGeometry(solution?.elements ?? sketch.elements) }

    /// Lengths are kept to the micrometre, as the tree shows them.
    static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    /// Whether the draft can go back to the part: it holds, and its outline is closed.
    public var canFinish: Bool { solution?.buildable == true }

    public func use(_ next: Tool) {
        tool = next
        anchor = nil
    }

    /// Solves the draft as it is, once; call it when the editor opens.
    public func start() async {
        guard solution == nil, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            solution = try await solver(sketch)
        } catch {
            problem = CADMessage.describe(error)
        }
    }

    /// Drops what is half done: the point clicked toward the next element, and the selection.
    public func escape() {
        anchor = nil
        selection = []
    }

    public func undo() async {
        guard !busy, let previous = history.last else { return }
        busy = true
        defer { busy = false }
        do {
            solution = try await solver(previous)
            history.removeLast()
            sketch = previous
            selection = []
            anchor = nil
            problem = nil
        } catch {
            problem = CADMessage.describe(error)
        }
    }

    /// Makes `edited` the draft if the solver takes it, which is all or nothing; true when it did.
    @discardableResult
    func adopt(_ edited: CADSketch) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            solution = try await solver(edited)
            history.append(sketch)
            sketch = edited
            problem = nil
            return true
        } catch {
            problem = CADMessage.describe(error)
            return false
        }
    }

    /// Picks what is at `location` (or, with `adding`, adds it to the picks, or takes it off if it is picked). A click on nothing
    /// picks nothing.
    func pick(at location: SIMD2<Double>, within tolerance: Double, adding: Bool) {
        guard let hit = geometry.pick(at: location, within: tolerance) else {
            if !adding { selection = [] }
            return
        }
        if !adding {
            selection = [hit]
        } else if let at = selection.firstIndex(of: hit) {
            selection.remove(at: at)
        } else {
            selection.append(hit)
        }
    }

    /// Removes the picked elements, with the constraints that name them.
    public func deleteSelection() async {
        let doomed = Set(selection.map(\.element)).filter { $0 >= 0 }.sorted(by: >)
        guard !doomed.isEmpty else { return }
        if await adopt(doomed.reduce(sketch) { $0.removingElement(at: $1) }) { selection = [] }
    }

    /// Makes the picked elements construction, which helps constraints and never becomes part of the solid; if they all are
    /// already, makes them real again.
    public func toggleConstruction() async {
        let picked = Set(selection.map(\.element)).filter { sketch.elements.indices.contains($0) }
        guard !picked.isEmpty else { return }
        let allConstruction = picked.allSatisfy { sketch.elements[$0].construction }
        var edited = sketch
        for index in picked { edited.elements[index].construction = !allConstruction }
        await adopt(edited)
    }

    /// The draft, when it can go back to the part.
    public func finished() -> CADSketch? { canFinish ? sketch : nil }
}
