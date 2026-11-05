import CrucibleCore
import CrucibleGeometry
import Foundation

/// Tools that build parts from scratch: formulas, own parameters, sketches, meshes, the part library.
extension ToolBox {
    static var shapeTools: [Tool] {
        [setFormula, addParameter, moveComponent, editProfile, importMesh, savePart, insertPart]
    }

    private static let setFormula = Tool(
        spec: ToolSpec(
            name: "set_formula",
            description: "Make a number follow a formula of other parameters: names of the same component or its "
                + "ancestors ('chord * 0.12'), or id.key of any component. An empty formula keeps the current value.",
            parameters: schema(
                ["component": "component id", "key": "parameter key", "formula": "the formula, without '='"],
                required: ["component", "key", "formula"]))
    ) { box, arguments, turn in
        let component = try box.component(arguments)
        let parameter = try box.parameter(try box.string(arguments, "key"), of: component)
        let text = (arguments["formula"]?.string ?? "").trimmingCharacters(in: .whitespaces)
        let formula = text.isEmpty ? nil : Formula(text)
        try box.apply(.setFormula(component.id, parameter.key, formula), turn: turn, component: component.id, key: parameter.key)
        let value = box.store.graph.value(of: component.id, key: parameter.key, registry: box.store.registry)
        return ["value": .string(value.map { box.text($0, of: parameter) } ?? "")]
    }

    private static let addParameter = Tool(
        spec: ToolSpec(
            name: "add_parameter",
            description: "Give a component a number of its own that formulas can use: a name (letters, digits, _), "
                + "a unit such as m, mm, deg, kg or 1, and a starting value.",
            parameters: schema(
                ["component": "component id", "name": "parameter name", "unit": "unit symbol", "value": "starting value"],
                required: ["component", "name", "unit", "value"]))
    ) { box, arguments, turn in
        let component = try box.component(arguments)
        let parameter = try box.customParameter(
            name: try box.string(arguments, "name"), unit: try box.string(arguments, "unit"), value: try box.string(arguments, "value"))
        try box.apply(.addParameter(component.id, parameter), turn: turn, component: component.id, key: parameter.key)
        return ["key": .string(parameter.key.raw)]
    }

    /// A number of its own for a component: a name (letters, digits, _), a unit and a starting value as text.
    func customParameter(name: String, unit: String, value: String) throws -> CustomParameter {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let key = trimmed.replacingOccurrences(of: " ", with: "_")
        guard Formula.isName(key) else { throw Failure("a name is letters, digits and _, starting with a letter") }
        var parameter = CustomParameter(key: ParamKey(key), name: trimmed, unit: UnitSymbol(unit), value: 0)
        guard let spec = parameter.spec else { throw Failure("unknown unit \(unit)") }
        guard case .number(let number) = try self.value(value, for: spec) else { throw Failure("the value must be a number") }
        parameter.value = number
        return parameter
    }

    private static let moveComponent = Tool(
        spec: ToolSpec(
            name: "move_component",
            description: "Put a component under another parent, or at the top when no parent is given. "
                + "Its position is the parameters x, y and z, set with set_parameter.",
            parameters: schema(["component": "component id", "parent": "new parent id"], required: ["component"]))
    ) { box, arguments, turn in
        let component = try box.component(arguments)
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
        try box.apply(.move(component.id, parent: parent), turn: turn, component: component.id)
        return ["parent": parent.map { .string($0.raw) } ?? .null]
    }

    private static let editProfile = Tool(
        spec: ToolSpec(
            name: "edit_profile",
            description: "Draw the sketch of an extrusion, revolution or loft: a closed outline of [x, y] points in "
                + "order. For a revolution x is the radius and y the height.",
            parameters: schema(
                ["component": "component id", "key": "sketch key: profile (default) or profileTop", "unit": "unit of the points, default m"],
                required: ["component", "points"],
                extra: [
                    "points": ["type": "array", "items": ["type": "array", "items": ["type": "number"]]],
                    "smooth": ["type": "boolean", "description": "round the outline into a spline"],
                ]))
    ) { box, arguments, turn in
        let component = try box.component(arguments)
        let parameter = try box.parameter(arguments["key"]?.string ?? "profile", of: component)
        guard case .profile = parameter.domain else { throw Failure("\(parameter.key.raw) is not a sketch") }
        let points = try box.points(from: arguments)
        var commands: [Command] = [.set(component.id, parameter.key, .points(points))]
        if case .bool(let smooth)? = arguments["smooth"] { commands.append(.set(component.id, "smooth", .flag(smooth))) }
        try box.apply(.batch(commands), turn: turn, component: component.id, key: parameter.key)
        return ["points": .number(Double(points.count))]
    }

    /// The outline in `points` ([x, y] pairs in `unit`, metres when none) as metres, or the named shape the sketch asks for.
    func points(from sketch: JSONValue) throws -> [SIMD2<Double>] {
        let unit = UnitSymbol(sketch["unit"]?.string ?? "m")
        let metres: Double
        do {
            metres = try UnitParser.parse("1", expecting: .length, defaultUnit: unit).si
        } catch {
            throw Failure("\(unit.id) is not a unit of length")
        }
        if let shape = sketch["shape"] { return try namedShape(shape.string, in: sketch, unit: unit, metres: metres) }
        guard case .array(let rows)? = sketch["points"] else { throw Failure("points are required, or a shape: circle or polygon") }
        return try rows.map { row -> SIMD2<Double> in
            guard case .array(let pair) = row, pair.count == 2, let x = pair[0].number, let y = pair[1].number else {
                throw Failure("every point is [x, y]")
            }
            return SIMD2(x, y) * metres
        }
    }

