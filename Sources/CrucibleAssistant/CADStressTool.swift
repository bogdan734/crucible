import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// The tool that asks whether a CAD part holds: held somewhere, pushed somewhere else, solved on its exact solid.
extension ToolBox {
    static let cadStressTool = Tool(
        spec: ToolSpec(
            name: "cad_stress",
            description: """
                Check whether a CAD part holds a load: FreeCAD meshes the exact solid with tetrahedra and CalculiX solves \
                it, linear elastic, in seconds to a minute. part: a CAD part. material: steel, stainless steel, aluminium, \
                titanium or ABS (left out, it is the material the part has, if it has one); for any other give youngsGPa, \
                poisson, densityKgM3 and yieldMPa with it (material then names it). supports: the regions that hold the part still, fixed so that they do not move at all. loads: \
                what pushes, each {region, force} or {region, pressure}; force [fx, fy, fz] in N is spread over the region, \
                pressure in MPa is positive when it presses into the face and negative when it pulls. A region is {face} or \
                {axis}, with near? and radius?: face is how a flat face looks in the part's own drawing frame: top (+z), \
                bottom (-z), left (-x), right (+x), front (-y), back (+y), or +x … -z; axis (x, y or z) is every face of a \
                hole or shaft along it, a bolt hole to hold or a bore to press. gravity: true adds the part's own weight, \
                9.81 m/s2 down the part's -z, or give [gx, gy, gz] in m/s2; with it the loads may be left out. buckling: true \
                also finds how many times the loads would have to grow for the part to buckle, bow out of its line: ask it of \
                anything slender that is pressed along its length, a column, a strut, a thin wall. plastic: true lets the \
                material flow past its yield strength instead of staying elastic (without hardening, or rising by hardeningMPa \
                per unit of plastic strain): the answer then says how far it flows and where, or that it gives way, collapses, \
                at some share of the loads. largeDeflection: true solves the part as it bends far, the loads keeping their \
                direction while it turns away under them (slower): the plain solve is right while the part bends less than \
                about a twentieth of its length; past that it bends too far and too simply (a cantilever bent by P L²/EI = 1: \
                L/3 against the true 0.30 L). cycle asks whether the part lasts loads that come and go (fatigue): {ratio, \
                cycles?, finish?, roughnessRz?, reliability?, loading?, residualMPa?}; the loads not marked steady: true rise \
                and fall together between ratio times themselves and themselves (-1 back and forth, 0 from nothing to full), \
                the steady ones and gravity stay. cycles: how many it must last (left out: for ever, or for aluminium, which \
                has no endurance limit, the count of its data); finish ground, machined (the default), hot-rolled or \
                as-forged, or roughnessRz in µm; reliability 50, 90 (the default), 95, 99 or 99.9 percent of parts; loading \
                axial or bending (left out: whichever counts worse); residualMPa: a stress left at the surface, below 0 when \
                peened or rolled, above 0 by a weld. Steel, stainless steel, aluminium and titanium have fatigue data, ABS \
                and a material of one's own none. The answer then has fatigue: verdict, safetyFactor (Goodman's margin at \
                the worst point away from supports), lifeCycles, and what it assumes. Where a part \
                has several, near: [x, y, z] \
                (mm, a point of the part in its own frame) or radius (mm) picks one; the error lists the candidates. \
                Directions and points are in the part's own frame, lengths in mm. part may be an assembly too, a group of CAD \
                parts: its parts are solved as one, bonded where they touch, each of its own material (material is then for the \
                parts that have none); each support names its part, {"part": "base", "face": "bottom"}, and so does the region \
                of each load, both in the assembly's frame; the answer gives each part's stress, the most loaded first. screws \
                (assembly only): [{part, size: "M8", torqueNm or preloadKN, grade 8.8, 10.9 or 12.9, method torque, angle or \
                impact, threadFriction, headFriction, settlingUm}], each a part of the assembly with a round shank, tightened \
                before the loads come (the loads may then be left out); the answer gives each screw's preload range, what the \
                loads add to it and its margins, and judges each joint at the least preload. welded (assembly only, with \
                cycle): [{between: [part, part], category, shearCategory}] marks joints as full-penetration steel welds, judged \
                by EN 1993-1-9 for the category in MPa from its tables (71 if left out). environment asks what the air and \
                the years do to it: {class, years, outdoors?, celsius?, zincUm?}, class the air by ISO 9223 from C1 (heated \
                indoors), C2 (unheated, rural), C3 (urban, mild coast), C4 (industrial, coast), C5 (salt coast) to CX \
                (offshore, tropical), years how long it must last, outdoors true when it stands in the sun, celsius the \
                temperature it works at (20 if left out), zincUm the zinc on its steel; the answer then has life: for carbon \
                steel what each face loses, what that leaves of its thinnest wall and of its safety factor, for ABS the hours \
                in which heat takes half of its strength, and flags in words for what is not counted (pitting, salt, creep, \
                sunlight, corrosion fatigue, two metals that touch). Immersion, soil and chemicals are not covered. \
                contacts (assembly only): [{between: [part, part], friction?, gap?}] leaves those two parts apart instead of bonded: \
                CalculiX presses the faces of the two that face each other within gap mm (0.05 if left out), with Coulomb friction \
                when friction, the coefficient, is given. Something must press them together: a load {region, displacement: \
                [dx, dy, dz]} moves a face by that vector in mm, or a force {region, force: [fx, fy, fz]} on a part held by \
                nothing but its contacts, as the study's one load, moves that face along it until the face bears it (the answer \
                then has faceMovedMm). Leave the parts a hundredth \
                of a millimetre apart, not face to face. fineSize: the element size in mm round each contact (a fifth of the \
                patch's radius for a ball or a curved face). The answer then has contacts: for each, the force pressing the parts \
                together and the force sliding them, the area, the patch's radius, the mean and the largest pressure and where, \
                and whether it slides; no stress of the parts. impact (with contacts): {mass, speed}, kg and m/s, of a body that strikes the \
                parts, the first part of between: the answer is how they stop it, by the energy method. The load that moves a face is then \
                the way the struck face goes and the furthest it may, and it must go further than the body does (the answer says how far \
                if not; about 1.4 times the approach reads the curve fine). The answer has approachMm from the first touch, peakForceN, \
                decelerationG, durationUs (how long the parts touch), patchRadiusMm, meanPressureMPa and a verdict: the answer is elastic, \
                and where the metal flows the force is an upper bound. meshSize: the element size in mm; leave \
                it out and the engine chooses one (about 40 000 elements).
                Example, a bracket bolted down through its hole and loaded at its far end: {"part": "bracket", "material": \
                "steel", "supports": [{"axis": "z"}], "loads": [{"region": {"face": "right"}, "force": [0, 0, -500]}]}.
                The answer: verdict (holds, or where it yields), safetyFactor (yield strength over the largest stress; below \
                1 the material yields), the peak stress and where, the largest stress away from supports, how far the part \
                moves, its mass and the mesh. A rigid support makes the stress right at it grow as the mesh gets finer, so \
                when the verdict says the part yields only at a support, judge it by the stress away from supports. The \
                model is not changed.
                """,
            parameters: schema(
                ["part": "id of a CAD part", "material": "steel, stainless steel, aluminium, titanium, ABS, or the name of a material given by the four numbers"],
                required: ["part", "supports"],
                extra: [
                    "supports": ["type": "array", "description": "regions that hold the part still, like [{\"face\": \"left\"}]", "items": ["type": "object"]],
                    "loads": [
                        "type": "array",
                        "description": "what pushes: [{region: {face or axis}, force: [fx, fy, fz]} or {region, pressure} or {region, displacement: [dx, dy, dz] mm}], steady: true on one that stays while the others cycle",
                        "items": ["type": "object"],
                    ],
                    "youngsGPa": ["type": "number", "description": "Young's modulus in GPa, for a material of your own"],
                    "poisson": ["type": "number", "description": "Poisson's ratio, for a material of your own"],
                    "densityKgM3": ["type": "number", "description": "density in kg/m3, for a material of your own"],
                    "yieldMPa": ["type": "number", "description": "yield strength in MPa, for a material of your own"],
                    "gravity": [
                        "description": "true for the part's own weight, 9.81 m/s2 down its -z, or [gx, gy, gz] in m/s2 in its own frame",
                        "anyOf": [["type": "boolean"], ["type": "array", "items": ["type": "number"]]],
                    ],
                    "buckling": ["type": "boolean", "description": "true to find the factor of the loads at which the part buckles"],
                    "plastic": ["type": "boolean", "description": "true to let the material flow past its yield strength"],
                    "largeDeflection": [
                        "type": "boolean",
                        "description": "true to solve the part as it bends far, the loads keeping their direction (slower); for a part bent more than a twentieth of its length",
                    ],
                    "hardeningMPa": ["type": "number", "description": "with plastic: how much the stress rises per unit of plastic strain, MPa; 0 if left out"],
                    "cycle": [
                        "type": "object",
                        "description": "loads that come and go: {ratio: -1, cycles?: 1e6, finish?: machined, roughnessRz?, reliability?: 90, loading?: axial or bending, residualMPa?}",
                    ],
                    "meshSize": ["type": "number", "description": "element size in mm; leave out to let the engine choose"],
                    "screws": [
                        "type": "array", "description": "for an assembly: screws tightened before the loads, [{part, size, torqueNm or preloadKN, grade, method}]",
                        "items": ["type": "object"],
                    ],
                    "welded": [
                        "type": "array", "description": "for an assembly with cycle: welded joints, [{between: [part, part], category}]", "items": ["type": "object"],
                    ],
                    "contacts": [
                        "type": "array", "description": "for an assembly of parts that touch, not bonded: [{between: [part, part], friction?, gap?}], pressed by a load with displacement",
                        "items": ["type": "object"],
                    ],
                    "fineSize": ["type": "number", "description": "with contacts: element size in mm round each contact"],
                    "impact": [
                        "type": "object", "description": "with contacts: a body that strikes the parts, {mass in kg, speed in m/s}; the load with displacement is the way and the furthest the struck face may go",
                    ],
                    "environment": [
                        "type": "object", "description": "what the air and the years do: {class: C1, C2, C3, C4, C5 or CX, years, outdoors?, celsius?, zincUm?}",
                    ],
                ]))
    ) { box, arguments, _ in
        try await box.stress(arguments)
    }

