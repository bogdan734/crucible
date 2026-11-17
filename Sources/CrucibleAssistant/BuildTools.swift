import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that makes models from scratch: a whole tree of parts in one call.
extension ToolBox {
    static var buildTools: [Tool] { [buildTool] }

    /// Parts one call may make; more would flood the answer.
    static let maxBuiltParts = 100

    private static let buildTool = Tool(
        spec: ToolSpec(
            name: "build",
            description: "Make parts in one call, all or nothing, with one undo. parts is a list of {kind, id?, name?, values?, "
                + "formulas?, parameters?, profile?, children?}. id: a short slug other parts may name in formulas; name: what "
                + "the part is, in the user's words. values: parameter key → text with a unit ('70 cm') or a bare number in "
                + "the usual unit (metres, degrees). x, y, z put the part's centre in its parent: z is up and the floor is "
                + "z = 0, so a body that stands on the floor has z = half its height. children are shapes inside this one: "
                + "mode add joins them, mode cut makes a hole, mode intersect keeps the common part; they start at the "
                + "parent's centre. formulas: key → formula over other parameters ('sizeX * 0.4') or id.key of any part. "
                + "parameters: own numbers [{name, unit, value}] for formulas. profile: {points: [[x, y], …], unit?} or a "
                + "circle {shape: 'circle', diameter, at?} or a regular polygon {shape: 'polygon', sides, across, at?} for "
                + "extrude (outline), revolve (x radius, y height; a circle at x = the bend radius makes a pipe bend) and "
                + "loft (profileTop for the top). place: {on: 'floor'} "
                + "or {on: id} or {against: id, side: '+x'…, gap?, center?}, once everything is made it moves the part until "
                + "its true box touches that, so no arithmetic on z is needed (see edit). The answer lists the ids made, "
                + "where they stand and what is wrong; check it, then correct with edit.",
            parameters: schema(
                ["parent": "shape to build inside; the wind tunnel when not given"], required: ["parts"],
                extra: ["parts": ["type": "array", "description": "the parts to make", "items": ["type": "object"]]]))
    ) { box, arguments, turn in
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
            ?? ShapePlacement.tunnel(in: box.store.graph)
        guard case .array(let parts)? = arguments["parts"], !parts.isEmpty else {
            throw Failure("parts must be a list of {kind, …}; there is none")
        }
        var plan = BuildPlan(box: box)
        for (index, part) in parts.enumerated() { try plan.add(part, path: "parts[\(index)]", parent: parent) }
        try plan.finishFormulas()
        try await plan.finishPlacements()
        guard let first = plan.created.first else { throw Failure("parts must be a list of {kind, …}; there is none") }
        let note = "Собрано деталей: \(plan.created.count)"
        try box.apply(.batch(plan.commands), turn: turn, component: first.id, note: note)
        return await plan.answer()
    }
}

/// A build in progress: the model as it would stand after each command, so that a failure names the part that caused
/// it, and the commands that make it happen as one.
@MainActor
struct BuildPlan {
    typealias Failure = ToolBox.Failure

    let box: ToolBox
    var working: ModelGraph
    var commands: [Command] = []
    var created: [(id: ComponentID, path: String)] = []
    /// Formulas wait until every part exists, so that they may name parts that come later.
    var formulas: [(path: String, id: ComponentID, key: String, text: String)] = []
    /// Placements wait for the whole model, since they measure it.
    var placements: [(path: String, id: ComponentID, how: [String: JSONValue])] = []

    init(box: ToolBox) {
        self.box = box
        working = box.store.graph
    }

