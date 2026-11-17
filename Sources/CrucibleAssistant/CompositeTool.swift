import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that works out a composite from its reinforcement and its matrix, and keeps it as a material card when asked.
extension ToolBox {
    static var materialTools: [Tool] { [compositeTool] }

    static let compositeTool = Tool(
        spec: ToolSpec(
            name: "composite",
            description: """
                A composite from what it is made of: reinforcement, a fibre or particles, in a matrix; share, the reinforcement's \
                share, 0 to 1, by volume or, with basis mass, by mass; voids, their share by volume. The answer: the density and the \
                shares, exactly; a unidirectional layer along its fibres by the rule of mixtures and across them and in shear by \
                Halpin and Tsai, the lower bound beside each; a quasi-isotropic laminate (0°, ±45°, 90°, or a mat of random long \
                fibres) in its plane; particles between Hashin and Shtrikman's bounds; expansion, conductivity and specific heat. \
                Strength is never worked out from the constituents (the stiffer one breaks first): with name and strengthMPa, the \
                design stress of the lay-up from a coupon or the supplier, a quasi-isotropic laminate or particles are kept as a \
                material card, and parts, ids of CAD parts, are made of it. A unidirectional layer is not isotropic and is not \
                kept, for the studies take one modulus. The constituents' numbers are typical ones, not a supplier's.
                """,
            parameters: schema(
                [
                    "basis": "volume (default) or mass", "layup": "unidirectional, quasiIsotropic (a fibre's default) or particles (theirs)",
                    "name": "a name: the composite is kept as a material card",
                ], required: ["reinforcement", "matrix", "share"],
                extra: [
                    "reinforcement": [
                        "type": "string", "description": "a fibre or particles",
                        "enum": .array((CADConstituents.fibres + CADConstituents.particles).map { .string($0.name) }),
                    ],
                    "matrix": ["type": "string", "description": "the matrix", "enum": .array(CADConstituents.matrices.map { .string($0.name) })],
                    "share": ["type": "number", "description": "the reinforcement's share, 0 to 1"],
                    "voids": ["type": "number", "description": "the voids' share by volume, 0 if left out"],
                    "strengthMPa": ["type": "number", "description": "the lay-up's design stress, MPa, to keep it as a card"],
                    "parts": ["type": "array", "description": "ids of CAD parts to make of the card", "items": ["type": "string"]],
                ]))
    ) { box, arguments, turn in
        try box.composite(arguments, turn: turn)
    }

    func composite(_ arguments: JSONValue, turn: UUID) throws -> JSONValue {
        let reinforcementName = try string(arguments, "reinforcement"), matrixName = try string(arguments, "matrix")
        let fibre = CADConstituents.named(reinforcementName, in: CADConstituents.fibres)
        guard let reinforcement = fibre ?? CADConstituents.named(reinforcementName, in: CADConstituents.particles) else {
            throw Failure("reinforcement \(reinforcementName) is none of \((CADConstituents.fibres + CADConstituents.particles).map(\.name).joined(separator: ", "))")
        }
        guard let matrix = CADConstituents.named(matrixName, in: CADConstituents.matrices) else {
            throw Failure("matrix \(matrixName) is none of \(CADConstituents.matrices.map(\.name).joined(separator: ", "))")
        }
        guard let given = arguments["share"]?.number, given > 0, given < 1 else { throw Failure("share must be above 0 and below 1") }
        let voids = arguments["voids"]?.number ?? 0
        let basis = arguments["basis"]?.string ?? "volume"
        guard basis == "volume" || basis == "mass" else { throw Failure("basis is volume or mass") }
        let share = basis == "mass" ? CADComposite.volumeShare(massShare: given, fibreDensity: reinforcement.density, matrixDensity: matrix.density, voids: voids) : given
        let layup: CADComposite.Layup
        if let named = arguments["layup"]?.string {
            guard let found = CADComposite.Layup(rawValue: named) else { throw Failure("layup is unidirectional, quasiIsotropic or particles") }
            layup = found
        } else {
            layup = fibre == nil ? .particles : .quasiIsotropic
        }
        guard (layup == .particles) == (fibre == nil) else {
            throw Failure(fibre == nil ? "\(reinforcement.name) are particles: their layup is particles" : "\(reinforcement.name) is a fibre: lay it up unidirectional or quasiIsotropic")
        }
        let made: CADComposite
        do { made = try CADComposite(fibre: reinforcement, matrix: matrix, share: share, voids: voids) } catch { throw Failure(error.description) }
        var answer = Self.compositeAnswer(made, laidUp: layup)
        guard let name = arguments["name"]?.string else { return .object(answer) }
        guard layup != .unidirectional else {
            throw Failure("a unidirectional layer is not isotropic and the studies take one modulus: keep a quasiIsotropic lay-up as the card")
        }
        guard let strength = arguments["strengthMPa"]?.number, strength > 0 else {
            throw Failure("to keep it as a card give strengthMPa, the design stress of this lay-up from a coupon or the supplier: it is never worked out")
        }
        // Every part is checked before anything is kept, so that a wrong id keeps nothing.
        var parts: [ComponentID] = []
        if case .array(let ids)? = arguments["parts"] {
            for item in ids {
                guard let raw = item.string, let part = store.graph.components[ComponentID(raw)], part.kind == CADPart.kind else {
                    throw Failure("parts are ids of CAD parts; \(item.string ?? "\(item)") is not one")
                }
                parts.append(part.id)
            }
        }
        let id = store.graph.freshID(prefix: "material")
        let values: [ParamKey: ParamValue] = [
            "reinforcement": .text(reinforcement.name), "matrix": .text(matrix.name), "share": .number(share), "voids": .number(voids),
            "yieldStrength": .number(strength * 1e6), "source": .text("its design stress as given; its stiffness from typical constituents"),
        ]
        try apply(.add(Component(id: id, kind: MaterialKinds.material.kind, name: name, values: values)), turn: turn, component: id)
        for part in parts { try apply(.set(part, "materialCard", .text(id.raw)), turn: turn, component: part, key: "materialCard") }
        answer["id"] = .string(id.raw)
        if !parts.isEmpty { answer["parts"] = .array(parts.map { .string($0.raw) }) }
        return .object(answer)
    }