    private func stress(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so no strength can be checked") }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind || target.kind == ShapeKinds.group.kind else {
            throw Failure("\(target.id.raw) is a \(target.kind); the strength of a CAD part or of an assembly of them can be checked")
        }
        guard case .object(var members) = arguments else { throw Failure("the arguments must be an object like {\"part\": …, \"material\": …, \"supports\": […], \"loads\": […]}") }
        members["part"] = nil
        let environment = try Self.environment(members.removeValue(forKey: "environment"))
        if target.kind == ShapeKinds.group.kind { return try await assemblyStress(target, members, cad: cad, environment: environment) }
        let buckling = members.removeValue(forKey: "buckling")
        guard buckling == nil || buckling == .bool(true) || buckling == .bool(false) else { throw Failure("buckling must be true or false") }
        // A call that names no material at all is about the one the part is made of.
        let ownNumbers = ["youngsGPa", "poisson", "densityKgM3", "yieldMPa"]
        var own: CADMaterial?
        if members["material"] == nil, !ownNumbers.contains(where: { members[$0] != nil }) { own = try material(of: target) }
        if let own { members["material"] = .string(own.name) }
        var object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let cycled = object.removeValue(forKey: "cycle")
        let study: CADStudy
        var cycle: CADCycle?
        do {
            study = try CADStudyReader.study(from: object, known: [own].compactMap { $0 } + cards)
            if let cycled { cycle = try CADStudyReader.cycle(from: cycled) } else { try CADStudyReader.steadyNeedsCycle(study.loads) }
        } catch {
            throw Failure(error.description)
        }
        try Self.zincNeedsSteel(environment, materials: [study.material], of: target.id.raw)
        report("Считаю прочность «\(target.name)»: сетка и расчёт, это до минуты")
        let found: CADStress
        var bowed: CADBuckling?
        var lasting: CADFatigue?
        do {
            // The cycle first: what it cannot count is refused before any solve.
            if let cycle { lasting = try await cad.fatigue(target.id, in: store.graph, registry: store.registry, study: study, cycle: cycle) }
            found = try await cad.stress(target.id, in: store.graph, registry: store.registry, study: study)
            if buckling == .bool(true) { bowed = try await cad.buckling(target.id, in: store.graph, registry: store.registry, study: study, count: 1) }
        } catch CADError.collapsed(let carried) {
            return [
                "verdict": .string(
                    String(format: "gives way: it carries about %.0f %% of these loads, and past that the material flows without end (plastic collapse)", carried * 100)),
                "carried": .number(Digits.significant(carried)), "material": ["name": .string(study.material.name)],
            ]
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        var answer = Self.stressAnswer(found, study: study)
        if study.hardening != nil {
            // Past the yield the stress stops near it, so a safety factor against it says nothing; how far the material flows does.
            answer["safetyFactor"] = nil
            answer["safetyFactorAwayFromSupports"] = nil
            let percent = String(format: "%.3g", found.maxPlasticStrain * 100)
            answer["verdict"] = .string(
                found.maxPlasticStrain > 0
                    ? "flows and carries the loads: plastic strain up to \(percent) % at \(Self.place(found.plasticStrainAt)), and that much stays once the loads are off"
                    : "holds without flowing: the stress stays below the yield strength everywhere")
            answer["plasticStrain"] = ["largestPercent": .number(Digits.significant(found.maxPlasticStrain * 100)), "atMm": Self.millimetres(found.plasticStrainAt)]
        }
        if let mode = bowed?.modes.first { answer["buckling"] = Self.bucklingAnswer(mode) }
        if let lasting, let cycle, let data = study.material.fatigue { answer["fatigue"] = Self.fatigueAnswer(lasting, cycle: cycle, data: data) }
        if let environment {
            // The margin the verdict trusts; a plastic study gives none.
            let factor = study.hardening == nil ? (found.verdict == .holds ? found.safetyFactor : found.safetyFactorAway) : nil
            let wall = try await thinnestWall(target.id, of: study.material, cad: cad)
            let celsius = environment.celsius ?? 20
            let life = CADLife.of(
                study.material, in: environment, celsius: celsius, wall: wall, safetyFactor: factor, stress: found.maxVonMisesAway, cycled: cycle != nil)
            var block = Self.lifeAnswer(life, material: study.material, environment: environment, stress: found.maxVonMisesAway)
            block["environment"] = .string(Self.environmentWords(environment, celsius: celsius))
            answer["life"] = .object(block)
        }
        return .object(answer)
    }

