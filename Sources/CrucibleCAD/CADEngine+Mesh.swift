import Foundation

extension CADEngine {
    /// Writes the solid of `recipe` as a binary STL file at `file`, for a 3D printer's slicer: millimetres, and a mesh finer than
    /// the one the screen uses, its chords within 0.01 mm of the surface. A file that is there is replaced. Returns the number of
    /// triangles. Throws when a step of the recipe fails, and then writes nothing.
    public func mesh(_ recipe: CADRecipe, to file: URL) async throws -> Int {
        let reply = try await request([
            "op": "mesh", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path, "out": file.path,
        ])
        guard let triangles = reply["triangles"] as? Int else { throw CADError.failed("the engine's mesh reply lacks the triangle count") }
        return triangles
    }
}
