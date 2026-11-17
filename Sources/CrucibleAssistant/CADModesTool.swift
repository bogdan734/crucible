import CrucibleCAD
import CrucibleCore
import Foundation
import simd

/// The tool that asks how a CAD part vibrates: its natural frequencies and how it moves in each.
extension ToolBox {
    static let cadModesTool = Tool(
        spec: ToolSpec(
            name: "cad_modes",
            description: """
                Find how a CAD part vibrates: its natural frequencies, lowest first, and how it moves in each. FreeCAD meshes the \
                exact solid with tetrahedra and CalculiX solves for the modes, in seconds. part: a CAD part. material: steel, \
                stainless steel, aluminium, titanium or ABS (left out, it is the material the part has, if it has one); for any \
                other give youngsGPa, poisson, densityKgM3 and yieldMPa with it. supports: the regions that hold the part still, \
                as in cad_stress ({face} or {axis}, with near or radius); leave them out for a free part, whose moving as a whole \
                (below 0.1 Hz) is not listed. count: how many modes, 1 to 30, 6 if left out. meshSize: the element size in mm.
                A part shaken or turning near one of its frequencies resonates: keep a motor's speed in revolutions a second, \
                and its multiples, away from them.
                Example, a bracket bolted down through its hole: {"part": "bracket", "material": "aluminium", "supports": \
                [{"axis": "z"}], "count": 4}.
                The answer: each mode's frequency in Hz, where the part moves most (mm, the part's own frame) and which way, a unit \
                vector; how far it moves means nothing, since what shakes the part sets it. The model is not changed.
                """,
            parameters: schema(
                ["part": "id of a CAD part", "material": "steel, stainless steel, aluminium, titanium, ABS, or the name of a material given by the four numbers"],
                required: ["part"],
                extra: [
                    "supports": ["type": "array", "description": "regions that hold the part still; leave out for a free part", "items": ["type": "object"]],
                    "count": ["type": "integer", "description": "how many modes, 1 to 30; 6 if left out"],
                    "youngsGPa": ["type": "number", "description": "Young's modulus in GPa, for a material of your own"],
                    "poisson": ["type": "number", "description": "Poisson's ratio, for a material of your own"],
                    "densityKgM3": ["type": "number", "description": "density in kg/m3, for a material of your own"],
                    "yieldMPa": ["type": "number", "description": "yield strength in MPa, for a material of your own"],
                    "meshSize": ["type": "number", "description": "element size in mm; leave out to let the engine choose"],
                ]))
    ) { box, arguments, _ in
        try await box.modes(arguments)
    }

    private func modes(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so no vibration can be worked out") }
        let target = try component(arguments, "part")
        guard target.kind == CADPart.kind else { throw Failure("\(target.id.raw) is a \(target.kind); the vibration of a CAD part can be worked out") }
        guard case .object(var members) = arguments else { throw Failure("the arguments must be an object like {\"part\": …, \"supports\": […]}") }
        members["part"] = nil
        // A call that names no material at all is about the one the part is made of.
        let ownNumbers = ["youngsGPa", "poisson", "densityKgM3", "yieldMPa"]
        var own: CADMaterial?
        if members["material"] == nil, !ownNumbers.contains(where: { members[$0] != nil }) { own = try material(of: target) }
        if let own { members["material"] = .string(own.name) }
        let object = try Self.foundation(.object(members)) as? [String: Any] ?? [:]
        let study: CADModeStudy
        do {
            study = try CADStudyReader.modeStudy(from: object, known: [own].compactMap { $0 } + cards)
        } catch {
            throw Failure(error.description)
        }
        report("Считаю колебания «\(target.name)»: сетка и расчёт, это до минуты")
        let found: CADModes
        do {
            found = try await cad.modes(target.id, in: store.graph, registry: store.registry, study: study)
        } catch {
            throw Failure(Self.describeStudy(error, of: target.id.raw))
        }
        var answer: [String: JSONValue] = [
            "modes": .array(
                found.modes.map { mode in
                    [
                        "hz": .number(Digits.significant(mode.hertz)), "movesMostAtMm": Self.millimetres(mode.movesMostAt),
                        "direction": .array([mode.direction.x, mode.direction.y, mode.direction.z].map { .number(Digits.significant($0)) }),
                    ]
                }),
            "material": ["name": .string(study.material.name)], "massKg": .number(Digits.significant(found.mass)),
            "mesh": Self.mesh(found.meshSize, elements: found.elements, seconds: found.seconds),
        ]
        answer["materialNotes"] = Self.notes(of: [study.material])
        if study.supports.isEmpty {
            answer["note"] = "nothing holds the part, so it also moves as a whole, at 0 Hz, six ways; those are not listed"
        }
        return .object(answer)
    }
}
