import Foundation
import simd

extension CADEngine {
    /// The `count` lowest factors the loads of `study` would have to be multiplied by for `recipe`'s solid to buckle, and how it bows
    /// in each: CalculiX's buckling step on gmsh's second-order tetrahedra, both inside FreeCAD. Throws when the study is not complete,
    /// when a region matches no face, or when the solver finds fewer modes than asked.
    public func buckling(_ recipe: CADRecipe, study: CADStudy, count: Int) async throws -> CADBuckling {
        if let problem = study.problem() { throw CADError.failed(problem) }
        guard (1...CADModeStudy.mostModes).contains(count) else { throw CADError.failed("count must be 1 to \(CADModeStudy.mostModes) modes") }
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var body: [String: Any] = [
            "op": "buckling", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path,
            "material": ["youngs": study.material.youngs / 1e6, "poisson": study.material.poisson, "density": study.material.density],
            "supports": try study.supports.map(object), "loads": try study.loads.map(object), "count": count,
        ]
        if let size = study.meshSize { body["mesh_size"] = size }
        if let gravity = study.gravity { body["gravity"] = [gravity.x, gravity.y, gravity.z] }
        let reply = try await request(body)

        func number(_ name: String, in entry: [String: Any] = reply) throws -> Double {
            guard let value = entry[name] as? Double else { throw CADError.failed("the engine's buckling reply lacks \(name)") }
            return value
        }
        func point(_ name: String, in entry: [String: Any]) throws -> SIMD3<Double> {
            guard let values = entry[name] as? [Double], values.count == 3 else { throw CADError.failed("the engine's buckling reply lacks \(name)") }
            return SIMD3(values[0], values[1], values[2])
        }
        guard let found = reply["modes"] as? [[String: Any]], found.count == count else {
            throw CADError.failed("CalculiX found \((reply["modes"] as? [Any])?.count ?? 0) buckling modes of the \(count) asked for")
        }
        return CADBuckling(
            modes: try found.map {
                CADBuckling.Mode(factor: try number("factor", in: $0), movesMostAt: try point("moves_most_at", in: $0) / 1000, direction: try point("direction", in: $0))
            },
            nodes: reply["nodes"] as? Int ?? 0, elements: reply["elements"] as? Int ?? 0, meshSize: try number("mesh_size"), seconds: try number("seconds"))
    }
}
