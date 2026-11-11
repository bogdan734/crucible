import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// Where the temperature of the CAD part `id` settles under `study`, solved on its solid as `graph` describes it now, with the
    /// stress of its growth when the study holds it. The model is not touched.
    public func heat(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, study: CADHeatStudy) async throws -> CADHeat {
        try await engine.heat(try CADPart.engineRecipe(of: id, in: graph, registry: registry), study: study)
    }
}
