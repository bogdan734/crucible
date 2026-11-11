import CrucibleCore
import CrucibleGeometry
import Foundation

extension CADPartBuilder {
    /// What a printer would trouble over in the CAD part `id`, as `graph` describes it now: the walls thinner than `minWall` metres
    /// and the faces that lean more than `overhangAngle` degrees from the vertical over nothing. Read off the mesh the part is
    /// filed under, so the walls of round features are within the mesh's own 0.05 mm of the solid. The model is not touched.
    public func printCheck(
        _ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, minWall: Double, overhangAngle: Double
    ) async throws -> PrintCheck.Report {
        let result = try await build(id, in: graph, registry: registry)
        // The engine writes millimetres. The rays take a while on a mesh of many faces, so they run off the caller's actor.
        let mesh = try MeshImport.load(result.stl).scaled(by: 0.001)
        return try await Task.detached(priority: .userInitiated) {
            try PrintCheck.report(of: mesh, minWall: minWall, overhangAngle: overhangAngle)
        }.value
    }
}
