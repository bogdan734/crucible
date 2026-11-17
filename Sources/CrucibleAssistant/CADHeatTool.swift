import CrucibleCAD
import CrucibleCore
import Foundation
import simd

/// The tool that asks how hot a CAD part gets in use and, where it is held, what stress its growth makes.
extension ToolBox {
    static let cadHeatTool = Tool(
        spec: ToolSpec(
            name: "cad_heat",
            description: """
                Work out how hot a CAD part gets in use and, where it is held, the stress its growth makes: FreeCAD meshes the \
                exact solid with tetrahedra and CalculiX solves the temperature once it has settled, with the displacement it \
                makes, in seconds to a minute. part: a CAD part. material: steel, stainless steel, aluminium, titanium or ABS \
                (left out, it is the material the part has, if it has one); for any other give youngsGPa, poisson, densityKgM3, \
                yieldMPa and conductivityWmK (W/(m K)) with it, and expansionUmMK (µm/(m K)) when it is held. Where the heat \
                comes from and where it goes: held, faces kept at a temperature, [{region, celsius}]; inflows, heat let in \
                through faces, [{region, watts}] (negative takes it out); power, watts made evenly inside the part (a coil, a \
                chip, losses); air, air or a liquid round faces, [{region?, coefficient, celsius}], coefficient the film \
                coefficient in W/(m2 K): about 2 to 25 for still air, 25 to 250 for blown air, 50 to 1000 for still water and \
                up to 20 000 for pumped water (Incropera, Fundamentals of Heat and Mass Transfer, table 1.1); air without a \
                region covers every face that held, inflows and the other air leave free. The heat needs a way out: held or \
                air. supports: regions that hold the part still; with them the answer gives the stress of the growth they \
                stop, the part being free of stress at 20 °C; gravity, as in cad_stress, adds the weight of a part that is \
                held. A region is as in cad_stress: {face} (top, bottom, left, right, \
                front, back or +x … -z, in the part's own frame) or {axis} (x, y or z: every face of a hole or shaft along it), \
                with near [x, y, z] in mm or radius in mm to pick one. probes: points [x, y, z] in mm, in the part's own frame, \
                whose temperature (and stress, when it is held) the answer gives, read at the node of the mesh nearest each. \
                meshSize: the element size in mm; leave it out and the engine chooses one. environment, as in cad_stress but \
                without celsius, asks what the air and the years do to it, judged at the hottest temperature it reaches; the \
                safety factor is not scaled for corrosion, since the stress of blocked growth does not rise as a wall thins.
                Example, an aluminium heat sink on a 30 W chip in still air at 25 °C: {"part": "sink", "material": \
                "aluminium", "inflows": [{"region": {"face": "bottom"}, "watts": 30}], "air": [{"coefficient": 10, \
                "celsius": 25}]}.
                The answer: the hottest and the coldest point, °C, and where (mm, the part's frame), and the probes; with \
                supports, the verdict \
                and the safety factors as cad_stress gives them, the stress at its peak and away from supports, and how far \
                the part moves. The yield strength is the one at room temperature, and a hot part is weaker. The model is not \
                changed.
                """,
            parameters: schema(
                ["part": "id of a CAD part", "material": "steel, stainless steel, aluminium, titanium, ABS, or the name of a material given by its numbers"],
                required: ["part"],
                extra: [
                    "held": ["type": "array", "description": "faces kept at a temperature: [{region: {face or axis}, celsius}]", "items": ["type": "object"]],
                    "inflows": ["type": "array", "description": "heat let in through faces: [{region, watts}]", "items": ["type": "object"]],
                    "air": [
                        "type": "array", "description": "air or a liquid round faces: [{region?, coefficient in W/(m2 K), celsius}]; without region, every free face",
                        "items": ["type": "object"],
                    ],
                    "power": ["type": "number", "description": "watts made evenly inside the part"],
                    "supports": ["type": "array", "description": "regions that hold the part still, for the stress of its growth", "items": ["type": "object"]],
                    "probes": ["type": "array", "description": "points [x, y, z] in mm whose temperature the answer gives", "items": ["type": "array"]],
                    "youngsGPa": ["type": "number", "description": "Young's modulus in GPa, for a material of your own"],
                    "poisson": ["type": "number", "description": "Poisson's ratio, for a material of your own"],
                    "densityKgM3": ["type": "number", "description": "density in kg/m3, for a material of your own"],
                    "yieldMPa": ["type": "number", "description": "yield strength in MPa, for a material of your own"],
                    "conductivityWmK": ["type": "number", "description": "thermal conductivity in W/(m K), for a material of your own"],
                    "expansionUmMK": ["type": "number", "description": "thermal expansion in µm/(m K), for a material of your own that is held"],
                    "gravity": [
                        "description": "true for the part's own weight, 9.81 m/s2 down its -z, or [gx, gy, gz] in m/s2 in its own frame",
                        "anyOf": [["type": "boolean"], ["type": "array", "items": ["type": "number"]]],
                    ],
                    "meshSize": ["type": "number", "description": "element size in mm; leave out to let the engine choose"],
                    "environment": [
                        "type": "object", "description": "what the air and the years do: {class: C1, C2, C3, C4, C5 or CX, years, outdoors?, zincUm?}",
                    ],
                ]))
    ) { box, arguments, _ in
        try await box.heat(arguments)
    }

