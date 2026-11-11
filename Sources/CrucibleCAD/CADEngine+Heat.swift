import Foundation
import simd

extension CADEngine {
    /// Heats and cools `recipe`'s solid as `study` says and lets its temperature settle: CalculiX solves the temperature with the
    /// displacement it makes, steady, on gmsh's second-order tetrahedra, both inside FreeCAD. Throws when the study is not complete, when
    /// a region matches no face, or when the solver gives no answer.
    public func heat(_ recipe: CADRecipe, study: CADHeatStudy) async throws -> CADHeat {
        if let problem = study.problem() { throw CADError.failed(problem) }
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var material: [String: Any] = [
            "youngs": study.material.youngs / 1e6, "poisson": study.material.poisson, "density": study.material.density,
        ]
        material["conductivity"] = study.material.conductivity
        material["expansion"] = study.material.expansion
        material["specific_heat"] = study.material.specificHeat
        var body: [String: Any] = [
            "op": "heat", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path, "material": material,
            "held": try study.held.map(object), "inflows": try study.inflows.map(object), "convection": try study.convection.map(object),
            "supports": try study.supports.map(object), "reference": study.reference, "probes": study.probes.map { [$0.x * 1000, $0.y * 1000, $0.z * 1000] },
        ]
        if let power = study.power { body["power"] = power }
        if let size = study.meshSize { body["mesh_size"] = size }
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
        var stress: CADHeat.Stress?
        if let found = reply["stress"] as? [String: Any] {
            let largest = try number("max_von_mises", in: found) * 1e6
            stress = CADHeat.Stress(
                maxVonMises: largest, vonMisesAt: try point("von_mises_at", in: found),
                safetyFactor: largest > 0 ? study.material.yieldStrength / largest : .infinity,
                maxDisplacement: try number("max_displacement", in: found) / 1000, displacementAt: try point("displacement_at", in: found))
        }
        return CADHeat(
            hottest: try number("hottest"), hottestAt: try point("hottest_at"), coldest: try number("coldest"), coldestAt: try point("coldest_at"),
            probes: try probes.map {
                CADHeat.Probe(at: try point("at", in: $0), kelvin: try number("kelvin", in: $0), vonMises: ($0["von_mises"] as? Double).map { $0 * 1e6 })
            },
            stress: stress, nodes: reply["nodes"] as? Int ?? 0, elements: reply["elements"] as? Int ?? 0, meshSize: try number("mesh_size"),
            seconds: try number("seconds"))
    }
}
