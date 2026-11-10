import CrucibleCore
import CrucibleGeometry

/// What the viewport draws, read from the model: every shape body compiled for ray marching, the selection, the section
/// that cuts the model open, and the ruler. With a ruler a click measures instead of selecting.
public struct ViewportScene: Equatable, Sendable {
    public let shapes: ShapeProgram?
    public let selection: ComponentID?
    public let section: ViewportSection?
    public let ruler: Ruler?
    /// Arrows on the selected shape node; none while measuring, and none while the graph given is one with its parts pulled
    /// apart: an arrow drag would write where a part is drawn into the model.
    let gizmo: MoveGizmo?

    public init(shapes: ShapeProgram? = nil, selection: ComponentID? = nil, section: ViewportSection? = nil, ruler: Ruler? = nil) {
        self.shapes = shapes
        self.selection = selection
        self.section = section
        self.ruler = ruler
        gizmo = nil
    }

    public init(
        graph: ModelGraph, registry: ComponentRegistry, selection: ComponentID?, section: ViewportSection? = nil, ruler: Ruler? = nil,
        pulledApart: Bool = false
    ) {
        do {
            shapes = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        } catch {
            preconditionFailure("shapes of a valid model failed to compile: \(error)")
        }
        self.selection = selection
        self.section = section
        self.ruler = ruler
        gizmo = ruler == nil && !pulledApart ? selection.flatMap { MoveGizmo(node: $0, graph: graph, registry: registry) } : nil
    }
}
