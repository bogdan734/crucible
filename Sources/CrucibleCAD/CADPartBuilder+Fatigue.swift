import CrucibleCore
import Foundation

extension CADPartBuilder {
    /// How the CAD part `id` stands up to the loads of `study` coming and going as `cycle` says, solved on its solid as `graph`
    /// describes it now. The model is not touched.
    public func fatigue(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, study: CADStudy, cycle: CADCycle) async throws -> CADFatigue {
        try await engine.fatigue(try CADPart.engineRecipe(of: id, in: graph, registry: registry), study: study, cycle: cycle)
    }
}
