import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// The CAD part `id` seen from `sides`, as `graph` describes it now. The model is not touched.
    public func drawing(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, sides: [CADDrawing.Side]) async throws -> CADDrawing {
        try await engine.drawing(try CADPart.engineRecipe(of: id, in: graph, registry: registry), sides: sides)
    }
}
