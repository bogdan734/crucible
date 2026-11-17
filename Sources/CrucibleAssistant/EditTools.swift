import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// The tool that changes a model that exists: many edits in one call, run in order, all or nothing, with one undo.
extension ToolBox {
    static var editTools: [Tool] { [editTool] }

    /// Operations one call may carry; more would flood the answer.
    static let maxEditOps = 60

    private static let editTool = Tool(
        spec: ToolSpec(
            name: "edit",
            description: "Change the model in one call, all or nothing, with one undo. ops is a list run in order, each "
                + "{op, part, …}. set: values {key: text with a unit or a bare number in the usual unit}, formulas {key: "
                + "formula; '' frees the number}, parameters [{name, unit, value}], name, and the sketches profile / profileTop. "
                + "remove: the part and everything inside it. duplicate: a copy with all its parts; id?, name?, into? (another "
                + "parent), values? and formulas? for the copy itself, e.g. its x, y or z. move: into the shape named by into, "
                + "or to the top; x, y and z are then read in the new parent. place: move the part by its x, y and z until its "
                + "true box touches something: on 'floor' (lowest point to z = 0), on a part (rests on its top), or against a part "
                + "with side +x, -x, +y, -y, +z or -z (also above, below, upstream, downstream); gap? (a length), center: true "
                + "centres it over the other two axes. z is up and the floor is z = 0. The answer says what each op did, where "
                + "the parts stand now and what is wrong with the model.",
            parameters: schema(
                [:], required: ["ops"],
                extra: ["ops": ["type": "array", "description": "the operations, run in order", "items": ["type": "object"]]]))
    ) { box, arguments, turn in
        guard case .array(let ops)? = arguments["ops"], !ops.isEmpty else {
            throw Failure("ops must be a list of {op, part, …}; there is none")
        }
        guard ops.count <= maxEditOps else { throw Failure("too many ops: at most \(maxEditOps) in one call, and then the rest") }
        var plan = EditPlan(box: box)
        for (index, op) in ops.enumerated() { try await plan.run(op, path: "ops[\(index)]") }
        try await plan.keepAssembled()
        if let first = plan.first, !plan.commands.isEmpty {
            try box.apply(.batch(plan.commands), turn: turn, component: first, note: "Правок: \(plan.steps.count)")
        }
        return await plan.answer()
    }
}

/// An edit in progress: the model as it would stand after each op, so that a failure names the op that caused it and
/// a `place` measures what the earlier ops made, and the commands that make it happen as one.
@MainActor
struct EditPlan {
    typealias Failure = ToolBox.Failure

    let box: ToolBox
    var working: ModelGraph
    var commands: [Command] = []
    /// What each op did, as the answer tells it.
    var steps: [JSONValue] = []
    /// The part the first op was about; the chip names it.
    var first: ComponentID?
    /// Parts the answer lists, in the order the ops reached them.
    private(set) var touched: [ComponentID] = []
    /// What the solver did to each assembly the ops reached: the parts it moved, what overlaps, what no mate reaches.
    var assemblies: [JSONValue] = []

    /// An edit that starts from `graph`, the model as it stands when none is given.
    init(box: ToolBox, from graph: ModelGraph? = nil) {
        self.box = box
        working = graph ?? box.store.graph
    }

    private static let aliases = ["delete": "remove", "copy": "duplicate", "clone": "duplicate", "change": "set", "update": "set", "edit": "set"]
    private static let basicVerbs = ["set", "remove", "duplicate", "move", "place"]
    /// The verbs this edit reads: the steps of a CAD part only where there is FreeCAD to rebuild it.
    private var verbs: [String] { Self.basicVerbs + (box.cad == nil ? [] : Self.featureVerbs + Self.mateVerbs) }
    private static let floorWords: Set<String> = ["floor", "ground", "road"]
    private static let idHint = "; the id of a part cannot be changed"
    /// Which face of the other part a part goes to: the axis, and whether it stands on the high side.
    private static let sides: [String: (axis: Int, high: Bool)] = [
        "+x": (0, true), "-x": (0, false), "+y": (1, true), "-y": (1, false), "+z": (2, true), "-z": (2, false),
        "downstream": (0, true), "upstream": (0, false), "above": (2, true), "top": (2, true), "up": (2, true),
        "below": (2, false), "bottom": (2, false), "down": (2, false),
    ]
    /// A move smaller than this is no move: the measurement is no better.
    private static let negligible = 1e-9