    /// A point of the part as the words of an answer give it, mm.
    static func place(_ point: SIMD3<Double>) -> String {
        "(" + [point.x, point.y, point.z].map { String(format: "%.3g", $0 * 1000) }.joined(separator: ", ") + ") mm"
    }

    /// When the part buckles, in words and numbers. The factor is of an ideal part: a real one, never quite straight, bows out sooner.
    static func bucklingAnswer(_ mode: CADBuckling.Mode) -> JSONValue {
        let factor = String(format: "%.3g", mode.factor)
        let verdict =
            mode.factor <= 0
            ? "does not buckle under these loads: they would have to be reversed"
            : mode.factor <= 1
                ? "buckles before these loads are reached, at \(factor) of them"
                : "buckles when the loads are \(factor) times larger, as an ideal straight part; a real one, never quite straight, bows out sooner"
        return [
            "verdict": .string(verdict), "factor": .number(Digits.significant(mode.factor)), "movesMostAtMm": millimetres(mode.movesMostAt),
            "direction": .array([mode.direction.x, mode.direction.y, mode.direction.z].map { .number(Digits.significant($0)) }),
        ]
    }

    /// An engine failure of a strength or heat study as the model reads it, with the place in its call that the failure names.
    static func describeStudy(_ error: Error, of place: String) -> String {
        guard case CADError.failed(let message) = error else { return describeCAD(error, of: place) }
        return CADStudyReader.placed(message)
    }

