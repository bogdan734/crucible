import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// The `count` lowest factors the loads of `study` would have to be multiplied by for the CAD part `id` to buckle, solved on its
    /// solid as `graph` describes it now. The model is not touched.
    public func buckling(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, study: CADStudy, count: Int) async throws -> CADBuckling {
        try await engine.buckling(try CADPart.engineRecipe(of: id, in: graph, registry: registry), study: study, count: count)
    }
}
