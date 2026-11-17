import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that puts CAD parts together: the mates say how the parts sit against each other, and FreeCAD's solver
/// finds where each one goes.
extension ToolBox {
    static let cadAssembleTool = Tool(
        spec: ToolSpec(
            name: "cad_assemble",
            description: """
                Put CAD parts together (a pin in a hole, a cover on a body): mates say how parts sit against each other and \
                FreeCAD's solver moves them there. All or nothing, one undo; an error names the mate. An assembly is a group \
                of CAD parts that remembers its mates. assembly: the id of one that exists, to solve it again after a part \
                changed (its mates and ground are kept unless you give new ones); leave it out to make a new one from parts. \
                parts: ids of CAD parts that exist, or new parts written as in cad_build ({id, name, parameters, features, \
                …}); they go inside the assembly. id and name: of a new assembly. ground: the part that stays where it is; \
                the others move. mates replaces the list of mates, each {kind, a, b, value?, flush?}; a and b are the two \
                ends {part, face or axis, near?, radius?}. The kinds:
                - coincident: two faces lie against each other; flush: true puts them on one plane looking the same way \
                (two tops level). distance: the faces are value mm apart, on the outward side of a's face; flush: true when \
                they look the same way (two bottoms, b sticking out below a). angle: the faces are value degrees from \
                lying flat against each other (90 is a right angle).
                - concentric: a hole and a shaft (or two holes) share an axis; each end names the axis along which its \
                round feature runs. fixed: b keeps its place on a, as they are now; no face or axis.
                face is how it looks in the part's own drawing frame: top (+z), bottom (-z), left (-x), right (+x), front \
                (-y), back (+y), or +x … -z. axis: x, y or z. Where a part has several faces that look that way or several \
                holes along that axis, near: [x, y, z] (mm, a point of the part, in its own frame) or radius (mm) picks one; \
                the error lists the candidates.
                Example, a pin into the hole of a block, feet level: {"parts": [{"id": "block", "features": […]}, {"id": \
                "pin", "features": […]}], "ground": "block", "mates": [{"kind": "concentric", "a": {"part": "block", "axis": \
                "z"}, "b": {"part": "pin", "axis": "z"}}, {"kind": "coincident", "a": {"part": "block", "face": "bottom"}, \
                "b": {"part": "pin", "face": "bottom"}, "flush": true}]}.
                The answer says where each part ended, what overlaps (interferences, cubic metres; empty means none), the \
                parts no mate reaches (unmated; they stay where they started, so mate them) and the bill of materials. \
                Once parts have a material (values: {material: 'steel'}) it also gives the mass of the whole in kg and its \
                centre of mass in metres in the assembly's own axes, and names the parts left out of it (unweighed).
                """,
            parameters: schema(
                [
                    "assembly": "id of an assembly to solve again; leave out to make a new one from parts",
                    "id": "short slug for a new assembly", "name": "what a new assembly is, in the user's words",
                    "parent": "shape to put a new assembly in; the wind tunnel when not given",
                    "ground": "id of the part that stays where it is",
                ], required: [],
                extra: [
                    "parts": [
                        "type": "array", "description": "the parts of a new assembly: ids of CAD parts, or new parts as in cad_build",
                        "items": ["anyOf": [["type": "string"], ["type": "object"]]],
                    ],
                    "mates": ["type": "array", "description": "the mates, replacing the ones the assembly has", "items": ["type": "object"]],
                ]))
    ) { box, arguments, turn in
        try await box.assemble(arguments, turn: turn)
    }

    private func assemble(_ arguments: JSONValue, turn: UUID) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be assembled") }
        var plan = BuildPlan(box: self)
        let items = try Self.items(of: arguments["parts"], path: "parts")
        let (group, stored) = try assemblyGroup(arguments, hasParts: !items.isEmpty, in: &plan)
        var spec = stored

        for (index, item) in items.enumerated() { try addPart(item, to: group, path: "parts[\(index)]", in: &plan) }
        try plan.finishFormulas()

