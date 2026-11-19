import CrucibleCAD
import CrucibleCore
import Foundation

/// `cad_stress` asked of an assembly with `contacts`: its parts pressed together and left apart where they touch.
extension ToolBox {
    func assemblyContact(_ target: Component, _ assembly: CADAssembly, _ members: [String: JSONValue], environment: CADEnvironment?, cad: CADPartBuilder) async throws -> JSONValue {
        if environment != nil { throw Failure("environment is asked of a bonded assembly, not of contacts") }
        let object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let names = assembly.parts.map(\.id.raw)
        let own = try materials(of: assembly)
        let study: CADContactStudy
        let strike: CADImpact?
        do {
            study = try CADStudyReader.contactStudy(from: object, parts: names, own: own, known: cards)
            strike = try CADStudyReader.strike(from: object)
        } catch {
            throw Failure(error.description)
        }
        if let strike {
            report("Считаю удар в сборке «\(target.name)»: деталей \(names.count), контакт ступенями, это до двух минут")
            let stopped: CADImpactResult
            do {
                stopped = try await assembly.impact(strike, builder: cad, study: study)
            } catch {
                throw Failure(Self.describeStudy(error, of: target.id.raw))
            }
            return Self.impactAnswer(stopped, strike: strike, study: study)
        }
        report("Считаю контакт в сборке «\(target.name)»: деталей \(names.count), сетка и расчёт, это до двух минут")
        let found: CADContactResult
        do {
            found = try await assembly.contact(builder: cad, study: study)
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        return Self.contactAnswer(found, study: study)
    }

    /// How a strike ended, in millimetres, newtons, microseconds and megapascals, and in words: whether the metal holds under it.
    static func impactAnswer(_ found: CADImpactResult, strike: CADImpact, study: CADContactStudy) -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        var answer: [String: JSONValue] = [
            "energyJ": rounded(strike.energy), "approachMm": rounded(found.approach * 1000), "peakForceN": rounded(found.peakForce),
            "decelerationG": rounded(found.peakForce / strike.mass / 9.80665), "durationUs": rounded(found.duration * 1e6),
            "patchRadiusMm": rounded((found.area / .pi).squareRoot() * 1000), "meanPressureMPa": rounded(found.meanPressure / 1e6), "pushUsed": rounded(found.share),
        ]
        let weakest = study.contacts[0].between.compactMap { name in study.materials[name].map { (name: name, yield: $0.yieldStrength) } }.min { $0.yield < $1.yield }
        if let weakest, found.meanPressure > weakest.yield {
            answer["verdict"] = .string(
                "the metal flows: the mean pressure over the patch, \(Int((found.meanPressure / 1e6).rounded())) MPa, is over the yield strength of \(weakest.name), "
                + "\(Int((weakest.yield / 1e6).rounded())) MPa. This answer is elastic: it overstates the force and understates the approach, so take the force as an upper bound")
        } else {
            answer["verdict"] = .string("elastic: the mean pressure over the patch stays under the yield strength of both parts")
        }
        if found.share < 0.35, let push = study.loads.first?.load.displacement {
            let length = (push[0] * push[0] + push[1] * push[1] + push[2] * push[2]).squareRoot()
            answer["hint"] = .string("the body stopped within \(Int((found.share * 100).rounded())) % of the push: a displacement of about \(Digits.significant(1.4 * found.share * length)) mm reads the curve finer")
        }
        answer["trust"] = .string(
            "The energy method on CalculiX's contact (first-order tetrahedra, elastic): the parts are pressed in rising steps, the force on the face that moves is read, and "
            + "the body stops where the work of that force is half its mass times its speed squared; the displacement of the load is how far that face may go, not a result. "
            + "Checked against Hertz (a steel ball on a plate at 2 m/s: approach +2 %, peak force -1 %, duration +2 %). Left out: the inertia of the parts and the waves in "
            + "them, so the strike must last much longer than a wave takes across a part (in steel some 5 mm a microsecond), the flow of the metal, and the rebound after the parts "
            + "part. The body is guided along the straight line of the push: a free body struck at an angle would slide sideways, with less force.")
        return .object(answer)
    }

    /// What a contact study found, in newtons, square millimetres, megapascals and millimetres.
    static func contactAnswer(_ found: CADContactResult, study: CADContactStudy) -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        var entries: [JSONValue] = []
        for (measured, asked) in zip(found.contacts, study.contacts) {
            let ratio = measured.shearForce / measured.normalForce
            var entry: [String: JSONValue] = [
                "between": .array(measured.between.map { .string($0) }), "normalForceN": rounded(measured.normalForce), "shearForceN": rounded(measured.shearForce),
                "areaMm2": rounded(measured.area * 1e6), "patchRadiusMm": rounded(measured.radius * 1000),
                "meanPressureMPa": rounded(measured.normalForce / measured.area / 1e6), "maxPressureMPa": rounded(measured.maxPressure / 1e6),
                "maxPressureAtMm": .array([measured.pressureAt.x, measured.pressureAt.y, measured.pressureAt.z].map { rounded($0 * 1000) }),
                "shearOverNormal": rounded(ratio),
            ]
            if let friction = asked.friction, friction > 0 {
                entry["frictionCoefficient"] = rounded(friction)
                entry["verdict"] = .string(ratio >= 0.97 * friction
                    ? "slides: the shear has used up the friction, the coefficient times the force pressing the parts together"
                    : "sticks: the friction carries the shear, below its limit of the coefficient times the force pressing the parts together")
            } else {
                entry["verdict"] = .string("no friction asked: the faces carry pressure only")
            }
            entries.append(.object(entry))
        }
        var answer: [String: JSONValue] = [
            "contacts": .array(entries),
            "mesh": ["nodes": .number(Double(found.nodes)), "elements": .number(Double(found.elements)), "sizeMm": rounded(found.meshSize), "seconds": rounded(found.seconds)],
            "trust": .string(
                "CalculiX's face-to-face penalty contact on first-order tetrahedra (on second-order ones its forces do not balance: one part gets a third of what the other does), "
                + "elastic. A displacement presses the parts and the force is a result; a force on a part that only its contacts hold is borne by moving its face along it, solve "
                + "after solve, until the face bears it to 0.5 %, the face going only along the force as under a press's platen. Checked against Hertz (a steel ball on a plate: "
                + "patch radius +4 %, mean pressure -8 %, the largest nodal pressure 0 %; pressed by a force, the same within 1 % and the approach -1.4 %) and Coulomb (a block "
                + "that slides: shear over normal force the coefficient to four digits). The nodal pressure is ragged when the patch has fewer than about five elements across: "
                + "refine with fineSize (a fifth of the patch radius). First-order tetrahedra are stiff in bending: a part that bends under the pressing wants four elements across "
                + "its thickness. Two flat faces must not lie on each other: leave a gap of 0.01 mm."),
        ]
        if let travel = found.travel { answer["faceMovedMm"] = rounded((travel * travel).sum().squareRoot() * 1000) }
        return .object(answer)
    }
}
