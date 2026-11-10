import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// How the CAD part `id` stands under `study`, solved on its solid as `graph` describes it now. The model is not touched.
    public func stress(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, study: CADStudy) async throws -> CADStress {
        try await engine.stress(try CADPart.engineRecipe(of: id, in: graph, registry: registry), study: study)
    }
}
