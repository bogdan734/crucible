import Foundation
import simd

extension CADEngine {
    /// Heats and cools `recipe`'s solid as `study` says and lets its temperature settle: CalculiX solves the temperature, steady, with
    /// the displacement it makes when something holds the part, on gmsh's second-order tetrahedra, both inside FreeCAD. Throws when the
    /// study is not complete, when a region matches no face, or when the solver gives no answer.
    public func heat(_ recipe: CADRecipe, study: CADHeatStudy) async throws -> CADHeat {
        if let problem = study.problem() { throw CADError.failed(problem) }
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var material: [String: Any] = [
            "youngs": study.material.youngs / 1e6, "poisson": study.material.poisson, "density": study.material.density,
        ]
        material["conductivity"] = study.material.conductivity
        material["expansion"] = study.material.expansion
        // The temperature settles, so the answer does not depend on the specific heat; CalculiX's step will not start without one.
        material["specific_heat"] = study.material.specificHeat ?? 1
        var body: [String: Any] = [
            "op": "heat", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path, "material": material,
            "held": try study.held.map(object), "inflows": try study.inflows.map(object), "convection": try study.convection.map(object),
            "supports": try study.supports.map(object), "reference": study.reference, "probes": study.probes.map { [$0.x * 1000, $0.y * 1000, $0.z * 1000] },
        ]
        if let power = study.power { body["power"] = power }
        if let size = study.meshSize { body["mesh_size"] = size }
        if let gravity = study.gravity { body["gravity"] = [gravity.x, gravity.y, gravity.z] }
        if let hot = study.material.hot, !study.supports.isEmpty {
            body["hot"] = ["rows": hot.rows.map { [$0.celsius + CADHeatStudy.zeroCelsius, $0.share] }, "yield": study.material.yieldStrength / 1e6]
        }
        let reply = try await request(body)

        func number(_ name: String, in entry: [String: Any] = reply) throws -> Double {
            guard let value = entry[name] as? Double else { throw CADError.failed("the engine's heat reply lacks \(name)") }
            return value
        }
        func point(_ name: String, in entry: [String: Any] = reply) throws -> SIMD3<Double> {
            guard let values = entry[name] as? [Double], values.count == 3 else { throw CADError.failed("the engine's heat reply lacks \(name)") }
            return SIMD3(values[0], values[1], values[2]) / 1000
        }
        guard let probes = reply["probes"] as? [[String: Any]], probes.count == study.probes.count else {
            throw CADError.failed("the engine's heat reply lacks a temperature for each probe")
        }
        // The stress is read as a strength study's is; the mesh it was solved on is the reply's.
        let stress = try (reply["stress"] as? [String: Any]).map { try CADStress(engineReply: $0.merging(reply) { own, _ in own }, material: study.material) }
        var hotSafety: CADHeat.HotSafety?
        let hot = reply["hot"] as? [String: Any]
        if let least = hot?["least"] as? [String: Any] {
            hotSafety = CADHeat.HotSafety(
                factor: try number("safety", in: least), at: try point("at", in: least), kelvin: try number("kelvin", in: least),
                share: try number("share", in: least), vonMises: try number("von_mises", in: least) * 1e6)
        }
        return CADHeat(
            hottest: try number("hottest"), hottestAt: try point("hottest_at"), coldest: try number("coldest"), coldestAt: try point("coldest_at"),
            probes: try probes.map {
                CADHeat.Probe(at: try point("at", in: $0), kelvin: try number("kelvin", in: $0), vonMises: ($0["von_mises"] as? Double).map { $0 * 1e6 })
            },
            stress: stress, hotSafety: hotSafety, beyondHotTable: hot?["beyond"] as? Bool ?? false, nodes: reply["nodes"] as? Int ?? 0, elements: reply["elements"] as? Int ?? 0, meshSize: try number("mesh_size"),
            seconds: try number("seconds"))
    }
}
