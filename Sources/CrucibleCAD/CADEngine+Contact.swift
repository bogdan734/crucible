import Foundation
import simd

extension CADEngine {
    /// Presses the parts of an assembly together as `study.loads` say, each where it stands and of its own material, left apart where
    /// they touch: the faces of two parts that face each other within a contact's gap carry pressure between them, and shear when the
    /// contact has friction. CalculiX solves it on gmsh's first-order tetrahedra, both inside FreeCAD. A force on a part that nothing but
    /// its contacts hold is borne by moving its face along the force, solve after solve, until the force against the face is the force
    /// asked (`CADPress`). Throws when the study is not complete, when a region matches no face of its part, when no faces meet, when the
    /// solver gives no answer, or when the force is not found in `CADPress.tries` solves.
    public func contact(placing parts: [CADAssemblyPart], study: CADContactStudy) async throws -> CADContactResult {
        if let problem = study.problem(parts: parts.map(\.name)) { throw CADError.failed(problem) }
        guard let press = study.press, let force = press.load.force else { return try await solved(placing: parts, study: study) }
        let target = simd_length(SIMD3(force[0], force[1], force[2])), way = SIMD3(force[0], force[1], force[2]) / target
        // The faces stand at most a gap apart, so a face moved twice the gap along their normal has touched.
        var travel = 2 * (study.contacts.filter { $0.between.contains(press.part) }.map(\.gap).max() ?? 0)
        var tried: [(travel: Double, force: Double)] = []
        for _ in 0..<CADPress.tries {
            var trial = study
            let moved = way * travel
            trial.loads = [CADPartLoad(part: press.part, load: CADLoad(region: press.load.region, displacement: [moved.x, moved.y, moved.z]))]
            var found = try await solved(placing: parts, study: trial)
            guard let pushed = found.pushed else { throw CADError.failed("the engine's contact reply lacks pushed") }
            let bears = simd_dot(pushed, way)
            if abs(bears / target - 1) <= CADPress.tolerance {
                found.travel = moved / 1000
                return found
            }
            tried.append((travel, bears))
            let clearance = found.contacts.filter { $0.between.contains(press.part) }.map(\.clearance).min() ?? 0
            travel = CADPress.nextTravel(target: target, clearance: clearance * 1000, tried: tried)
        }
        throw CADError.failed(String(
            format: "pressing %@ with %.4g N: after %d solves its face bore %.4g N; ask for its face to be moved instead", press.part, target, CADPress.tries,
            tried.last?.force ?? 0))
    }

    private func solved(placing parts: [CADAssemblyPart], study: CADContactStudy) async throws -> CADContactResult {
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        var body: [String: Any] = [
            "op": "contact_stress", "parts": try Self.placedParts(parts, materials: study.materials),
            "supports": try study.supports.map { ["part": $0.part, "region": try object($0.region)] },
            "loads": try study.loads.map { given -> [String: Any] in
                var load = try object(given.load) as? [String: Any] ?? [:]
                load["part"] = given.part
                return load
            },
            "contacts": study.contacts.map { contact -> [String: Any] in
                var entry: [String: Any] = ["between": contact.between, "gap": contact.gap]
                if let friction = contact.friction { entry["friction"] = friction }
                return entry
            },
        ]
        if let size = study.meshSize { body["mesh_size"] = size }
        if let size = study.fineSize { body["fine_size"] = size }
        if let increments = study.increments { body["increments"] = increments }
        let reply = try await request(body)

        func number(_ name: String, in entry: [String: Any] = reply) throws -> Double {
            guard let value = entry[name] as? Double else { throw CADError.failed("the engine's contact reply lacks \(name)") }
            return value
        }
        guard let found = reply["contacts"] as? [[String: Any]], found.count == study.contacts.count else {
            throw CADError.failed("the engine's contact reply lacks a contact")
        }
        let contacts = try found.map { entry -> CADContactResult.Contact in
            guard let between = entry["between"] as? [String], let at = entry["pressure_at"] as? [Double], at.count == 3 else {
                throw CADError.failed("the engine's contact reply lacks between or pressure_at")
            }
            return CADContactResult.Contact(
                between: between, normalForce: try number("normal_force", in: entry), shearForce: try number("shear_force", in: entry),
                area: try number("area", in: entry) / 1e6, maxPressure: try number("max_pressure", in: entry) * 1e6, pressureAt: SIMD3(at[0], at[1], at[2]) / 1000,
                clearance: try number("clearance", in: entry) / 1000)
        }
        let steps = try (reply["steps"] as? [[String: Any]] ?? []).map { entry -> CADContactResult.Step in
            guard let pushed = entry["pushed"] as? [Double], pushed.count == 3 else { throw CADError.failed("the engine's contact reply lacks pushed") }
            return CADContactResult.Step(
                fraction: try number("time", in: entry), pushed: SIMD3(pushed[0], pushed[1], pushed[2]), area: try number("area", in: entry) / 1e6,
                normalForce: try number("normal_force", in: entry))
        }
        var pushed: SIMD3<Double>?
        if let given = reply["pushed"] {
            guard let force = given as? [Double], force.count == 3 else { throw CADError.failed("the engine's contact reply has no [fx, fy, fz] in pushed") }
            pushed = SIMD3(force[0], force[1], force[2])
        }
        return CADContactResult(
            contacts: contacts, steps: steps, pushed: pushed, nodes: reply["nodes"] as? Int ?? 0, elements: reply["elements"] as? Int ?? 0,
            meshSize: try number("mesh_size"), seconds: try number("seconds"))
    }
}
