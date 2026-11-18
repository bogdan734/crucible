import Foundation
import simd

extension CADEngine {
    /// The parts as the engine takes them: each with its STEP file, its pose and its material (megapascals, kilograms per cubic metre).
    static func placedParts(_ parts: [CADAssemblyPart], materials: [String: CADMaterial]) throws -> [[String: Any]] {
        try parts.map { part in
            guard let material = materials[part.name] else { throw CADError.failed("part \(part.name) has no material") }
            return [
                "name": part.name, "step": part.step.path, "position": millimetres(part.pose.position), "rotation": degrees(part.pose.rotation),
                "material": ["youngs": material.youngs / 1e6, "poisson": material.poisson, "density": material.density],
            ]
        }
    }

    /// Holds and pushes the parts of an assembly, each where it stands and of its own material, as one, bonded where two parts touch.
    /// CalculiX solves it on gmsh's second-order tetrahedra, both inside FreeCAD. Throws when the study is not complete or when a
    /// region matches no face of its part.
    public func stress(placing parts: [CADAssemblyPart], study: CADAssemblyStudy) async throws -> CADAssemblyStress {
        if let problem = study.problem(parts: parts.map(\.name)) { throw CADError.failed(problem) }
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var body: [String: Any] = [
            "op": "assembly_stress", "parts": try Self.placedParts(parts, materials: study.materials),
            "supports": try study.supports.map { ["part": $0.part, "region": try object($0.region)] },
            "loads": try study.loads.map { given -> [String: Any] in
                var load = try object(given.load) as? [String: Any] ?? [:]
                load["part"] = given.part
                return load
            },
        ]
        if let size = study.meshSize { body["mesh_size"] = size }
        if let gravity = study.gravity { body["gravity"] = [gravity.x, gravity.y, gravity.z] }
        if study.jointForces || !study.welds.isEmpty { body["joint_forces"] = true }
        if !study.welds.isEmpty, study.loads.contains(where: \.load.steady) {
            body["cyclic_loads"] = try study.loads.filter { !$0.load.steady }.map { given -> [String: Any] in
                var load = try object(given.load) as? [String: Any] ?? [:]
                load["part"] = given.part
                return load
            }
        }
        body["screws"] = study.screws.map { screw -> [String: Any] in
            ["part": screw.part, "preload_min": screw.leastPreload ?? 0, "preload_max": screw.largestPreload ?? 0, "settling": screw.settling * 1000]
        }
        let reply = try await request(body)

        func number(_ name: String, in entry: [String: Any] = reply) throws -> Double {
            guard let value = entry[name] as? Double else { throw CADError.failed("the engine's assembly stress reply lacks \(name)") }
            return value
        }
        func point(_ name: String, in entry: [String: Any] = reply) throws -> SIMD3<Double> {
            guard let values = entry[name] as? [Double], values.count == 3 else { throw CADError.failed("the engine's assembly stress reply lacks \(name)") }
            return SIMD3(values[0], values[1], values[2]) / 1000
        }
        guard let found = reply["parts"] as? [[String: Any]], found.count == parts.count else {
            throw CADError.failed("the engine's assembly stress reply lacks a part")
        }
        let stressed = try found.map { entry -> CADAssemblyStress.Part in
            guard let name = entry["name"] as? String, let material = study.materials[name] else { throw CADError.failed("the engine named a part it was not given") }
            let largest = try number("max_von_mises", in: entry) * 1e6, away = try number("max_von_mises_away", in: entry) * 1e6
            return CADAssemblyStress.Part(
                name: name, maxVonMises: largest, vonMisesAt: try point("von_mises_at", in: entry), maxVonMisesAway: away,
                vonMisesAwayAt: try point("von_mises_away_at", in: entry), safetyFactor: largest > 0 ? material.yieldStrength / largest : .infinity,
                safetyFactorAway: away > 0 ? material.yieldStrength / away : .infinity, mass: try number("volume", in: entry) / 1e9 * material.density)
        }
        guard let checks = reply["joints"] as? [[String: Any]] else { throw CADError.failed("the engine's assembly stress reply lacks joints") }
        let joints = try checks.map { entry -> CADAssemblyStress.Joint in
            guard let between = entry["between"] as? [String] else { throw CADError.failed("the engine's assembly stress reply lacks between") }
            let low = entry["at_low"] as? [String: Any]
            return CADAssemblyStress.Joint(
                between: between, area: try number("area", in: entry) / 1e6, openingShare: try number("opening_share", in: entry),
                maxTension: try number("max_tension", in: entry) * 1e6, tensionAt: try point("tension_at", in: entry),
                frictionNeeded: entry["friction_needed"] as? Double, openingShareLow: low?["opening_share"] as? Double,
                frictionNeededLow: low?["friction_needed"] as? Double, clampLow: entry["clamp_low"] as? Double, clampHigh: entry["clamp_high"] as? Double,
                normalForce: entry["normal_force"] as? Double, shearForce: entry["shear_force"] as? Double)
        }
        // A study with welds has a cycle (`problem`); its ratio sets the range.
        let welded = try study.cycle.map { cycle in try study.welds.enumerated().map { index, weld -> CADAssemblyStress.Weld in
            let ratio = cycle.ratio
            guard let joint = joints.first(where: { Set($0.between) == Set(weld.between) }), let normal = joint.normalForce, let shear = joint.shearForce else {
                throw CADError.failed("weld \(index + 1): \(weld.between.joined(separator: " and ")) do not touch, so there is no joint to weld")
            }
            let range = (1 - ratio) * abs(normal) / joint.area, shearRange = (1 - ratio) * shear / joint.area
            let life = CADWeldRules.life(range: range, category: weld.category), shearLife = CADWeldRules.shearLife(range: shearRange, category: weld.shearCategory)
            return CADAssemblyStress.Weld(
                between: weld.between, category: weld.category, shearCategory: weld.shearCategory, range: range, shearRange: shearRange, life: life,
                shearLife: shearLife, combinedLife: CADWeldRules.combined(normal: life, shear: shearLife))
        } } ?? []
        let tightened = try (reply["screws"] as? [[String: Any]] ?? []).map { entry -> CADAssemblyStress.Screw in
            guard let name = entry["name"] as? String, let screw = study.screws.first(where: { $0.part == name }), let grade = CADBoltRules.grade(screw.grade),
                let pitch = screw.threadPitch
            else { throw CADError.failed("the engine named a screw it was not given") }
            let forceHigh = try number("force_high", in: entry)
            let limit = CADBoltRules.assemblyLimit(diameter: screw.diameter, pitch: pitch, yield: grade.yield, threadFriction: screw.threadFriction)
            return CADAssemblyStress.Screw(
                name: name, resilience: try number("resilience", in: entry) / 1000, settlingLoss: try number("settling_loss", in: entry),
                preloadLow: try number("preload_low", in: entry), preloadHigh: try number("preload_high", in: entry), loadForce: try number("load_force", in: entry),
                forceLow: try number("force_low", in: entry), forceHigh: forceHigh, assemblyLimit: limit,
                serviceSafety: grade.yield * CADBoltRules.stressArea(diameter: screw.diameter, pitch: pitch) / forceHigh)
        }
        return CADAssemblyStress(
            parts: stressed, maxDisplacement: try number("max_displacement") / 1000, displacementAt: try point("displacement_at"),
            displacement: try point("displacement"), joints: joints, screws: tightened, welds: welded, nodes: reply["nodes"] as? Int ?? 0,
            elements: reply["elements"] as? Int ?? 0, meshSize: try number("mesh_size"), seconds: try number("seconds"))
    }
}