    mutating func run(_ op: JSONValue, path: String) async throws {
        guard case .object(let given) = op else { throw Failure("\(path) must be an object like {\"op\": \"set\", \"part\": \"body\", …}") }
        guard let word = given["op"]?.string else { throw Failure("\(path).op is required: one of \(verbs.joined(separator: ", "))") }
        switch Self.aliases[word] ?? word {
        case "set": try set(given, path: path)
        case "remove": try remove(given, path: path)
        case "duplicate": try duplicate(given, path: path)
        case "move": try move(given, path: path)
        case "place": try await place(given, path: path)
        case _ where verbs.contains(word):
            if Self.mateVerbs.contains(word) { try mate(word, given, path: path) } else { try feature(word, given, path: path) }
        default: throw Failure("\(path).op: no op \(word); the ops are \(verbs.joined(separator: ", "))")
        }
    }

    /// Where the parts stand now and what is wrong with the model, when it can be measured; `solids` is what FreeCAD
    /// says of the CAD parts.
    func answer(solids: [ComponentID: CADResult] = [:]) async -> JSONValue {
        let standing = await Standing(box, after: "edited")
        let (rows, leftOut) = standing.rows(touched) { id in
            solids[id].map { ["solid": ToolBox.solidRow($0, material: working.components[id].flatMap { try? box.material(of: $0, in: working) })] } ?? [:]
        }
        var answer: [String: JSONValue] = ["edited": .number(Double(steps.count)), "ops": .array(steps), "parts": .array(rows)]
        if leftOut > 0 { answer["more"] = .string("\(leftOut) more parts were changed and are not listed here; scene lists them all") }
        if !assemblies.isEmpty { answer["assemblies"] = .array(assemblies) }
        standing.add(to: &answer)
        return .object(answer)
    }

    // MARK: Ops

    private mutating func set(_ given: [String: JSONValue], path: String) throws {
        let target = try component(given, path: path)
        let settings = try PartSettings(given, path: path, of: target, allowed: ["op", "part"], hint: Self.idHint, box: box)
        guard !settings.isEmpty else { throw Failure("\(path) changes nothing: give values, formulas, parameters, name or a sketch") }
        try write(settings, to: target.id, path: path)
        steps.append(["op": "set", "part": .string(target.id.raw), "changed": .array(settings.changed.map { .string($0) })])
        touch(target.id)
    }

    private mutating func remove(_ given: [String: JSONValue], path: String) throws {
        let target = try shape(given, path: path)
        try reject(given, allowed: ["op", "part"], path: path, of: target)
        let doomed = working.subtree(of: target.id)
        try run(.remove(target.id), path: path)
        steps.append(["op": "remove", "part": .string(target.id.raw), "removed": .array(doomed.map { .string($0.raw) })])
        first = first ?? target.id
        touched.removeAll { doomed.contains($0) }
        touchAssembly(target.parent)
    }

    /// An assembly that loses a part is solved again without it, so it counts as reached.
    private mutating func touchAssembly(_ id: ComponentID?) {
        if let id, let node = working.components[id], CADAssembly.isAssembly(node) { touch(id) }
    }

    private mutating func duplicate(_ given: [String: JSONValue], path: String) throws {
        let source = try shape(given, path: path)
        var settings = try PartSettings(given, path: path, of: source, allowed: ["op", "part", "id", "into"], hint: Self.idHint, box: box)
        let parent = given["into"] == nil ? source.parent : try component(given, "into", path: path).id
        let tree = working.subtree(of: source.id).compactMap { working.components[$0] }

        // The copy's root takes the id asked for, else the next number; the parts inside take the root's id as a prefix.
        let requested = given["id"]?.string.map(ModelGraph.slug) ?? ""
        let root = requested.isEmpty ? numbered(source.id) : working.uniqueID(requested)
        var renamed = [source.id: root]
        for part in tree.dropFirst() {
            let own = part.id.raw.hasPrefix(source.id.raw + "_") ? String(part.id.raw.dropFirst(source.id.raw.count)) : "_" + part.id.raw
            renamed[part.id] = working.uniqueID(root.raw + own, avoiding: Set(renamed.values))
        }
        var copies = Component.copies(of: tree, as: renamed, under: parent)
        copies[0].name = settings.name ?? numberedName(of: source.name)
        // One command, so that a formula between the copies is checked when they are all there.
        try run(.batch(copies.map { .add($0) }), path: path)
        settings.name = nil
        try write(settings, to: root, path: path)
        steps.append(["op": "duplicate", "part": .string(source.id.raw), "made": .array(copies.map { .string($0.id.raw) })])
        touch(root)
    }

    private mutating func move(_ given: [String: JSONValue], path: String) throws {
        let target = try shape(given, path: path)
        try reject(given, allowed: ["op", "part", "into"], path: path, of: target)
        let parent = given["into"] == nil ? ShapePlacement.tunnel(in: working) : try component(given, "into", path: path).id
        try run(.move(target.id, parent: parent), path: path)
        steps.append(["op": "move", "part": .string(target.id.raw), "into": parent.map { .string($0.raw) } ?? .null])
        touch(target.id)
        touchAssembly(target.parent)
    }

