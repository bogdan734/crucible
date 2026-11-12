import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// `cad_stress` asked of an assembly: its parts held and pushed as one, bonded where they touch.
extension ToolBox {
    func assemblyStress(_ target: Component, _ members: [String: JSONValue], cad: CADPartBuilder) async throws -> JSONValue {
        let assembly: CADAssembly
        do {
            assembly = try CADAssembly.read(target.id, in: store.graph, registry: store.registry)
        } catch {
            throw Failure(Self.describeCAD(error, of: target.id.raw))
        }
        guard !assembly.parts.isEmpty else { throw Failure("\(target.id.raw) holds no CAD part") }
        for word in ["plastic", "hardeningMPa", "buckling"] where members[word] != nil {
            throw Failure("\(word) is for one part: ask it of a part of \(target.id.raw)")
        }
        let object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let names = assembly.parts.map(\.id.raw)
        let study: CADAssemblyStudy
        do {
            study = try CADStudyReader.assemblyStudy(from: object, parts: names, own: assembly.materials)
        } catch {
            throw Failure(error.description)
        }
        report("Считаю прочность сборки «\(target.name)»: деталей \(names.count), сетка и расчёт, это до минуты")
        let found: CADAssemblyStress
        do {
            found = try await assembly.stress(builder: cad, study: study)
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        return Self.assemblyAnswer(found, study: study)
    }

    /// What a study of an assembly found, part by part with the most loaded first, in megapascals, millimetres and kilograms.
    static func assemblyAnswer(_ found: CADAssemblyStress, study: CADAssemblyStudy) -> JSONValue {
        func megapascals(_ pascals: Double) -> JSONValue { .number(Digits.significant(pascals / 1e6)) }
        func number(_ value: Double) -> String { String(format: "%.3g", value) }
        let ordered = found.parts.sorted { $0.safetyFactorAway < $1.safetyFactorAway }
        var answer: [String: JSONValue] = [
            "parts": .array(
                ordered.map { part in
                    [
                        "part": .string(part.name), "material": .string(study.materials[part.name]?.name ?? ""), "peakMPa": megapascals(part.maxVonMises),
                        "peakAtMm": millimetres(part.vonMisesAt), "awayMPa": megapascals(part.maxVonMisesAway), "awayAtMm": millimetres(part.vonMisesAwayAt),
                        "safetyFactorAway": .number(Digits.significant(part.safetyFactorAway)), "massKg": .number(Digits.significant(part.mass)),
                    ]
                }),
            "movement": [
                "largestMm": .number(Digits.significant(found.maxDisplacement * 1000)), "atMm": millimetres(found.displacementAt),
                "directionMm": millimetres(found.displacement),
            ],
            "joints": .number(Double(found.joints)),
            "note": "parts that touch are bonded, as if glued or welded: a joint that opens or slides, friction and the preload of screws are not counted yet",
            "massKg": .number(Digits.significant(found.parts.map(\.mass).reduce(0, +))),
            "mesh": mesh(found.meshSize, elements: found.elements, seconds: found.seconds),
        ]
        if let worst = ordered.first {
            let away = "\(number(worst.maxVonMisesAway / 1e6)) MPa away from supports and joints, safety factor \(number(worst.safetyFactorAway))"
            let limit = number((study.materials[worst.name]?.yieldStrength ?? 0) / 1e6)
            answer["verdict"] = .string(
                found.parts.allSatisfy { $0.safetyFactor >= 1 }
                    ? "holds: the most loaded part, \(worst.name), carries \(away)"
                    : worst.safetyFactorAway >= 1
                        ? "yields only at a support or a joint, where a rigid hold or a bond makes the stress grow as the mesh gets finer; away from them the most loaded part, \(worst.name), carries \(away)"
                        : "yields: \(worst.name) reaches \(number(worst.maxVonMisesAway / 1e6)) MPa at \(place(worst.vonMisesAwayAt)), above its yield strength of \(limit) MPa; safety factor \(number(worst.safetyFactorAway))")
        }
        return .object(answer)
    }
}