    private func heat(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so no heat can be worked out") }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind else { throw Failure("\(target.id.raw) is a \(target.kind); the heat of a CAD part can be worked out") }
        guard case .object(var members) = arguments else { throw Failure("the arguments must be an object like {\"part\": …, \"held\": […], \"air\": […]}") }
        members["part"] = nil
        let environment = try Self.environment(members.removeValue(forKey: "environment"))
        if environment?.celsius != nil {
            throw Failure("environment.celsius is for cad_stress: cad_heat judges the part at the hottest temperature it finds")
        }
        // A call that names no material at all is about the one the part is made of.
        let ownNumbers = ["youngsGPa", "poisson", "densityKgM3", "yieldMPa", "conductivityWmK", "expansionUmMK"]
        var own: CADMaterial?
        if members["material"] == nil, !ownNumbers.contains(where: { members[$0] != nil }) { own = try material(of: target) }
        if let own { members["material"] = .string(own.name) }
        let object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let study: CADHeatStudy
        do {
            study = try CADStudyReader.heatStudy(from: object, known: [own].compactMap { $0 } + cards)
        } catch {
            throw Failure(error.description)
        }
        try Self.zincNeedsSteel(environment, materials: [study.material], of: target.id.raw)
        report("Считаю нагрев «\(target.name)»: сетка и расчёт, это до минуты")
        let found: CADHeat
        do {
            found = try await cad.heat(target.id, in: store.graph, registry: store.registry, study: study)
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        let answer = Self.heatAnswer(found, study: study)
        guard let environment, case .object(var object) = answer else { return answer }
        let celsius = found.hottest - CADHeatStudy.zeroCelsius
        let wall = try await thinnestWall(target.id, of: study.material, cad: cad)
        let stress = found.stress?.maxVonMisesAway
        let life = CADLife.of(study.material, in: environment, celsius: celsius, wall: wall, safetyFactor: nil, stress: stress, cycled: false)
        var block = Self.lifeAnswer(life, material: study.material, environment: environment, stress: stress)
        block["environment"] = .string(Self.environmentWords(environment, celsius: celsius))
        object["life"] = .object(block)
        return .object(object)
    }

    /// The verdict of a held part judged at each point by the yield its material keeps at that point's temperature, in place of the
    /// margins against the room-temperature yield.
    static func judgeHot(_ heat: CADHeat, by hot: CADHotStrength, into answer: inout [String: JSONValue]) {
        func number(_ value: Double) -> String { String(format: "%.3g", value) }
        answer["safetyFactor"] = nil
        answer["safetyFactorAwayFromSupports"] = nil
        answer["note"] = .string(
            "the yield at each point is the one its material keeps at that point's temperature (\(hot.source)); these are short-time values: "
                + "a part that stays hot also creeps, which they do not count")
        if heat.beyondHotTable, let last = hot.rows.last {
            answer["verdict"] = .string(
                "no verdict: it reaches \(number(heat.hottest - CADHeatStudy.zeroCelsius)) °C, past the \(number(last.celsius)) °C its strength table reaches")
            return
        }
        guard let least = heat.hotSafety else { return }
        let celsius = least.kelvin - CADHeatStudy.zeroCelsius
        answer["hotStrength"] = [
            "safetyFactor": .number(Digits.significant(least.factor)), "atMm": millimetres(least.at), "celsius": .number(Digits.significant(celsius)),
            "yieldPercent": .number(Digits.significant(least.share * 100)), "MPa": .number(Digits.significant(least.vonMises / 1e6)),
        ]
        let there = "at \(place(least.at)), at \(number(celsius)) °C, where the material keeps \(number(least.share * 100)) % of its yield"
        answer["verdict"] = .string(
            least.factor >= 1
                ? "holds at its own temperature: the least margin, \(number(least.factor)), is \(there)"
                : "yields where it is hot: \(number(least.vonMises / 1e6)) MPa \(there); margin \(number(least.factor))")
    }

    /// What a heat study found, in °C and millimetres; with supports, whether the part holds as a strength study says.
    static func heatAnswer(_ heat: CADHeat, study: CADHeatStudy) -> JSONValue {
        func celsius(_ kelvin: Double) -> Double { Digits.significant(kelvin - CADHeatStudy.zeroCelsius) }
        func place(_ kelvin: Double, _ point: SIMD3<Double>) -> JSONValue { ["celsius": .number(celsius(kelvin)), "atMm": millimetres(point)] }
        var material: [String: JSONValue] = ["name": .string(study.material.name)]
        material["conductivityWmK"] = study.material.conductivity.map { .number(Digits.significant($0)) }
        material["expansionUmMK"] = study.material.expansion.map { .number(Digits.significant($0 * 1e6)) }
        var answer: [String: JSONValue] = [
            "hottest": place(heat.hottest, heat.hottestAt), "coldest": place(heat.coldest, heat.coldestAt),
            "mesh": mesh(heat.meshSize, elements: heat.elements, seconds: heat.seconds),
        ]
        if !heat.probes.isEmpty {
            answer["probes"] = .array(
                heat.probes.map { probe in
                    var found: [String: JSONValue] = ["atMm": millimetres(probe.at), "celsius": .number(celsius(probe.kelvin))]
                    found["MPa"] = probe.vonMises.map { .number(Digits.significant($0 / 1e6)) }
                    return .object(found)
                })
        }
        if let stress = heat.stress {
            let yieldMPa = study.material.yieldStrength / 1e6
            answer.merge(strength(stress, yieldMPa: yieldMPa)) { own, _ in own }
            material["yieldMPa"] = .number(Digits.significant(yieldMPa))
            if let hot = study.material.hot {
                Self.judgeHot(heat, by: hot, into: &answer)
            } else {
                answer["note"] = .string(
                    "the yield strength is the one at room temperature; up to \(String(format: "%.3g", celsius(heat.hottest))) °C the material is weaker, "
                        + "so the safety factors are upper bounds: check its strength at that temperature")
            }
        } else {
            answer["stress"] = "none: nothing holds the part, so it grows freely; supports, the faces that hold it, give the stress of the growth they stop"
        }
        answer["material"] = .object(material)
        answer["materialNotes"] = Self.notes(of: [study.material])
        return .object(answer)
    }
}