    private mutating func place(_ given: [String: JSONValue], path: String) async throws {
        let target = try shape(given, path: path)
        try reject(given, allowed: ["op", "part", "on", "against", "side", "gap", "center"], path: path, of: target)

        // What the part goes to: the floor, or a face of another part.
        let reference: Component?
        let side: (axis: Int, high: Bool)
        let how: String
        switch (given["on"], given["against"]) {
        case (.some, .some):
            throw Failure("\(path): give on or against, not both")
        case (nil, nil):
            throw Failure("\(path): say what the part goes to: on ('floor' or a part to rest on) or against (a part, with a side)")
        case (.some(let on), nil):
            guard let word = on.string else { throw Failure("\(path).on must be 'floor' or the id of a part") }
            guard given["side"] == nil else { throw Failure("\(path).side: on always rests on the top; use against to choose a side") }
            (side, how) = ((2, true), "on")
            reference = Self.floorWords.contains(word.lowercased()) ? nil : try shape(given, "on", path: path)
        case (nil, .some):
            (reference, how) = (try shape(given, "against", path: path), "against")
            guard let word = given["side"]?.string else { throw Failure("\(path).side is required with against: +x, -x, +y, -y, +z or -z") }
            guard let found = Self.sides[word.lowercased().filter { !$0.isWhitespace }] else {
                throw Failure("\(path).side: \(word) is no side; use +x, -x, +y, -y, +z, -z or above, below, upstream, downstream")
            }
            side = found
        }
        var centre = false
        if let given = given["center"] {
            guard case .bool(let on) = given else { throw Failure("\(path).center must be true or false") }
            guard reference != nil || !on else { throw Failure("\(path).center: there is nothing to centre over on the floor; rest the part on another part") }
            centre = on
        }
        let gap = try given["gap"].map { try length($0, path: "\(path).gap") } ?? 0
        if let reference { try checkRelation(of: reference, to: target, how: how, path: path) }

        let extents: [ComponentID: PartExtent]
        do {
            extents = try await box.measured(working)
        } catch let failure as Failure {
            throw Failure("\(path): \(failure.message)")
        }
        guard let mine = extents[target.id]?.bounds, !mine.isEmpty else {
            throw Failure("\(path).part: \(target.id.raw) has nothing left to place: it is cut away completely, of zero size, or a mesh that is not loaded")
        }
        var theirs: AABB?
        if let reference {
            guard let found = extents[reference.id]?.bounds, !found.isEmpty else {
                throw Failure("\(path).\(how): nothing is left of \(reference.id.raw) to go \(how == "on" ? "on" : "against")")
            }
            theirs = found
        }

        // The move in the world: the nearest face of the part to the face it goes to, then the other axes when centring.
        var delta = SIMD3<Double>.zero
        let face = theirs.map { side.high ? $0.max[side.axis] : $0.min[side.axis] } ?? 0
        delta[side.axis] = side.high ? face + gap - mine.min[side.axis] : face - gap - mine.max[side.axis]
        if centre, let theirs {
            for axis in 0..<3 where axis != side.axis { delta[axis] = theirs.center[axis] - mine.center[axis] }
        }
        try shift(target.id, by: delta, path: path)
        steps.append(["op": "place", "part": .string(target.id.raw), "moved": .array([delta.x, delta.y, delta.z].map { .number(Digits.metres($0)) })])
        touch(target.id)
    }

    /// Moves a part by `delta` in the world, which is a move of its x, y and z in the frame of its parent.
    private mutating func shift(_ id: ComponentID, by delta: SIMD3<Double>, path: String) throws {
        let frame = ShapeFrame.parent(of: id, in: working, registry: box.store.registry)
        let local = frame.rotation.transpose * delta / frame.scale
        for (index, key) in ["x", "y", "z"].map({ ParamKey($0) }).enumerated() where abs(local[index]) > Self.negligible {
            if let formula = working.components[id]?.formulas[key] {
                throw Failure(
                    "\(path): \(key.raw) of \(id.raw) is a formula (\(formula.text)), and place moves a part by changing its x, y and z; "
                        + "free it first with {\"op\": \"set\", \"part\": \"\(id.raw)\", \"formulas\": {\"\(key.raw)\": \"\"}}")
            }
            guard case .number(let current)? = working.value(of: id, key: key, registry: box.store.registry) else { continue }
            try run(.set(id, key, .number(current + local[index])), path: path)
        }
    }

    // MARK: Reading the call

