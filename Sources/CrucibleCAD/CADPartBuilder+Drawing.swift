import CrucibleCore
import CrucibleGeometry
import Foundation

extension CADPartBuilder {
    /// The CAD part `id`, or the CAD parts of the group `id` where they stand now (`CADAssembly.drawing`), seen from `sides`, with the
    /// view of `section`'s side cut across when there is one, and the material the part is made of when it has one. The model is not
    /// touched.
    public func drawing(
        _ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, sides: [CADDrawing.Side], section: CADDrawing.Section? = nil,
        exploded: Explosion? = nil
    ) async throws -> CADDrawing {
        if graph.components[id]?.kind == ShapeKinds.group.kind {
            let assembly = try CADAssembly.read(id, in: graph, registry: registry)
            guard !assembly.parts.isEmpty else { throw CADExportError.noParts(id) }
            return try await assembly.drawing(builder: self, sides: sides, section: section, exploded: exploded)
        }
        var drawing = try await engine.drawing(try CADPart.engineRecipe(of: id, in: graph, registry: registry), sides: sides, section: section)
        drawing.material = try graph.components[id].flatMap { try CADPart.material(of: $0, in: graph, registry: registry) }
        return drawing
    }
}
