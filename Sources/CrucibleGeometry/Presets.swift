import CrucibleCore
import Foundation

/// A ready shape to start from: one command that inserts it, with where its numbers come from.
public struct ShapePreset: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let source: String
    /// The command inserting the preset under `parent`, and the id of its first node.
    public let make: @Sendable (_ parent: ComponentID?, _ graph: ModelGraph) -> (command: Command, root: ComponentID)
}

public enum ShapePresets {
    public static let all: [ShapePreset] = [
        ahmed(25), ahmed(35),
        wing("naca0012", "Крыло NACA 0012", [:]),
        wing("naca2412", "Крыло NACA 2412, сужение и крутка", [
            "camber": .number(0.02), "camberPosition": .number(0.4), "taper": .number(0.6), "sweep": .number(5 * .pi / 180),
            "twist": .number(-2 * .pi / 180), "dihedral": .number(3 * .pi / 180),
        ]),
        wing("naca23012", "Крыло NACA 23012", ["series": .choice("five"), "meanLine": .choice("230")]),
        car("hatch", "Хэтчбек", ["rearWindowAngle": .number(60 * .pi / 180), "tailHeight": .number(1.12)]),
        car("fastback", "Фастбэк", ["rearWindowAngle": .number(20 * .pi / 180), "tailHeight": .number(0.98)]),
        car("sedan", "Седан", [
            "rearWindowAngle": .number(28 * .pi / 180), "tailHeight": .number(1.02), "deckLength": .number(0.45), "length": .number(4.6),
        ]),
    ]

    private static func ahmed(_ degrees: Int) -> ShapePreset {
        ShapePreset(
            id: "ahmed\(degrees)", title: "Тело Ахмеда \(degrees)°",
            source: "Ahmed, Ramm, Faltin 1984 (SAE 840300); размеры по COMSOL и ERCOFTAC AC1-05, Validation/refs/ahmed1984.json"
        ) { parent, graph in
            let id = fresh(["ahmed_body"], in: graph)[0]
            let body = Component(
                id: id, kind: "ahmed_body", name: "Тело Ахмеда \(degrees)°", parent: parent,
                values: ["slantAngle": .number(Double(degrees) * .pi / 180), "z": .number(0.05)])
            return (.add(body), id)
        }
    }

    private static func wing(_ id: String, _ title: String, _ values: [ParamKey: ParamValue]) -> ShapePreset {
        ShapePreset(id: id, title: title, source: "Профили NACA: Abbott, von Doenhoff, Theory of Wing Sections, 1959") { parent, graph in
            let node = fresh(["naca_wing"], in: graph)[0]
            let wing = Component(
                id: node, kind: "naca_wing", name: title, parent: parent, values: values.merging(["z": .number(1)]) { a, _ in a })
            return (.add(wing), node)
        }
    }

    /// A body and four wheels whose places follow the body's numbers by formulas.
    private static func car(_ style: String, _ title: String, _ values: [ParamKey: ParamValue]) -> ShapePreset {
        ShapePreset(
            id: style, title: title,
            source: "Параметрический кузов Crucible: пропорции, обычные для класса, не конкретная модель"
        ) { parent, graph in
            let ids = fresh(["car_body", "wheel", "wheel", "wheel", "wheel"], in: graph)
            let body = ids[0].raw
            var commands: [Command] = [
                .add(Component(
                    id: ids[0], kind: "car_body", name: title, parent: parent,
                    values: values.merging(["style": .choice(style), "round": .number(0.04)]) { a, _ in a }))
            ]
            let places = [("передне", "frontOverhang", 1.0), ("передне", "frontOverhang", -1.0), ("задне", "frontOverhang + \(body).wheelbase", 1.0), ("задне", "frontOverhang + \(body).wheelbase", -1.0)]
            for (k, place) in places.enumerated() {
                let wheel = ids[k + 1]
                let side = place.2 > 0 ? "левое" : "правое"
                commands += [
                    .add(Component(id: wheel, kind: "wheel", name: "Колесо \(place.0)е \(side)", parent: parent)),
                    .setFormula(wheel, "x", Formula("\(body).x + \(body).\(place.1)")),
                    .setFormula(wheel, "y", Formula("\(body).y \(place.2 > 0 ? "+" : "-") (\(body).width / 2 - 0.15 m)")),
                    .setFormula(wheel, "z", Formula("\(body).z + \(body).wheelRadius")),
                    .setFormula(wheel, "radius", Formula("\(body).wheelRadius")),
                ]
            }
            return (.batch(commands), ids[0])
        }
    }

    /// Unused ids for the given prefixes, distinct from each other.
    static func fresh(_ prefixes: [String], in graph: ModelGraph) -> [ComponentID] {
        var taken = Set(graph.components.keys)
        return prefixes.map { prefix in
            var number = 1
            while taken.contains(ComponentID("\(prefix)\(number)")) { number += 1 }
            let id = ComponentID("\(prefix)\(number)")
            taken.insert(id)
            return id
        }
    }
}
