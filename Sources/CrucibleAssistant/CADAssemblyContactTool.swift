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
        do {
            study = try CADStudyReader.contactStudy(from: object, parts: names, own: own, known: cards)
        } catch {
            throw Failure(error.description)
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
        return [
            "contacts": .array(entries),
            "mesh": ["nodes": .number(Double(found.nodes)), "elements": .number(Double(found.elements)), "sizeMm": rounded(found.meshSize), "seconds": rounded(found.seconds)],
            "trust": .string(
                "CalculiX's face-to-face penalty contact on first-order tetrahedra (on second-order ones its forces do not balance: one part gets a third of what the other does), "
                + "elastic, the parts pressed by moving a face: the force is a result, not an input. Checked against Hertz (a steel ball on a plate: patch radius +4 %, mean pressure -8 %, "
                + "the largest nodal pressure 0 %) and Coulomb (a block that slides: shear over normal force the coefficient to four digits). The nodal pressure is ragged when the patch "
                + "has fewer than about five elements across: refine with fineSize (a fifth of the patch radius). First-order tetrahedra are stiff in bending: a part that bends under "
                + "the pressing wants four elements across its thickness. Two flat faces must not lie on each other: leave a gap of 0.01 mm."),
        ]
    }
}
