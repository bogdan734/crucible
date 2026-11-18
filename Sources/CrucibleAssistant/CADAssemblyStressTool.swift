import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// `cad_stress` asked of an assembly: its parts held and pushed as one, bonded where they touch.
extension ToolBox {
    func assemblyStress(_ target: Component, _ members: [String: JSONValue], cad: CADPartBuilder, environment: CADEnvironment?) async throws -> JSONValue {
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
        if members["contacts"] != nil || members["fineSize"] != nil || members["impact"] != nil {
            return try await assemblyContact(target, assembly, members, environment: environment, cad: cad)
        }
        let object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let names = assembly.parts.map(\.id.raw)
        let own = try materials(of: assembly)
        let study: CADAssemblyStudy
        do {
            study = try CADStudyReader.assemblyStudy(from: object, parts: names, own: own, known: cards)
        } catch {
            throw Failure(error.description)
        }
        try Self.zincNeedsSteel(environment, materials: Array(study.materials.values), of: target.id.raw)
        report("Считаю прочность сборки «\(target.name)»: деталей \(names.count), сетка и расчёт, это до минуты")
        let found: CADAssemblyStress
        do {
            found = try await assembly.stress(builder: cad, study: study)
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        let answer = Self.assemblyAnswer(found, study: study)
        guard let environment, case .object(var object) = answer else { return answer }
        let celsius = environment.celsius ?? 20
        var lives: [JSONValue] = []
        for part in found.parts.sorted(by: { $0.safetyFactorAway < $1.safetyFactorAway }) {
            guard let material = study.materials[part.name], let id = assembly.parts.first(where: { $0.id.raw == part.name })?.id else {
                throw Failure("\(part.name) was solved but is no part of \(target.id.raw)")
            }
            let wall = try await thinnestWall(id, of: material, cad: cad)
            let life = CADLife.of(
                material, in: environment, celsius: celsius, wall: wall, safetyFactor: part.safetyFactorAway, stress: part.maxVonMisesAway,
                cycled: study.cycle != nil)
            var entry = Self.lifeAnswer(life, material: material, environment: environment, stress: part.maxVonMisesAway)
            entry["part"] = .string(part.name)
            lives.append(.object(entry))
        }
        object["life"] = [
            "environment": .string(Self.environmentWords(environment, celsius: celsius)), "parts": .array(lives),
            "flags": .array(Self.galvanicWords(found.joints.map(\.between), materials: study.materials, in: environment).map { .string($0) }),
        ]
        return .object(object)
    }

    /// Whether a bonded joint would hold as a joint that is only pressed together: it opens where the parts pull apart, and slides as a
    /// whole unless its friction reaches what it needs. Pulls on under 1 % of it are the edges of a bond and do not count.
    static func jointVerdict(_ joint: CADAssemblyStress.Joint) -> String {
        // With screws the joint is judged at their least preload, less settling: it opens once the force pressing it shut is gone.
        if let clamp = joint.clampLow {
            if clamp <= 0 {
                return "opens at the screws' least preload: the loads take away the force that pressed it shut; past that a bonded model says too little, prying needs real contact"
            }
            let friction = joint.frictionNeededLow.map { String(format: "; not to slide it needs a friction coefficient of %.2g or more", $0) } ?? ""
            return String(format: "stays shut at the screws' least preload, pressed by %.3g kN", clamp / 1000) + friction
        }
        if joint.openingShare > 0.01 {
            return String(format: "opens over %.0f %% of it, pulled apart by up to %.3g MPa: a joint only pressed together separates there", joint.openingShare * 100, joint.maxTension / 1e6)
        }
        guard let friction = joint.frictionNeeded else { return "carries nothing" }
        return String(format: "stays shut; not to slide it needs a friction coefficient of %.2g or more", friction)
    }

    /// A weld by EN 1993-1-9, in megapascals and cycles.
    static func weldAnswer(_ weld: CADAssemblyStress.Weld, asked: Double?) -> JSONValue {
        func count(_ cycles: Double) -> String { String(format: "%.2g", cycles) }
        let verdict: String
        switch (weld.combinedLife, asked) {
        case (nil, _): verdict = "lasts for ever: its ranges stay under the cut-offs of its categories"
        case (let life?, let asked?) where life >= asked: verdict = "lasts the \(count(asked)) cycles asked and fails after about \(count(life))"
        case (let life?, let asked?): verdict = "fails after about \(count(life)) cycles, before the \(count(asked)) asked"
        case (let life?, nil): verdict = "fails after about \(count(life)) cycles"
        }
        var entry: [String: JSONValue] = [
            "between": .array(weld.between.map { .string($0) }), "verdict": .string(verdict),
            "categoryMPa": .number(Digits.significant(weld.category / 1e6)), "shearCategoryMPa": .number(Digits.significant(weld.shearCategory / 1e6)),
            "rangeMPa": .number(Digits.significant(weld.range / 1e6)), "shearRangeMPa": .number(Digits.significant(weld.shearRange / 1e6)),
            "note": .string("EN 1993-1-9: the nominal range across the joint, (1 − R) times its force over its area, against the category from the code's tables 8.1 to 8.10 (71 a transverse butt weld made from one side, unless said); γ_Mf 1.15; the steel's grade and the mean stress do not count, an as-welded joint already holds tension up to the yield"),
        ]
        entry["lifeCycles"] = weld.combinedLife.map { .number(Digits.significant($0)) }
        return .object(entry)
    }

    /// A screw tightened, in kilonewtons: the preload it may have, what settling took, what the loads add, the force in it, and how far
    /// it is from the limits of its class.
    static func screwAnswer(_ screw: CADAssemblyStress.Screw, given: CADScrew?) -> JSONValue {
        func kilonewtons(_ newtons: Double) -> JSONValue { .number(Digits.significant(newtons / 1000)) }
        let tightened = screw.preloadHigh <= screw.assemblyLimit
            ? String(format: "tightened within its limit: %.3g kN at most against the %.3g kN its class bears while the thread twists it", screw.preloadHigh / 1000, screw.assemblyLimit / 1000)
            : String(format: "overtightened: %.3g kN at most against the %.3g kN its class bears while the thread twists it", screw.preloadHigh / 1000, screw.assemblyLimit / 1000)
        let service = screw.serviceSafety >= 1
            ? String(format: "with the loads on it carries up to %.3g kN, safety %.3g against its proof strength", screw.forceHigh / 1000, screw.serviceSafety)
            : String(format: "with the loads on it carries %.3g kN, past its proof strength (safety %.3g)", screw.forceHigh / 1000, screw.serviceSafety)
        var entry: [String: JSONValue] = [
            "part": .string(screw.name), "verdict": .string(tightened + "; " + service),
            "preloadKN": ["least": kilonewtons(screw.preloadLow), "most": kilonewtons(screw.preloadHigh)], "settlingLossKN": kilonewtons(screw.settlingLoss),
            "loadAddsKN": kilonewtons(screw.loadForce), "forceKN": ["least": kilonewtons(screw.forceLow), "most": kilonewtons(screw.forceHigh)],
            "assemblyLimitKN": kilonewtons(screw.assemblyLimit), "serviceSafety": .number(Digits.significant(screw.serviceSafety)),
            "resilienceUmPerKN": .number(Digits.significant(screw.resilience * 1e9)),
        ]
        if let given {
            entry["tightening"] = .string(
                String(format: "%@ (preload scattered by %.2g), thread friction %.2g, head friction %.2g, settling %.3g µm", given.method.rawValue, given.method.scatter,
                    given.threadFriction, given.headFriction, given.settling * 1e6))
        }
        return .object(entry)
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
            "joints": .array(
                found.joints.map { joint in
                    var entry: [String: JSONValue] = [
                        "between": .array(joint.between.map { .string($0) }), "areaMm2": .number(Digits.significant(joint.area * 1e6)),
                        "verdict": .string(Self.jointVerdict(joint)), "opensPercent": .number(Digits.significant(joint.openingShare * 100)),
                        "maxTensionMPa": .number(Digits.significant(joint.maxTension / 1e6)), "tensionAtMm": millimetres(joint.tensionAt),
                    ]
                    entry["frictionNeeded"] = joint.frictionNeeded.map { .number(Digits.significant($0)) }
                    entry["clampAtLeastPreloadKN"] = joint.clampLow.map { .number(Digits.significant($0 / 1000)) }
                    entry["clampAtMostPreloadKN"] = joint.clampHigh.map { .number(Digits.significant($0 / 1000)) }
                    entry["frictionNeededAtLeastPreload"] = joint.frictionNeededLow.map { .number(Digits.significant($0)) }
                    return .object(entry)
                }),
            "note": .string(
                "parts that touch are bonded in the model, as if glued or welded; each joint says whether a real one, only pressed together, would open or slide. "
                    + (study.screws.isEmpty
                        ? "No screw is tightened: give screws to count their preload"
                        : "Screws are tightened by superposition, a slice of each shank cooled on the same mesh; the joints are judged at the least preload, less settling, the parts at the largest")),
            "massKg": .number(Digits.significant(found.parts.map(\.mass).reduce(0, +))),
            "mesh": mesh(found.meshSize, elements: found.elements, seconds: found.seconds),
        ]
        if !found.welds.isEmpty {
            answer["welds"] = .array(found.welds.map { weldAnswer($0, asked: study.cycle?.cycles) })
        }
        if !found.screws.isEmpty {
            answer["screws"] = .array(found.screws.map { screw in screwAnswer(screw, given: study.screws.first { $0.part == screw.name }) })
        }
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
        answer["materialNotes"] = Self.notes(of: study.materials.keys.sorted().compactMap { study.materials[$0] })
        return .object(answer)
    }
}
