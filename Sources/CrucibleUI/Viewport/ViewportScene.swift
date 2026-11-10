import CrucibleCore
import CrucibleGeometry

/// What the viewport draws, read from the model: every shape body compiled for ray marching, the selection, and the section
/// that cuts the model open.
public struct ViewportScene: Equatable, Sendable {
    public let shapes: ShapeProgram?
    public let selection: ComponentID?
    public let section: ViewportSection?
    /// Arrows on the selected shape node.
    let gizmo: MoveGizmo?

    public init(shapes: ShapeProgram? = nil, selection: ComponentID? = nil, section: ViewportSection? = nil) {
        self.shapes = shapes
        self.selection = selection
        self.section = section
        gizmo = nil
    }

    public init(graph: ModelGraph, registry: ComponentRegistry, selection: ComponentID?, section: ViewportSection? = nil) {
        do {
            shapes = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        } catch {
            preconditionFailure("shapes of a valid model failed to compile: \(error)")
        }
        self.selection = selection
        self.section = section
        gizmo = selection.flatMap { MoveGizmo(node: $0, graph: graph, registry: registry) }
    }
}
