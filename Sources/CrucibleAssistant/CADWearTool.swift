import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that asks how far a joint of an assembly wears where its two parts slide on each other.
extension ToolBox {
    static let cadWearTool = Tool(
        spec: ToolSpec(
            name: "cad_wear",
            description: """
                Work out how far a joint of an assembly wears where its two parts slide on each other, back and forth or round: \
                Archard's law, V = K F s / H, with F the force pressing the joint shut, found as cad_stress finds the stress \
                of the assembly (supports, loads, gravity and screws as there), s the distance slid, H the hardness of the \
                softer part and K Rabinowicz's coefficient for the lubrication and for how the two metals pair. part: an \
                assembly of CAD parts. between: the two parts that slide on each other, which must touch. slidePerCycleMm: how \
                far the faces slide each cycle (a stroke, or an angle in radians times a radius). cycles: how many. \
                lubrication: dry, poor (a smear, starved of oil), good (oiled) or excellent (a full film of oil). pairing: \
                identical, compatible, partly or incompatible, for two metals the table does not pair (steel on steel is \
                identical, steel on aluminium or titanium compatible). allowableMm: the depth that may be worn, to be told in \
                how many cycles it is. Steel, stainless steel, aluminium and titanium have hardnesses; ABS and a material of \
                one's own none.
                Example, a steel slider pressed on an aluminium rail: {"part": "slide", "between": ["slider", "rail"], \
                "supports": [{"part": "rail", "face": "bottom"}], "loads": [{"region": {"part": "slider", "face": "top"}, \
                "force": [0, 0, -2000]}], "slidePerCycleMm": 40, "cycles": 1e6, "lubrication": "good", "allowableMm": 0.1}.
                The answer: how deep the softer part wears, spread evenly over the joint, and the volume, each from a third of K \
                at the least force to three times it at the most (a decade: K moves that much with load, speed and \
                cleanliness); the cycles in which the allowable depth is worn; the force, the face and the pressure, and the K, \
                pairing and hardness used. Abrasion by dirt, erosion, galling and fretting fatigue are not counted. The model \
                is not changed.
                """,
            parameters: schema(
                ["part": "id of an assembly of CAD parts", "material": "the material of the parts that have none"],
                required: ["part", "between", "supports", "slidePerCycleMm", "cycles", "lubrication"],
                extra: [
                    "between": ["type": "array", "description": "the two parts that slide on each other", "items": ["type": "string"]],
                    "slidePerCycleMm": ["type": "number", "description": "how far the faces slide each cycle, mm"],
                    "cycles": ["type": "number", "description": "how many cycles"],
                    "lubrication": [
                        "type": "string", "enum": .array(CADWearRules.Lubrication.allCases.map { .string($0.rawValue) }),
                        "description": "dry, poor (a smear), good (oiled) or excellent (a full film of oil)",
                    ],
                    "pairing": [
                        "type": "string", "enum": .array(CADWearRules.Pairing.allCases.map { .string($0.rawValue) }),
                        "description": "how the two metals pair, when the table does not know",
                    ],
                    "allowableMm": ["type": "number", "description": "the depth that may be worn, mm"],
                    "supports": ["type": "array", "description": "regions of parts that hold the assembly still, like [{\"part\": \"rail\", \"face\": \"bottom\"}]", "items": ["type": "object"]],
                    "loads": ["type": "array", "description": "what pushes: [{region: {part, face or axis}, force: [fx, fy, fz]} or {region, pressure}]", "items": ["type": "object"]],
                    "gravity": [
                        "description": "true for the parts' own weight, 9.81 m/s2 down the -z of the assembly, or [gx, gy, gz] in m/s2",
                        "anyOf": [["type": "boolean"], ["type": "array", "items": ["type": "number"]]],
                    ],
                    "screws": ["type": "array", "description": "screws tightened before the loads, as in cad_stress", "items": ["type": "object"]],
                    "meshSize": ["type": "number", "description": "element size in mm; leave out to let the engine choose"],
                ]))
    ) { box, arguments, _ in
        try await box.wear(arguments)
    }

