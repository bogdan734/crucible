import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// How the CAD part `id` vibrates under `study`, solved on its solid as `graph` describes it now. The model is not touched.
    public func modes(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, study: CADModeStudy) async throws -> CADModes {
        try await engine.modes(try CADPart.engineRecipe(of: id, in: graph, registry: registry), study: study)
    }
}