    /// What a study found, in millimetres, megapascals and kilograms, and in words: whether the part holds.
    static func stressAnswer(_ stress: CADStress, study: CADStudy) -> [String: JSONValue] {
        let yieldMPa = study.material.yieldStrength / 1e6
        var answer = strength(stress, yieldMPa: yieldMPa)
        answer["material"] = ["name": .string(study.material.name), "yieldMPa": .number(Digits.significant(yieldMPa))]
        answer["materialNotes"] = notes(of: [study.material])
        answer["massKg"] = .number(Digits.significant(stress.mass))
        answer["mesh"] = mesh(stress.meshSize, elements: stress.elements, seconds: stress.seconds)
        return answer
    }

    /// Whether a solved part holds, the stress at its peak and away from the supports, in megapascals, and how far it moves.
    static func strength(_ stress: CADStress, yieldMPa: Double) -> [String: JSONValue] {
        func megapascals(_ pascals: Double) -> JSONValue { .number(Digits.significant(pascals / 1e6)) }
        return [
            "verdict": .string(verdict(stress, yieldMPa: yieldMPa)),
            "safetyFactor": .number(Digits.significant(stress.safetyFactor)),
            "safetyFactorAwayFromSupports": .number(Digits.significant(stress.safetyFactorAway)),
            "peakStress": [
                "MPa": megapascals(stress.maxVonMises), "atMm": millimetres(stress.vonMisesAt),
                "mmFromNearestSupport": .number(Digits.significant(stress.vonMisesFromSupport * 1000)),
            ],
            "stressAwayFromSupports": ["MPa": megapascals(stress.maxVonMisesAway), "atMm": millimetres(stress.vonMisesAwayAt)],
            "movement": [
                "largestMm": .number(Digits.significant(stress.maxDisplacement * 1000)), "atMm": millimetres(stress.displacementAt),
                "directionMm": millimetres(stress.displacement),
            ],
        ]
    }