    private func wear(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so no wear can be worked out") }
        let target = try component(arguments, "part")
        guard target.kind == ShapeKinds.group.kind else {
            throw Failure("\(target.id.raw) is a \(target.kind); wear is of a joint between two parts of an assembly")
        }
        guard case .object(var members) = arguments else { throw Failure("the arguments must be an object like {\"part\": …, \"between\": […], …}") }
        members["part"] = nil
        for word in ["welded", "cycle", "environment"] where members[word] != nil {
            throw Failure("\(word) is for cad_stress: cad_wear finds the force pressing the joint shut under loads that stay")
        }
        let assembly: CADAssembly
        do {
            assembly = try CADAssembly.read(target.id, in: store.graph, registry: store.registry)
        } catch {
            throw Failure(Self.describeCAD(error, of: target.id.raw))
        }
        let object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let names = assembly.parts.map(\.id.raw)
        let wear: CADWear
        var study: CADAssemblyStudy
        let own = try materials(of: assembly)
        do {
            wear = try CADStudyReader.wear(from: object)
            study = try CADStudyReader.assemblyStudy(
                from: object.filter { !CADStudyReader.wearMembers.contains($0.key) }, parts: names, own: own, known: cards)
        } catch {
            throw Failure(error.description)
        }
        if let problem = wear.problem(materials: study.materials, parts: names) { throw Failure(problem) }
        study.jointForces = true
        report("Считаю износ стыка \(wear.between.joined(separator: " — ")) в «\(target.name)»: сетка и расчёт, это до минуты")
        let found: CADAssemblyStress
        do {
            found = try await assembly.stress(builder: cad, study: study)
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        guard let joint = found.joints.first(where: { Set($0.between) == Set(wear.between) }) else {
            let touching = found.joints.map { $0.between.joined(separator: " and ") }
            throw Failure(
                "\(wear.between[0]) and \(wear.between[1]) do not touch, so they do not wear on each other; the parts that touch: "
                    + (touching.isEmpty ? "none" : touching.joined(separator: "; ")))
        }
        // With screws the force at their least and their largest preload; without, the one the loads press it with.
        let force: ClosedRange<Double>
        if let low = joint.clampLow, let high = joint.clampHigh {
            force = max(0, min(low, high))...max(0, max(low, high))
        } else if let normal = joint.normalForce {
            force = max(0, -normal)...max(0, -normal)
        } else {
            throw Failure("the engine measured no force across the joint of \(wear.between.joined(separator: " and "))")
        }
        guard let worn = wear.worn(force: force, area: joint.area, materials: study.materials) else {
            throw Failure("\(wear.between[0]) and \(wear.between[1]) are pulled apart: nothing presses the joint shut, so it does not wear by sliding")
        }
        return Self.wearAnswer(
            worn, wear: wear, material: study.materials[worn.softer]?.name ?? "", notes: Self.notes(of: wear.between.compactMap { study.materials[$0] }))
    }

    /// How far a joint wears, in micrometres, cubic millimetres and cycles, and in words; `material` is the softer part's,
    /// `notes` what the materials of the joint say of themselves.
    static func wearAnswer(_ worn: CADWorn, wear: CADWear, material: String, notes: JSONValue?) -> JSONValue {
        func number(_ value: Double) -> String { String(format: "%.3g", value) }
        func range(_ range: ClosedRange<Double>, _ scale: Double) -> JSONValue {
            .array([range.lowerBound, range.upperBound].map { $0.isFinite ? .number(Digits.significant($0 * scale)) : .null })
        }
        // A millimetre and more is said in millimetres.
        let (scale, unit) = worn.depth.upperBound >= 1e-3 ? (1e3, "mm") : (1e6, "µm")
        var verdict =
            "\(worn.softer), of \(material), the softer, wears \(number(worn.depth.lowerBound * scale)) to \(number(worn.depth.upperBound * scale)) \(unit) deep "
            + "in the \(number(wear.cycles)) cycles"
        if let allowable = wear.allowable, let lasting = worn.cyclesToAllowable {
            let within =
                lasting.upperBound.isFinite
                ? "\(number(lasting.lowerBound)) to \(number(lasting.upperBound)) cycles" : "\(number(lasting.lowerBound)) cycles or more"
            let allowed = "the \(number(allowable * 1000)) mm allowed"
            verdict +=
                lasting.lowerBound >= wear.cycles
                ? "; it lasts them: \(allowed) is worn in \(within)"
                : lasting.upperBound < wear.cycles
                    ? "; it wears past \(allowed) before them, in \(within)" : "; it may wear past \(allowed) before them: that takes \(within)"
        }
        var answer: [String: JSONValue] = [
            "verdict": .string(verdict), "depthUm": range(worn.depth, 1e6), "wornMm3": range(worn.volume, 1e9),
            "joint": [
                "between": .array(wear.between.map { .string($0) }), "areaMm2": .number(Digits.significant(worn.area * 1e6)),
                "forceN": range(worn.force, 1), "pressureMPa": range(worn.force, 1 / worn.area / 1e6),
            ],
            "coefficient": [
                "K": .number(Digits.significant(worn.coefficient)), "lubrication": .string(wear.lubrication.rawValue),
                "pairing": .string(worn.pairing.rawValue),
            ],
            "softer": [
                "part": .string(worn.softer), "material": .string(material), "brinell": .number(Digits.significant(worn.brinell)),
                "hardnessMPa": .number(Digits.significant(worn.hardness / 1e6)),
            ],
            "slidM": .number(Digits.significant(wear.slide * wear.cycles)),
            "note": .string(
                "Archard: V = K F s / H, spread evenly over the joint's face; K by Rabinowicz (Wear Control Handbook, 1980) for the lubrication and "
                    + "the pairing, from memory and not checked, taken from a third to three times, as a published K moves that much with load, speed "
                    + "and cleanliness; the force is the one the bonded joint carries, from the stress across it (with screws, at their least and "
                    + "largest preload); abrasion by dirt, erosion, galling and fretting fatigue are not counted"),
        ]
        answer["cyclesToAllowable"] = worn.cyclesToAllowable.map { range($0, 1) }
        answer["materialNotes"] = notes
        return .object(answer)
    }
}
