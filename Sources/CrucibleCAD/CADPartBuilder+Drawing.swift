import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// The CAD part `id` seen from `sides`, as `graph` describes it now, with the view of `section`'s side cut across when there is
    /// one. The model is not touched.
    public func drawing(
        _ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, sides: [CADDrawing.Side], section: CADDrawing.Section? = nil
    ) async throws -> CADDrawing {
        try await engine.drawing(try CADPart.engineRecipe(of: id, in: graph, registry: registry), sides: sides, section: section)
    }
}
