import Foundation
import simd

extension CADEngine {
    /// Holds `recipe`'s solid where `study.supports` say, pushes it as `study.loads` say, and reports what a linear elastic
    /// solve finds: gmsh makes the mesh (tetrahedra of the second order) and CalculiX solves it, both inside FreeCAD.
    /// Throws when the study is not complete, when a region matches no face, or when the solver gives no answer.
    public func stress(_ recipe: CADRecipe, study: CADStudy) async throws -> CADStress {
        if let problem = study.problem() { throw CADError.failed(problem) }
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var body: [String: Any] = [
            "op": "stress", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path,
            "material": ["youngs": study.material.youngs / 1e6, "poisson": study.material.poisson, "density": study.material.density],
            "supports": try study.supports.map(object), "loads": try study.loads.map(object),
        ]
        if let size = study.meshSize { body["mesh_size"] = size }
        if let gravity = study.gravity { body["gravity"] = [gravity.x, gravity.y, gravity.z] }
        if let hardening = study.hardening { body["plastic"] = ["yield": study.material.yieldStrength / 1e6, "hardening": hardening / 1e6] }
        if study.largeDeflection { body["large_deflection"] = true }
        if study.plot { body["field"] = newFile(extension: "stress").path }
        let reply = try await request(body)
        if let carried = reply["collapsed"] as? Double { throw CADError.collapsed(carried: carried) }
        return try CADStress(engineReply: reply, material: study.material)
    }
}

extension CADStress {
    /// What the engine says of a solved part, in millimetres and megapascals, in metres and pascals; the safety factors and the
    /// mass are of `material`.
    init(engineReply reply: [String: Any], material: CADMaterial) throws {
        func number(_ name: String) throws -> Double {
            guard let value = reply[name] as? Double else { throw CADError.failed("the engine's stress reply lacks \(name)") }
            return value
        }
        func point(_ name: String) throws -> SIMD3<Double> {
            guard let values = reply[name] as? [Double], values.count == 3 else { throw CADError.failed("the engine's stress reply lacks \(name)") }
            return SIMD3(values[0], values[1], values[2]) / 1000
        }
        let largest = try number("max_von_mises") * 1e6
        let away = try number("max_von_mises_away") * 1e6
        let volume = try number("volume") / 1e9
        self.init(
            maxVonMises: largest, vonMisesAt: try point("von_mises_at"), vonMisesFromSupport: try number("von_mises_from_support") / 1000,
            maxVonMisesAway: away, vonMisesAwayAt: try point("von_mises_away_at"),
            maxDisplacement: try number("max_displacement") / 1000, displacementAt: try point("displacement_at"), displacement: try point("displacement"),
            safetyFactor: largest > 0 ? material.yieldStrength / largest : .infinity,
            safetyFactorAway: away > 0 ? material.yieldStrength / away : .infinity,
            volume: volume, mass: volume * material.density,
            nodes: reply["nodes"] as? Int ?? 0, elements: reply["elements"] as? Int ?? 0,
            meshSize: try number("mesh_size"), seconds: try number("seconds"))
        fieldFile = (reply["field"] as? String).map { URL(fileURLWithPath: $0) }
        if let strain = reply["max_plastic_strain"] as? Double {
            maxPlasticStrain = strain
            plasticStrainAt = try point("plastic_strain_at")
        }
    }
}