    mutating func add(_ part: JSONValue, path: String, parent: ComponentID?) throws {
        guard case .object(let given) = part else { throw Failure("\(path) must be an object like {\"kind\": \"box\", …}") }
        guard created.count < ToolBox.maxBuiltParts else {
            throw Failure("too many parts: build at most \(ToolBox.maxBuiltParts) in one call and the rest inside them with parent")
        }
        guard let kind = given["kind"]?.string, !kind.isEmpty else { throw Failure("\(path).kind is required") }
        guard let spec = box.store.registry.spec(kind) else {
            throw Failure("\(path).kind: no kind \(kind); shapes: \(ShapeKinds.all.map(\.kind).joined(separator: ", "))")
        }
        guard ShapeKinds.isShape(kind) else {
            throw Failure("\(path).kind: \(kind) is not a shape; build makes shapes: \(ShapeKinds.all.map(\.kind).joined(separator: ", "))")
        }

        let id = uniqueID(requested: given["id"]?.string, kind: kind)
        // A new shape starts where the window would put it: above the road at the top, at its parent's centre inside.
        guard case .add(let start) = ShapePlacement.addition(kind: kind, into: parent, graph: working).command else {
            preconditionFailure("a new shape is an addition")
        }
        let number = working.components.values.filter { $0.kind == kind }.count + 1
        var component = Component(
            id: id, kind: kind, name: "\(box.name(of: spec)) \(number)", parent: start.parent, values: start.values)
        let settings = try PartSettings(
            given, path: path, of: component, allowed: ["id", "kind", "children", "place"], hint: "; parts inside go in children", box: box)
        if let name = settings.name { component.name = name }
        component.values.merge(settings.values) { _, new in new }
        try run(.add(component), path: path)
        created.append((id, path))

        try attach(settings, to: id, given: given, path: path)
        if let list = given["children"] {
            guard case .array(let items) = list else { throw Failure("\(path).children must be a list of parts") }
            for (index, child) in items.enumerated() { try add(child, path: "\(path).children[\(index)]", parent: id) }
        }
    }

    /// What a part says beyond itself: own numbers, formulas that wait for every part, and where it goes.
    mutating func attach(_ settings: PartSettings, to id: ComponentID, given: [String: JSONValue], path: String) throws {
        for item in settings.parameters { try run(.addParameter(id, item.parameter), path: item.path) }
        for item in settings.formulas { formulas.append((item.path, id, item.key, item.text)) }
        if let how = given["place"] {
            guard case .object(let members) = how else { throw Failure("\(path).place must be an object like {\"on\": \"floor\"}") }
            placements.append(("\(path).place", id, members))
        }
    }

    mutating func finishFormulas() throws {
        for formula in formulas {
            guard let component = working.components[formula.id] else { continue }
            let parameter = try ToolBox.tagged(formula.path) { try box.parameter(formula.key, of: component) }
            try run(.setFormula(formula.id, parameter.key, Formula(formula.text)), path: formula.path)
        }
    }

    /// Puts each part that asked to where it asked, one after the other, on the model as it is by then.
    mutating func finishPlacements() async throws {
        guard !placements.isEmpty else { return }
        var edit = EditPlan(box: box, from: working)
        for placement in placements {
            var op = placement.how
            (op["op"], op["part"]) = ("place", .string(placement.id.raw))
            try await edit.run(.object(op), path: placement.path)
        }
        working = edit.working
        commands += edit.commands
    }

    /// Where the parts stand and what is wrong with the model, when it can be measured; `solids` is what FreeCAD says
    /// of the CAD parts made.
    func answer(solids: [ComponentID: CADResult] = [:]) async -> JSONValue {
        let standing = await Standing(box, after: "built")
        let paths = Dictionary(uniqueKeysWithValues: created.map { ($0.id, $0.path) })
        let (rows, leftOut) = standing.rows(created.map(\.id)) { id in
            var extra: [String: JSONValue] = ["path": .string(paths[id] ?? "")]
            if let solid = solids[id] { extra["solid"] = ToolBox.solidRow(solid, material: working.components[id].flatMap { try? box.material(of: $0, in: working) }) }
            return extra
        }
        var answer: [String: JSONValue] = ["built": .number(Double(created.count)), "parts": .array(rows)]
        if leftOut > 0 { answer["more"] = .string("\(leftOut) more parts were built and are not listed here; scene lists them all") }
        standing.add(to: &answer)
        return .object(answer)
    }

    // MARK: Steps

    /// Applies the command to the model in progress; a failure names the place in the call that caused it.
    mutating func run(_ command: Command, path: String) throws {
        working = try box.applying(command, to: working, path: path)
        commands.append(command)
    }

    /// The id asked for as a slug that works in a formula, made unique; `box1`, `box2`… when none is asked for.
    func uniqueID(requested: String?, kind: String) -> ComponentID {
        guard let requested, case let base = ModelGraph.slug(requested), !base.isEmpty else { return working.freshID(prefix: kind) }
        return working.uniqueID(base)
    }
}
