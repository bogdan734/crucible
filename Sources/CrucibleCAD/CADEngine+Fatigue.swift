import CrucibleGeometry
import Foundation
import simd

extension CADEngine {
    /// How `recipe`'s solid stands up to its loads coming and going as `cycle` says: CalculiX solves the steady loads (with gravity)
    /// and the cycling ones apart, on the same mesh, and at every node two element sizes from the supports the amplitude is the von
    /// Mises stress of the cycling part and the mean the first invariant of the whole mean state (Sines: a mean shear does no harm,
    /// compression earns no credit). The margin is Goodman's against the endurance after Marin's factors, the part's size from its
    /// box; the life follows Basquin's line. Throws when the study or the cycle is not complete, or the material has no fatigue data.
    public func fatigue(_ recipe: CADRecipe, study: CADStudy, cycle: CADCycle) async throws -> CADFatigue {
        if let problem = study.problem() { throw CADError.failed(problem) }
        if let problem = cycle.problem() { throw CADError.failed(problem) }
        guard let data = study.material.fatigue else {
            throw CADError.failed("material \(study.material.name) has no fatigue data: its endurance is not known here")
        }
        guard study.loads.contains(where: { !$0.steady }) else { throw CADError.failed("a cycle needs a load that comes and goes: every load is steady") }
        guard study.hardening == nil else { throw CADError.failed("fatigue here is of a part that stays elastic: leave plastic out") }
        guard let reliability = CADFatigueRules.reliability(cycle.reliability) else { throw CADError.failed("reliability is none of the table") }

        let box = try await run(recipe).bounds
        let surface =
            cycle.roughness.map { CADFatigueRules.roughness(rz: $0, ultimate: data.ultimate, aluminium: data.aluminium) }
            ?? CADFatigueRules.surface(cycle.finish, ultimate: data.ultimate)
        let sizeAndLoading = CADFatigueRules.sizeAndLoading(cycle.loading, sizes: (box.max - box.min) * 1000)
        let endurance = surface * sizeAndLoading * reliability * data.endurance
        let line = CADFatigueRules.line(ultimate: data.ultimate, endurance: endurance, enduranceCycles: data.enduranceCycles)
        let strength =
            cycle.cycles.map { cycles in data.limit && cycles >= data.enduranceCycles ? endurance : line.strength(at: max(cycles, 1e3)) } ?? endurance

        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var body: [String: Any] = [
            "op": "fatigue", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path,
            "material": ["youngs": study.material.youngs / 1e6, "poisson": study.material.poisson, "density": study.material.density],
            "supports": try study.supports.map(object), "steady": try study.loads.filter(\.steady).map(object),
            "cyclic": try study.loads.filter { !$0.steady }.map(object), "ratio": cycle.ratio, "strength": strength / 1e6,
            "ultimate": data.ultimate / 1e6, "yield": study.material.yieldStrength / 1e6, "residual": cycle.residual / 1e6,
        ]
        if let size = study.meshSize { body["mesh_size"] = size }
        if let gravity = study.gravity { body["gravity"] = [gravity.x, gravity.y, gravity.z] }
        let reply = try await request(body)

        func number(_ name: String) throws -> Double {
            guard let value = reply[name] as? Double else { throw CADError.failed("the engine's fatigue reply lacks \(name)") }
            return value
        }
        guard let at = reply["at"] as? [Double], at.count == 3 else { throw CADError.failed("the engine's fatigue reply lacks at") }
        let amplitude = try number("amplitude") * 1e6, mean = try number("mean") * 1e6
        let reversed = CADFatigueRules.equivalentReversed(amplitude: amplitude, mean: mean, ultimate: data.ultimate)
        let life: Double? = data.limit && reversed <= endurance ? nil : (reversed.isFinite ? line.cycles(at: reversed) : 0)
        return CADFatigue(
            safety: reply["safety"] as? Double ?? .infinity, at: SIMD3(at[0], at[1], at[2]) / 1000, amplitude: amplitude, mean: mean,
            strength: strength, surface: surface, sizeAndLoading: sizeAndLoading, reliability: reliability,
            yieldSafety: reply["yield_safety"] as? Double ?? .infinity, life: life, nodes: reply["nodes"] as? Int ?? 0,
            elements: reply["elements"] as? Int ?? 0, meshSize: try number("mesh_size"), seconds: try number("seconds"))
    }
}