        if let ground = arguments["ground"]?.string { spec.ground = ground }
        if let given = arguments["mates"] {
            guard case .array(let list) = given else { throw Failure("mates must be a list of {kind, a, b, …}; there is none") }
            spec.mates = try list.enumerated().map { try Self.mate($0.element, path: "mates[\($0.offset)]") }
        }
        guard let ground = spec.ground else { throw Failure("ground is required: the id of the part that stays where it is") }
        try plan.run(.set(group, "assembly", .text(try CADAssembly.text(of: spec))), path: "assembly")

        // The solids and the bill come before anything is kept, so that a part that does not build is named and nothing changes.
        let assembly: CADAssembly
        let solids: [ComponentID: CADResult]
        let solution: CADAssemblySolution
        let bill: [CADBillLine]
        do {
            assembly = try CADAssembly.read(group, in: plan.working, registry: store.registry)
            solids = try await buildCADParts(in: plan.working)
            solution = try await assembly.solve(builder: cad)
            try plan.run(try assembly.commands(for: solution), path: "assembly")
            bill = try await assembly.bom(builder: cad)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure(Self.describeAssembly(error, of: group))
        }

        let note = "Сборка: деталей \(assembly.parts.count), сопряжений \(spec.mates.count)"
        try apply(.batch(plan.commands), turn: turn, component: group, note: note)
        return await answer(group: group, ground: ground, mates: spec.mates, assembly: assembly, solution: solution, bill: bill, solids: solids)
    }

    // MARK: The group and its parts

    /// The assembly the call is about, and the mates it has: the group named, or a new one under `parent`.
    private func assemblyGroup(_ arguments: JSONValue, hasParts: Bool, in plan: inout BuildPlan) throws -> (ComponentID, CADAssemblySpec) {
        if arguments["assembly"] != nil {
            let target = try component(arguments, "assembly")
            guard target.kind == ShapeKinds.group.kind else {
                throw Failure("assembly: \(target.id.raw) is a \(target.kind), not a group of CAD parts; name an assembly, or leave it out and give parts")
            }
            do {
                return (target.id, try CADAssembly.spec(of: target))
            } catch {
                throw Failure("\(error)")
            }
        }
        guard hasParts else { throw Failure("give the parts of a new assembly in parts, or the id of an assembly in assembly") }
        let parent = try arguments["parent"]?.string.map { _ in try component(arguments, "parent").id } ?? ShapePlacement.tunnel(in: store.graph)
        let id = try plan.addGroup(id: arguments["id"]?.string, name: arguments["name"]?.string, parent: parent, path: "assembly")
        return (id, CADAssemblySpec())
    }

    /// An existing CAD part comes into the group as it is; a new one is built in it, at the group's centre.
    private func addPart(_ item: JSONValue, to group: ComponentID, path: String, in plan: inout BuildPlan) throws {
        if let name = item.string {
            guard let part = plan.working.components[ComponentID(name)], part.kind == CADPart.kind else {
                let ids = plan.working.components.values.filter { $0.kind == CADPart.kind }.map(\.id.raw).sorted().joined(separator: ", ")
                throw Failure("\(path): \(name) is not a CAD part; the CAD parts are \(ids.isEmpty ? "none yet" : ids)")
            }
            if part.parent != group { try plan.run(.move(part.id, parent: group), path: path) }
            return
        }
        guard case .object(let given) = item else {
            throw Failure("\(path) must be the id of a CAD part or a part like {\"id\": \"pin\", \"features\": […]}")
        }
        guard given["place"] == nil else { throw Failure("\(path).place: the mates place the parts of an assembly; place the assembly afterwards") }
        try plan.addCAD(item, path: path, parent: group)
    }

    private static func items(of value: JSONValue?, path: String) throws -> [JSONValue] {
        switch value {
        case nil: return []
        case .array(let list)?: return list
        default: throw Failure("\(path) must be a list of part ids and parts written as in cad_build")
        }
    }

    static func mate(_ value: JSONValue, path: String) throws -> CADMate {
        guard case .object = value, let object = try foundation(value) as? [String: Any] else {
            throw Failure("\(path) must be an object like {\"kind\": \"coincident\", \"a\": {\"part\": \"block\", \"face\": \"top\"}, …}")
        }
        do {
            return try CADMateReader.mate(from: object, path: path)
        } catch {
            throw Failure(error.description)
        }
    }

    // MARK: What the solver says

    /// What is wrong with an assembly or its mates, as the model reads it.
    static func describeAssembly(_ error: Error, of group: ComponentID) -> String {
        guard let error = error as? CADAssemblyError else { return describeMate(error, of: group.raw) }
        if case .unknownGround = error { return "ground: \(error)" }
        return "\(error)"
    }

    /// The pairs of parts that share volume, in cubic metres; none means the parts only touch.
    static func interferenceRows(_ solution: CADAssemblySolution) -> [JSONValue] {
        solution.interferences.map { .object(["a": .string($0.a), "b": .string($0.b), "volume": .number(Digits.significant($0.volume))]) }
    }

    /// An engine failure as the model reads it. A mate the solver cannot hold says `mate 1 (distance a to b): …`; the call
    /// calls the list `mates`, so the same place is written `mates[1]`.
    private static func describeMate(_ error: Error, of place: String) -> String {
        guard case CADError.failed(let message) = error, message.hasPrefix("mate ") else { return describeCAD(error, of: place) }
        let rest = message.dropFirst(5)
        return "mates[\(rest.prefix(while: \.isNumber))]" + rest.drop(while: \.isNumber)
    }

    /// Where the parts ended, what overlaps and the bill, with FreeCAD's solids and what is wrong with the model.
    private func answer(
        group: ComponentID, ground: String, mates: [CADMate], assembly: CADAssembly, solution: CADAssemblySolution, bill: [CADBillLine],
        solids: [ComponentID: CADResult]
    ) async -> JSONValue {
        let standing = await Standing(self, after: "assembled")
        let (rows, leftOut) = standing.rows([group] + assembly.parts.map(\.id)) { id in
            solids[id].map { ["solid": Self.solidRow($0, material: store.graph.components[id].flatMap { try? material(of: $0) })] } ?? [:]
        }
        var lines: [JSONValue] = []
        for line in bill {
            let ids = line.ids.map { JSONValue.string($0.raw) }
            lines.append(.object(["name": .string(line.name), "count": .number(Double(line.count)), "ids": .array(ids), "volume": .number(Digits.significant(line.volume))]))
        }
        var answer: [String: JSONValue] = [
            "assembled": .string(group.raw), "ground": .string(ground), "mates": .number(Double(mates.count)), "parts": .array(rows),
            "interferences": .array(Self.interferenceRows(solution)), "bom": .array(lines),
        ]
        if !assembly.unmated.isEmpty { answer["unmated"] = .array(assembly.unmated.map { .string($0.raw) }) }
        let weighed = assembly.parts.compactMap { part -> CADAssemblyMass.Part? in
            guard let solid = solids[part.id], let pose = solution.poses[part.id.raw] else { return nil }
            return CADAssemblyMass.Part(
                id: part.id, volume: solid.volume, centerOfMass: solid.massProperties.centerOfMass,
                material: store.graph.components[part.id].flatMap { try? material(of: $0) }, pose: pose)
        }
        if let whole = CADAssemblyMass(weighed) {
            answer["mass"] = .number(Digits.significant(whole.mass))
            answer["centerOfMass"] = .array([whole.centerOfMass.x, whole.centerOfMass.y, whole.centerOfMass.z].map { .number(Digits.metres($0)) })
            if !whole.unweighed.isEmpty { answer["unweighed"] = .array(whole.unweighed.map { .string($0.raw) }) }
        }
        if leftOut > 0 { answer["more"] = .string("\(leftOut) more parts are not listed here; scene lists them all") }
        standing.add(to: &answer)
        return .object(answer)
    }
}

extension BuildPlan {
    /// A new group under `parent`, where the window would put a new shape.
    mutating func addGroup(id requested: String?, name: String?, parent: ComponentID?, path: String) throws -> ComponentID {
        let kind = ShapeKinds.group.kind
        let id = uniqueID(requested: requested, kind: kind)
        guard case .add(let start) = ShapePlacement.addition(kind: kind, into: parent, graph: working).command else {
            preconditionFailure("a new shape is an addition")
        }
        let number = working.components.values.filter { $0.kind == kind }.count + 1
        let label = name ?? "\(box.name(of: ShapeKinds.group)) \(number)"
        try run(.add(Component(id: id, kind: kind, name: label, parent: start.parent, values: start.values)), path: path)
        return id
    }
}