    /// What a composite laid up so is, in the units the chat speaks.
    static func compositeAnswer(_ made: CADComposite, laidUp layup: CADComposite.Layup) -> [String: JSONValue] {
        func number(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        func gigapascals(_ value: Double) -> JSONValue { number(value / 1e9) }
        func micro(_ value: Double?) -> JSONValue? { value.map { number($0 * 1e6) } }
        var answer: [String: JSONValue] = [
            "densityKgM3": number(made.density), "volumeShare": number(made.share), "massShare": number(made.fibreMassShare),
            "constituents": .string("\(made.fibre.name): \(made.fibre.source); \(made.matrix.name): \(made.matrix.source)"),
        ]
        answer["specificHeatJkgK"] = made.specificHeat.map(number)
        switch layup {
        case .unidirectional, .quasiIsotropic:
            let layer = made.lamina
            var lamina: [String: JSONValue] = [
                "alongGPa": gigapascals(layer.youngsAlong), "acrossGPa": gigapascals(layer.youngsAcross), "acrossLowerGPa": gigapascals(layer.youngsAcrossLower),
                "shearGPa": gigapascals(layer.shear), "shearLowerGPa": gigapascals(layer.shearLower), "poisson": number(layer.poisson),
            ]
            lamina["expansionAlongUmMK"] = micro(layer.expansionAlong)
            lamina["expansionAcrossUmMK"] = micro(layer.expansionAcross)
            lamina["conductivityAlongWmK"] = layer.conductivityAlong.map(number)
            lamina["conductivityAcrossWmK"] = layer.conductivityAcross.map(number)
            answer["unidirectional"] = .object(lamina)
            let plate = made.quasiIsotropic
            var laminate: [String: JSONValue] = [
                "youngsGPa": gigapascals(plate.youngs), "poisson": number(plate.poisson), "shearGPa": gigapascals(plate.youngs / (2 * (1 + plate.poisson))),
            ]
            laminate["expansionUmMK"] = micro(plate.expansion)
            laminate["conductivityWmK"] = plate.conductivity.map(number)
            answer["quasiIsotropic"] = .object(laminate)
            answer["note"] = """
                across the fibres the truth lies between the lower bound and a little above Halpin and Tsai's estimate; through its \
                thickness a laminate is as weak and soft as its matrix, and nothing here sees delamination, short fibres, weave, \
                moisture, fatigue or creep of the matrix
                """
        case .particles:
            let solid = made.particulate
            var particles: [String: JSONValue] = ["youngsGPa": gigapascals(solid.youngs), "poisson": number(solid.poisson)]
            particles["youngsUpperGPa"] = solid.youngsUpper.map(gigapascals)
            particles["expansionUmMK"] = micro(solid.expansion)
            particles["conductivityWmK"] = solid.conductivity.map(number)
            answer["particles"] = .object(particles)
            answer["note"] = "stiff particles in a soft matrix sit at the lower of Hashin and Shtrikman's bounds, the one given; the upper is beside it"
        }
        return answer
    }
}
