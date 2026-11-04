import CrucibleCore
import CrucibleGeometry

/// What the viewport draws, read from the model: every shape body compiled for ray marching, and the selection.
public struct ViewportScene: Equatable, Sendable {
    public let shapes: ShapeProgram?
    public let selection: ComponentID?

    public init(shapes: ShapeProgram? = nil, selection: ComponentID? = nil) {
        self.shapes = shapes
        self.selection = selection
    }

    public init(graph: ModelGraph, registry: ComponentRegistry, selection: ComponentID?) {
        do {
            shapes = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        } catch {
            preconditionFailure("shapes of a valid model failed to compile: \(error)")
        }
        self.selection = selection
    }
}