    /// A circle or a regular polygon: sizes are text with a unit or a bare number in the sketch's unit, `at` is the middle.
    private func namedShape(_ name: String?, in sketch: JSONValue, unit: UnitSymbol, metres: Double) throws -> [SIMD2<Double>] {
        func length(_ key: String) throws -> Double? {
            guard let given = sketch[key] else { return nil }
            let text = try PartSettings.text(of: given)
            do {
                return try UnitParser.parse(text, expecting: .length, defaultUnit: unit).si
            } catch {
                throw Failure("\(key): \(text) is not a length; write a unit, like '5 mm'")
            }
        }
        func count(_ key: String) -> Int? { sketch[key]?.number.flatMap { Int(exactly: $0) } }
        var center = SIMD2<Double>(0, 0)
        if let at = sketch["at"] {
            guard case .array(let pair) = at, pair.count == 2, let x = pair[0].number, let y = pair[1].number else { throw Failure("at is [x, y]") }
            center = SIMD2(x, y) * metres
        }
        let rotation = (sketch["rotate"]?.number ?? 0) * Double.pi / 180
        switch name {
        case "circle":
            let radius = try length("radius")
            let diameter = try length("diameter")
            guard radius == nil || diameter == nil else { throw Failure("give only one of radius and diameter") }
            guard let size = radius ?? diameter.map({ $0 / 2 }), size > 0 else { throw Failure("a circle needs a diameter or a radius") }
            let segments = sketch["segments"] == nil ? 48 : count("segments")
            guard let segments, (8...Profile.capacity).contains(segments) else { throw Failure("segments are from 8 to \(Profile.capacity)") }
            return Profile.regularPolygon(center: center, sides: segments, circumradius: size, rotation: rotation)
        case "polygon":
            guard let sides = count("sides"), (3...Profile.capacity).contains(sides) else {
                throw Failure("a polygon needs sides, from 3 to \(Profile.capacity)")
            }
            let flats = try length("across")
            let corners = try length("corners")
            guard (flats == nil) != (corners == nil) else {
                throw Failure("a polygon needs across (flat to flat) or corners (through the corners), one of them")
            }
            let size = flats.map { $0 / 2 / cos(Double.pi / Double(sides)) } ?? (corners ?? 0) / 2
            guard size > 0 else { throw Failure("the size of a polygon must be above zero") }
            return Profile.regularPolygon(center: center, sides: sides, circumradius: size, rotation: rotation)
        default:
            throw Failure("shape must be circle or polygon, not \(name ?? "a non-text value")")
        }
    }

    private static let importMesh = Tool(
        spec: ToolSpec(
            name: "import_mesh",
            description: "Add a mesh from a file on this Mac (\(MeshImport.extensions.joined(separator: ", "))), "
                + "optionally under a parent; STL and OBJ are read in millimetres.",
            parameters: schema(["path": "absolute path of the file", "parent": "parent component id"], required: ["path"]))
    ) { box, arguments, turn in
        let url = URL(fileURLWithPath: try box.string(arguments, "path"))
        guard MeshImport.extensions.contains(url.pathExtension.lowercased()) else {
            throw Failure("not a mesh file; meshes: \(MeshImport.extensions.joined(separator: ", "))")
        }
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
        let hash: String
        do {
            hash = try MeshStore.shared.add(data: try Data(contentsOf: url), name: url.lastPathComponent)
        } catch {
            throw Failure("could not read \(url.lastPathComponent): \(error)")
        }
        let (command, id) = ShapePlacement.meshAddition(hash: hash, fileName: url.lastPathComponent, into: parent, graph: box.store.graph)
        try box.apply(command, turn: turn, component: id)
        var result: [String: JSONValue] = ["id": .string(id.raw)]
        if let report = MeshStore.shared.report(hash), !report.isClosed {
            result["warning"] = .string("the mesh is not closed: \(report.openEdges) open edges; inside and outside may be wrong")
        }
        return .object(result)
    }

    private static let savePart = Tool(
        spec: ToolSpec(
            name: "save_part",
            description: "Save a component and everything under it to the owner's part library under a name.",
            parameters: schema(
                ["component": "component id", "name": "name in the library", "source": "where its numbers come from"],
                required: ["component", "name"]))
    ) { box, arguments, _ in
        guard let library = box.library else { throw Failure("there is no part library here") }
        let component = try box.component(arguments)
        let name = try box.string(arguments, "name")
        do {
            let part = try PartFile(component.id, of: box.store.graph, name: name, source: arguments["source"]?.string, registry: box.store.registry)
            try library.save(part)
        } catch {
            throw Failure("could not save: \(error)")
        }
        return ["saved": .string(name)]
    }

    private static let insertPart = Tool(
        spec: ToolSpec(
            name: "insert_part",
            description: "Insert a part from the owner's library by name, optionally under a parent.",
            parameters: schema(["name": "part name", "parent": "parent component id"], required: ["name"]))
    ) { box, arguments, turn in
        guard let library = box.library else { throw Failure("there is no part library here") }
        let name = try box.string(arguments, "name")
        let parts: [PartFile]
        do { parts = try library.list() } catch { throw Failure("could not read the library: \(error)") }
        guard let part = parts.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw Failure("no part \(name); parts: \(parts.map(\.name).joined(separator: ", "))")
        }
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
        let (command, root) = PartLibrary.insertion(part, under: parent, into: box.store.graph)
        try box.apply(command, turn: turn, component: root)
        return ["root": .string(root.raw)]
    }
}
