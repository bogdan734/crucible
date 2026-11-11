import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// The flat pattern of the CAD part `id`, as `graph` describes it now, its bends laid out with `k`. The model is not touched.
    public func flatPattern(
        _ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, k: Double = CADFlatPattern.defaultK
    ) async throws -> CADFlatPattern {
        try await engine.flatPattern(try CADPart.engineRecipe(of: id, in: graph, registry: registry), k: k)
    }
}
