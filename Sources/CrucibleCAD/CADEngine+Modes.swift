import Foundation
import simd

extension CADEngine {
    /// The natural frequencies of `recipe`'s solid and how it moves in each, as CalculiX's eigenvalue step finds them on gmsh's
    /// second-order tetrahedra, both inside FreeCAD, from 0.1 Hz up. Throws when the study is not complete, when a region matches no
    /// face, or when the solver finds fewer modes than asked.
    public func modes(_ recipe: CADRecipe, study: CADModeStudy) async throws -> CADModes {
        if let problem = study.problem() { throw CADError.failed(problem) }
        let encoder = JSONEncoder()
        var body: [String: Any] = [
            "op": "modes", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path,
            "material": ["youngs": study.material.youngs / 1e6, "poisson": study.material.poisson, "density": study.material.density],
            "supports": try study.supports.map { try JSONSerialization.jsonObject(with: encoder.encode($0)) }, "count": study.count,
        ]
        if let size = study.meshSize { body["mesh_size"] = size }
        let reply = try await request(body)

        func number(_ name: String, in entry: [String: Any] = reply) throws -> Double {
            guard let value = entry[name] as? Double else { throw CADError.failed("the engine's modes reply lacks \(name)") }
            return value
        }
        func point(_ name: String, in entry: [String: Any]) throws -> SIMD3<Double> {
            guard let values = entry[name] as? [Double], values.count == 3 else { throw CADError.failed("the engine's modes reply lacks \(name)") }
            return SIMD3(values[0], values[1], values[2])
        }
        guard let found = reply["modes"] as? [[String: Any]], found.count == study.count else {
            throw CADError.failed("CalculiX found \((reply["modes"] as? [Any])?.count ?? 0) modes of the \(study.count) asked for")
        }
        let modes = try found.map {
            CADModes.Mode(hertz: try number("hz", in: $0), movesMostAt: try point("moves_most_at", in: $0) / 1000, direction: try point("direction", in: $0))
        }
        return CADModes(
            modes: modes, mass: try number("volume") / 1e9 * study.material.density,
            nodes: reply["nodes"] as? Int ?? 0, elements: reply["elements"] as? Int ?? 0, meshSize: try number("mesh_size"), seconds: try number("seconds"))
    }
}