    /// A point of the part, metres, as the answer gives it: millimetres.
    static func millimetres(_ point: SIMD3<Double>) -> JSONValue { .array([point.x, point.y, point.z].map { .number(Digits.significant($0 * 1000)) }) }

    /// The mesh a study was solved on: its element size, mm, how many elements, and how long the solve took.
    static func mesh(_ size: Double, elements: Int, seconds: Double) -> JSONValue {
        ["elementMm": .number(Digits.significant(size)), "elements": .number(Double(elements)), "seconds": .number(Digits.significant(seconds))]
    }

    private static func verdict(_ stress: CADStress, yieldMPa: Double) -> String {
        func number(_ value: Double) -> String { String(format: "%.3g", value) }
        let limit = "the yield strength of \(number(yieldMPa)) MPa"
        switch stress.verdict {
        case .holds:
            return "holds: the largest stress, \(number(stress.maxVonMises / 1e6)) MPa, stays below \(limit); safety factor \(number(stress.safetyFactor))"
        case .yieldsOnlyAtASupport:
            return "yields only at a support: there the stress reaches \(number(stress.maxVonMises / 1e6)) MPa at \(place(stress.vonMisesAt)), "
                + "\(number(stress.vonMisesFromSupport * 1000)) mm from it, above \(limit), but a rigid support makes it grow as the mesh gets finer. "
                + "Away from supports the largest stress is \(number(stress.maxVonMisesAway / 1e6)) MPa, safety factor \(number(stress.safetyFactorAway)): "
                + "the part holds there. Check how the real joint spreads the load."
        case .yields:
            return "yields: the stress reaches \(number(stress.maxVonMisesAway / 1e6)) MPa at \(place(stress.vonMisesAwayAt)), above \(limit); "
                + "safety factor \(number(stress.safetyFactorAway)). The solver is linear, so past the yield the figure only says the part is overloaded"
        }
    }
}