    /// A part that moves with the one being placed, or that holds it, has no face to go to.
    private func checkRelation(of reference: Component, to target: Component, how: String, path: String) throws {
        if working.subtree(of: target.id).contains(reference.id) {
            let relation = reference.id == target.id ? "the part itself" : "inside \(target.id.raw), and moves with it"
            throw Failure("\(path).\(how): \(reference.id.raw) is \(relation); name another part")
        }
        var current = target.parent
        while let ancestor = current {
            if ancestor == reference.id {
                throw Failure("\(path).\(how): \(reference.id.raw) holds \(target.id.raw), so its box includes the part; name a part outside it")
            }
            current = working.components[ancestor]?.parent
        }
    }

    /// The component the op names in `key`: by id, else by its exact name when that is unique.
    func component(_ given: [String: JSONValue], _ key: String = "part", path: String) throws -> Component {
        guard let text = given[key]?.string, !text.isEmpty else { throw Failure("\(path).\(key) is required: the id of a part") }
        if let found = working.components[ComponentID(text)] { return found }
        let named = working.components.values.filter { $0.name.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if named.count == 1 { return named[0] }
        let ids = working.components.keys.sorted().map(\.raw).joined(separator: ", ")
        throw Failure("\(path).\(key): no component \(text); there are: \(ids)")
    }

    private func shape(_ given: [String: JSONValue], _ key: String = "part", path: String) throws -> Component {
        let found = try component(given, key, path: path)
        guard ShapeKinds.isShape(found.kind) else {
            throw Failure("\(path).\(key): \(found.id.raw) is a \(found.kind), not a shape; remove, duplicate, move and place work on shapes")
        }
        return found
    }

    /// Refuses any member of the op that the op does not read.
    private func reject(_ given: [String: JSONValue], allowed: Set<String>, path: String, of target: Component) throws {
        for member in given.keys.sorted() where !allowed.contains(member) {
            if box.store.graph.parameter(named: member, of: target, registry: box.store.registry) != nil {
                throw Failure("\(path).\(member) is a parameter: change it with {\"op\": \"set\", \"part\": \"\(target.id.raw)\", \"values\": {\"\(member)\": …}}")
            }
            throw Failure("\(path).\(member) is no member of this op; it reads \(allowed.sorted().joined(separator: ", "))")
        }
    }

    private func length(_ value: JSONValue, path: String) throws -> Double {
        let text = try ToolBox.tagged(path) { try PartSettings.text(of: value) }
        do {
            return try UnitParser.parse(text, expecting: .length, defaultUnit: "m").si
        } catch {
            throw Failure("\(path): \(text) is not a length; write a unit, like '5 mm', or a number of metres")
        }
    }

    // MARK: Steps

    mutating func run(_ command: Command, path: String) throws {
        working = try box.applying(command, to: working, path: path)
        commands.append(command)
    }

    /// The commands that make the settings true of the part: its name, own numbers, values, then formulas.
    private mutating func write(_ settings: PartSettings, to id: ComponentID, path: String) throws {
        if let name = settings.name { try run(.rename(id, name), path: path) }
        for item in settings.parameters { try run(.addParameter(id, item.parameter), path: item.path) }
        for key in settings.values.keys.sorted() { try run(.set(id, key, settings.values[key]!), path: path) }
        for item in settings.formulas {
            guard let target = working.components[id] else { continue }
            let parameter = try ToolBox.tagged(item.path) { try box.parameter(item.key, of: target) }
            let text = item.text.trimmingCharacters(in: .whitespaces)
            try run(.setFormula(id, parameter.key, text.isEmpty ? nil : Formula(text)), path: item.path)
        }
    }

    mutating func touch(_ id: ComponentID) {
        first = first ?? id
        if !touched.contains(id) { touched.append(id) }
    }

    // MARK: Names of copies

    /// `leg_2` for `leg`, and the next free number for `leg_2`: `leg_3`, not `leg_2_2`.
    private func numbered(_ id: ComponentID) -> ComponentID {
        var stem = id.raw
        if let cut = stem.lastIndex(of: "_"), case let digits = stem[stem.index(after: cut)...], !digits.isEmpty, digits.allSatisfy(\.isNumber) {
            stem = String(stem[..<cut])
        }
        var number = 2
        while working.components[ComponentID("\(stem)_\(number)")] != nil { number += 1 }
        return ComponentID("\(stem)_\(number)")
    }

    /// «Ножка 2» for «Ножка», and the next free number for «Ножка 2».
    private func numberedName(of name: String) -> String {
        var stem = name
        if let space = name.lastIndex(of: " "), Int(name[name.index(after: space)...]) != nil { stem = String(name[..<space]) }
        var number = 2
        while working.components.values.contains(where: { $0.name == "\(stem) \(number)" }) { number += 1 }
        return "\(stem) \(number)"
    }
}
