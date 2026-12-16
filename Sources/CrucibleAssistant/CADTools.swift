import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tools that make and change parts drawn as CAD features: FreeCAD builds the solid, the wind tunnel sees its mesh.
extension ToolBox {
    static var cadTools: [Tool] { [cadBuildTool, cadEditTool, cadAssembleTool, cadExportTool, cadImportTool, cadStressTool, cadHeatTool, cadWearTool, cadModesTool, cadDrawingTool, cadFlatTool, cadPrintTool] }

    private static let cadBuildTool = Tool(
        spec: ToolSpec(
            name: "cad_build",
            description: """
                Make parts as CAD solids (FreeCAD): exact sizes, holes, rounded edges. All or nothing, one undo; an error \
                names the feature that failed. parts is a list of {id?, name?, parameters?, values?, formulas?, features, \
                result?, place?}. id: a short slug; name: what the part is, in the user's words. parameters: the part's own \
                numbers [{name, unit, value}], e.g. {name: w, unit: mm, value: 80}; features use them by name in formulas \
                ('w / 2'); change one later with cad_edit. values, formulas and place are as in build: x, y, z put the \
                origin of the drawing in the parent, place: {on: 'floor'} stands the part on the floor. values can name the \
                part's material too, {material: 'steel'} (steel, stainless steel, aluminium, titanium or ABS): the answer then \
                gives its mass and moments of inertia, so a weight is asked for and not worked out from the volume. A shaft, a \
                key or a pin is marked {section: 'whole'}: a section of an assembly that runs along its length then leaves it \
                uncut and unhatched, as drawings show them (the default is 'cut'; bolts, nuts and washers are left whole by \
                themselves).
                features: the steps, in order, each {kind, id, …}; a later one names an earlier one by its id; the result is \
                the last one, or `result`. Lengths are in mm, angles in degrees, and any number may be a formula over the \
                parameters: + - * / and ^ (a power), brackets, pi, sin, cos and tan of degrees, asin, acos, atan and atan2 that \
                answer in degrees, sqrt, abs, round, floor, ceil, min and max ('cx + r * cos(60)', 'round(w / 3)'). The kinds:
                - box {size: [x, y, z], at?: [x, y, z]}: a corner at `at`. cylinder {radius or diameter, height, at?}: its \
                axis along z from `at`. sphere {radius or diameter, at?}: a ball with its centre at `at`.
                - spring {radius or diameter, wire, height, turns, at?}: a coil spring of round wire, right-handed about the axis \
                along z through `at`, the middle of its lower end. radius or diameter is the outer one of the coil, wire the \
                thickness of the wire, height the free length, turns how many times the wire goes round (up to 30, fractions \
                allowed). The pitch (height - wire) / turns must be more than the wire, or the coils meet. The ends are cut \
                square, not closed or ground; a longer coil is two springs joined.
                - gear {module, count, height, angle?, radius or diameter?, at?}: a spur gear with involute teeth: count teeth \
                (6 to 200) of the module in mm, height thick, its axis along z from `at`, the centre of its lower face, a tooth \
                pointing along +x. angle is the pressure angle (20 unless given, 10 to 30); a radius or diameter cuts a bore \
                through the middle. The pitch circle has the radius module x count / 2, the tips reach one module beyond it. \
                Two gears mesh when their module and angle are the same and their axes are module x (count1 + count2) / 2 \
                apart; put the second on the +x side of the first and, when its count is even, turn it half a pitch (a rotate \
                step of 180 / count degrees about its own axis), when odd leave it as it is.
                - text {text, capHeight, height, at?, centered?}: the words as solids, one line of up to 200 characters in \
                DejaVu Sans (Latin, Cyrillic, Greek and the usual signs; a character it lacks is refused by name). Capitals \
                are capHeight tall and the letters height thick along +z from the plane z of `at`, lying in xy and reading \
                along +x. The lower left corner of the box round the letters stands at `at`, its middle when centered. \
                Engrave: put the text depth below the top of the part, make its height depth + 1 and cut it. Raise: put it \
                on the top face and join it with union. Another line is another text step; for a side face turn and move it \
                like any solid.
                - bolt {thread, length, head?, at?}, nut {thread, at?}, washer {thread, at?}: standard metric fasteners of the \
                coarse thread M3, M4, M5, M6, M8, M10, M12, M16 or M20: a hexagon head screw (ISO 4017) length mm long under its head, \
                or with head: 'socket' a socket head cap screw (ISO 4762, a round head with a hexagon socket), a hexagon nut \
                (ISO 4032), a plain washer (ISO 7089). The bolt hangs from its head: the bearing face of the head on the \
                plane z of `at`, the head above it, the shank below; the nut and the washer stand on that plane. The thread is not \
                drawn: the shank is as thick as the thread and the nut's bore as wide. Make each as a part of its own and put them \
                together with cad_assemble. The hole a bolt goes through is a hole step with the thread and the fit "medium".
                - key {shaft, length, at?}: a parallel key (DIN 6885-1, form A, rounded ends) for a shaft of that diameter in mm \
                (over 6 and up to 110): its width and height are the standard's, and the answer's size gives them; length counts the \
                ends. It lies along +x from `at`, its width centred on y of `at`, its height standing on the plane z of `at`; cut the \
                keyway in the shaft with a box. bearing {designation, at?}: a deep groove ball bearing of ISO 15, 6000 to 6010, 6200 \
                to 6210, 6300 to 6310, 623 to 626, 607, 608 or 609 (a suffix like -2RS is left out), drawn as one ring of the bore, \
                the outside diameter and the width of the number (no balls, so its mass is more than a real one's), standing on the \
                plane z of `at` with its axis along z. A part that is only a key is left uncut by a section along it.
                - cut {base, tool}: base minus tool. union {base, tool}. common {base, tool}: what they share.
                - pad {sketch, distance, base?, taper?}: pushes the sketch out along its plane's normal (xy: +z, xz: -y, yz: +x); \
                joins base when one is named. pocket {sketch, distance, base, taper?}: cuts base with the pushed-out sketch. A \
                negative distance goes the other way. taper is the draft of a moulded or cast part: degrees the walls lean in \
                along the push (out when negative), the far end the outline moved in by distance x tan(taper) on each side; \
                the sketch is one outline without holes (cut a hole in another step, a pocket with a taper narrows the same way).
                - revolve {sketch, angle, axis: 'x' or 'y', base?}: turns the sketch about its own x or y axis; for a lathe \
                part draw half the profile on xz, x the radius and y the height, and turn it 360 about y. A cone or a \
                frustum is a trapezoid turned so, a ring (torus) a circle drawn off the axis and turned 360.
                - fillet {base, radius, edges?, within?}, chamfer {base, distance, edges?, within?}: edges is all, vertical, \
                top, bottom, parallel-x, parallel-y or parallel-z. within: [[x, y, z], [x, y, z]], two opposite corners of a \
                box, takes only the edges of that rule that lie wholly inside it: the rim of one hole or one corner alone. Make \
                the box a little larger than the edges it is to catch, and no larger than to leave the others out.
                - linear_array {base, count, step: [dx, dy, dz]}: count copies (1 to 200) of the solid base, each moved \
                step further than the one before, as one solid. circular_array {base, count, axis: 'x', 'y' or 'z', at?: \
                [x, y, z], angle?}: the copies turned about that axis through at (the origin when not given); a full circle \
                (the default) is spaced round, a smaller angle runs from the first copy to the last. An array repeats a \
                tool: make one hole as a cylinder, repeat it, cut the array from the part. A bolt circle is a hole at the \
                circle's radius from the axis, repeated by circular_array.
                - shell {base, distance, faces: ['top', …]}: hollows base to a wall of distance that grows inward, so the \
                outside keeps its size; the faces named (top, bottom, left, right, front, back) are left open, each one every \
                flat face that looks that way at the outermost level. A cup is a cylinder shelled with the top open; a wall \
                too thick for the part is an error.
                - mirror {base, axis: 'x', 'y' or 'z', at?: [x, y, z]}: base joined to its mirror image in the plane through \
                at (the origin when not given) that stands square to axis. Model half of a symmetric part against the plane \
                and mirror it; a half that does not touch the plane leaves two solids.
                - hole {base, at: [x, y, z], axis: 'x', 'y' or 'z', radius or diameter or thread, fit?, distance, headRadius or \
                headDiameter?, height?, angle?}: drills base from the point at, the centre of the hole's mouth on a face, along \
                axis for distance; a negative distance goes the other way, and one longer than the part goes through. headRadius \
                with a height is a counterbore (a wider hole that deep), with an angle a countersink (a cone of that included \
                angle, 90 for a metric screw, narrowing from that radius to the hole). In place of the size a thread ("M3" to \
                "M20", as for a bolt) gives it: a tapped hole, of the tap drill the thread is cut in (M8: 6.8 mm; the thread is \
                not drawn), or with a fit "fine", "medium" or "coarse" the clearance hole of that series of ISO 273 that a bolt of \
                the size goes through (M8: 8.4, 9 or 10 mm). Say "M6 hole" as thread, not as a number you recall.
                - loft {sections: [outline, outline, …], ruled?}: one solid through two or more closed outlines in order, each \
                written like a sketch with its own plane and offset: {circle: 20} then {rect: [40, 40], at: [-20, -20], offset: \
                50}. Stack the outlines on one plane at growing offsets and the body grows along that plane's normal from one \
                outline to the next: a funnel, a fuselage, a duct from round to square. The surface runs smoothly through the \
                outlines; ruled: true joins them with straight lines. An outline is one closed shape: a ring or an open line is \
                an error.
                - sweep {sketch, path: [[x, y, z], …], radius?}: pushes the sketch along the path, a line through points, for a \
                pipe, a rail or a handle. The sketch lies on a plane through the path's first point and square to its first \
                segment: a path that starts going along z is for plane xy, along y for xz, along x for yz, with the offset \
                where the path starts. Each corner of the path is bent to radius, which a path with corners needs; a bend of \
                that radius takes radius x tan(turn / 2) of straight path on each side of the corner, and a path too short \
                for it is an error. A pipe is two sweeps, the outside and the bore, and a cut.
                - move {base, step: [dx, dy, dz]}: base moved by step. rotate {base, axis: 'x', 'y' or 'z', angle, at?: [x, y, z]}: \
                base turned by angle degrees about that axis through at (the origin when not given), counterclockwise seen from \
                the axis's positive end. Each makes a new solid and leaves base as it was. Cylinders, holes and sketches lie \
                along x, y or z: make a tilted plate, a slanted arm or the tool of an angled hole along an axis and rotate it.
                - flange {base, from: [x, y, z], to: [x, y, z], toward: 'top', 'bottom', 'left', 'right', 'front' or 'back', \
                height, radius?, angle?}: sheet metal, bends one edge of the flat sheet base (a plate of one thickness, a pad \
                or a box). from and to are the ends of the line the bend runs along, on the edge of the sheet and square to \
                toward (a sheet lying flat has top or bottom for toward), in either order and at any height; a shorter line \
                bends a tab. The bend, of radius (the sheet's thickness when not given), turns through angle degrees (90 when \
                not given) toward the face named, and a straight wall of height mm follows, as thick as the sheet. The sheet \
                keeps its size and the bend takes radius + thickness beyond the edge; over 90 degrees the wall folds back \
                over the sheet, 180 is a hem. A tray is a plate with four flanges, each built on the one before.
                sketch: {plane?: xy|xz|yz, offset?, and one of rect: [w, h] with at: [x, y] for its corner (and round: r to round \
                all four corners, r less than half of the smaller side), slot: [length, \
                width] with at: [x, y] for the corner of its box (a bar with half-round ends, the length more than the width), \
                circle: radius or diameter: d with at: [x, y] for its centre, polygon: [[x, y], …] a closed outline}; points \
                are mm in the plane of the sketch. A sketch can also be written out as {plane, elements, constraints}.
                Example, a plate 80 x 40 x 5 with a 6 mm hole: {"parts": [{"id": "plate", "features": [{"kind": "pad", "id": \
                "base", "sketch": {"rect": [80, 40]}, "distance": 5}, {"kind": "pocket", "id": "holed", "base": "base", \
                "sketch": {"diameter": 6, "at": [10, 20]}, "distance": 5}]}]}.
                The answer gives each part's exact solid (volume in m3, size in metres, centerOfMass in metres in the part's own \
                axes, faces, edges; with a material also mass in kg and inertia, the moments about the centre of mass in kg m2, \
                smallest first), its steps with the volume and size after each (read them against what you expect: a pocket \
                lowers the volume, a pad raises it) and, with a material, the mass after each, and a diagnosis. overConstrained, notClosed and invalidSolid fail the call; underConstrained is a warning: that \
                sketch can still move, so give it a dimension. noEffect names a step that left its base as it was (a cut that \
                misses, a pocket that points away) and separateSolids a result in pieces: look at that step, the call went through.
                """,
            parameters: schema(
                ["parent": "shape to build inside; the wind tunnel when not given"], required: ["parts"],
                extra: ["parts": ["type": "array", "description": "the CAD parts to make", "items": ["type": "object"]]]))
    ) { box, arguments, turn in
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
            ?? ShapePlacement.tunnel(in: box.store.graph)
        guard case .array(let parts)? = arguments["parts"], !parts.isEmpty else {
            throw Failure("parts must be a list of {features, …}; there is none")
        }
        var plan = BuildPlan(box: box)
        for (index, part) in parts.enumerated() { try plan.addCAD(part, path: "parts[\(index)]", parent: parent) }
        try plan.finishFormulas()
        // The solids come before the placements, which measure them, and before anything is kept.
        let solids = try await plan.buildSolids()
        try await plan.finishPlacements()
        guard let first = plan.created.first else { throw Failure("parts must be a list of {features, …}; there is none") }
        try box.apply(.batch(plan.commands), turn: turn, component: first.id, note: "Собрано деталей: \(plan.created.count)")
        return await plan.answer(solids: solids)
    }

    private static let cadEditTool = Tool(
        spec: ToolSpec(
            name: "cad_edit",
            description: """
                Change CAD parts in one call, all or nothing, with one undo. The solids are rebuilt before anything is \
                kept, so a feature that does not build is named and the model stays as it was. ops is a list run in order, \
                each {op, part, …}:
                - addFeature: feature {kind, id, …} written as in cad_build; at? its place in the list, 0 first, last by \
                default.
                - editFeature: feature (its id) and set {member: value, …}: changes only those members of that feature; a \
                sketch is given whole.
                - removeFeature: feature (its id); one that other features build on cannot go.
                - reorderFeature: feature (its id) and to (its new place in the list).
                - addMate: part (an assembly made by cad_assemble), mate {kind, a, b, …} written as in cad_assemble, at? its \
                number in the list, last by default. removeMate: part (the assembly) and mate, its number from 0, as an \
                error names it (mates[1] is 1). Every assembly an op reaches, a part in it included, is solved again at the \
                end, so its parts follow what changed; the answer lists them as assemblies: what moved, what overlaps. A \
                part cannot leave an assembly while a mate names it: remove the mate in the same call.
                The ops of edit work here too: set changes a part's own numbers (values {w: '80 mm'}), formulas, x, y, z or \
                name; place stands a part on the floor; remove, duplicate and move work on whole parts. The answer says \
                what each op did, gives the exact solid of each CAD part it changed and says what is wrong with the model.
                """,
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
        let solids = try await box.buildCADParts(in: plan.working)
        try await plan.keepAssembled()
        if let first = plan.first, !plan.commands.isEmpty {
            try box.apply(.batch(plan.commands), turn: turn, component: first, note: "Правок: \(plan.steps.count)")
        }
        return await plan.answer(solids: solids)
    }

    // MARK: Solids

    /// Builds the solid of each CAD part of `graph` that has features, so that its mesh is at hand. The engine
    /// remembers a solid by its recipe, so a part built before costs nothing. A failure names the part and the feature.
    @discardableResult
    func buildCADParts(in graph: ModelGraph) async throws -> [ComponentID: CADResult] {
        guard let cad else { return [:] }
        var solids: [ComponentID: CADResult] = [:]
        var built: [Component] = []
        for id in graph.components.keys.sorted() {
            guard let part = graph.components[id], part.kind == CADPart.kind else { continue }
            do {
                if !(try CADPart.recipe(of: part)).features.isEmpty { built.append(part) }
            } catch {
                throw Failure(Self.describeCAD(error, of: id.raw))
            }
        }
        let pending = await unbuilt(built.map(\.id), in: graph)
        for part in built {
            if let index = pending.firstIndex(of: part.id) { reportBuilding(part.name, number: index + 1, of: pending.count) }
            do {
                solids[part.id] = try await cad.build(part.id, in: graph, registry: store.registry)
            } catch {
                throw Failure(Self.describeCAD(error, of: part.id.raw))
            }
        }
        return solids
    }

    /// The parts among `ids` that the engine has not built as `graph` describes them: the ones a build takes time over.
    func unbuilt(_ ids: [ComponentID], in graph: ModelGraph) async -> [ComponentID] {
        guard let cad else { return [] }
        var pending: [ComponentID] = []
        for id in ids where !(await cad.isBuilt(id, in: graph, registry: store.registry)) { pending.append(id) }
        return pending
    }

    /// An engine failure as the model reads it: the place, the feature, and a word for what is wrong when there is one.
    static func describeCAD(_ error: Error, of place: String) -> String {
        switch error {
        case CADError.feature(let index, let name, let message):
            let word = diagnosis(of: message).map { "\($0): " } ?? ""
            return "\(place).features[\(index)] (\(name)): \(word)\(message)"
        case CADError.engineDied:
            return "the CAD engine stopped answering; send the call again"
        case let failure as Failure:
            return failure.message
        default:
            return "\(place): \(error)"
        }
    }

    private static func diagnosis(of message: String) -> String? {
        if message.contains("over-constrained") { return "overConstrained" }
        if message.contains("no closed outline") { return "notClosed" }
        if message.contains("not a valid solid") { return "invalidSolid" }
        return nil
    }

    /// What `part` is made of, its card's problem said as the tool's.
    func material(of part: Component, in graph: ModelGraph? = nil) throws -> CADMaterial? {
        do { return try CADPart.material(of: part, in: graph ?? store.graph, registry: store.registry) } catch { throw Failure(error.description) }
    }

    /// The material of each part of `assembly`, a card's problem said as the tool's.
    func materials(of assembly: CADAssembly) throws -> [String: CADMaterial] {
        do { return try assembly.materials() } catch { throw Failure(error.description) }
    }

    /// What the materials of a study say of themselves, each once.
    static func notes(of materials: [CADMaterial]) -> JSONValue? {
        var said: [String] = []
        for note in materials.flatMap(\.notes) where !said.contains(note) { said.append(note) }
        return said.isEmpty ? nil : .array(said.map { .string($0) })
    }

    /// The project's material cards, for the studies to find by name.
    var cards: [CADMaterial] { CADMaterialCard.all(in: store.graph, registry: store.registry) }

    /// What FreeCAD says of a solid, in the units of the other rows: metres and cubic metres. The centre of mass is always there, in
    /// the part's own axes; given the material the part is made of, so are its mass in kg and its moments of inertia about the centre
    /// of mass in kg·m², smallest first.
    static func solidRow(_ solid: CADResult, material: CADMaterial? = nil) -> JSONValue {
        let size = solid.bounds.size
        let centre = solid.massProperties.centerOfMass
        var row: [String: JSONValue] = [
            "volume": .number(Digits.significant(solid.volume)),
            "size": .array([.number(Digits.metres(size.x)), .number(Digits.metres(size.y)), .number(Digits.metres(size.z))]),
            "centerOfMass": .array([centre.x, centre.y, centre.z].map { .number(Digits.metres($0)) }),
            "faces": .number(Double(solid.faces)), "edges": .number(Double(solid.edges)), "valid": .bool(solid.valid),
        ]
        if let material {
            let moments = solid.massProperties.principalMoments * material.density
            row["material"] = .string(material.name)
            row["mass"] = .number(Digits.significant(solid.volume * material.density))
            row["inertia"] = .array([moments.x, moments.y, moments.z].map { .number(Digits.significant($0)) })
        }
        let loose = solid.looseSketches.map {
            JSONValue.string("underConstrained: the sketch of \($0.feature) can still move (\($0.freedom) degrees of freedom); give it a dimension")
        }
        let notes = loose + stepDiagnoses(solid).map(JSONValue.string)
        if !notes.isEmpty { row["diagnosis"] = .array(notes) }
        if let steps = stepRows(solid, material: material) { row["steps"] = .array(steps) }
        if solid.solids > 1 { row["solids"] = .number(Double(solid.solids)) }
        return .object(row)
    }

    /// A build lists its steps up to this many; past it only the diagnosis speaks of them, to keep the answer short.
    static let maxStepRows = 30

    /// The volume (m3) and size (metres) after each step, in order: a pocket must lower the volume, a pad must raise it; with a
    /// material, the mass (kg) too.
    static func stepRows(_ solid: CADResult, material: CADMaterial? = nil) -> [JSONValue]? {
        guard !solid.steps.isEmpty, solid.steps.count <= maxStepRows else { return nil }
        return solid.steps.map { step in
            var row: [String: JSONValue] = [
                "id": .string(step.id), "kind": .string(step.kind), "volume": .number(Digits.significant(step.volume)),
                "size": .array([step.size.x, step.size.y, step.size.z].map { .number(Digits.metres($0)) }),
            ]
            if let material { row["mass"] = .number(Digits.significant(step.volume * material.density)) }
            return .object(row)
        }
    }

    /// What a person would see in the steps and the model does not: a step that left the solid it worked on as it was, and a
    /// result that is several solids.
    static func stepDiagnoses(_ solid: CADResult) -> [String] {
        var found: [String] = []
        for step in solid.steps {
            guard let base = step.base, let before = step.baseVolume, abs(step.volume - before) <= 1e-9 * before else { continue }
            let what = "step '\(step.id)' (\(step.kind))"
            switch step.kind {
            case "cut":
                found.append("noEffect: \(what) removed nothing from '\(base)': the tool does not touch it")
            case "pocket":
                found.append(
                    "noEffect: \(what) removed nothing from '\(base)': its solid does not touch the body, or it points away from it; "
                        + "try the other sign of its distance")
            case "union", "pad", "revolve":
                found.append("noEffect: \(what) added nothing to '\(base)': what it adds lies inside it")
            case "fillet", "chamfer":
                found.append("noEffect: \(what) changed nothing on '\(base)': check the edges it names")
            case "hole":
                found.append("noEffect: \(what) removed nothing from '\(base)': the hole does not touch it; check at, axis and the sign of distance")
            case "mirror":
                found.append(
                    "noEffect: \(what) added nothing to '\(base)': it is symmetric about that plane already, or the plane (axis, at) is not where it was meant")
            default:
                break
            }
        }
        if solid.solids > 1 {
            found.append("separateSolids: the result is \(solid.solids) solids that do not touch; overlap them or join them with a feature")
        }
        return found
    }

    // MARK: Reading features

    /// `value` as the plain objects and numbers `CADFeatureReader` reads.
    static func foundation(_ value: JSONValue) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }

    func cadFeature(_ value: JSONValue?, path: String) throws -> CADFeature {
        guard let value, case .object = value, let object = try Self.foundation(value) as? [String: Any] else {
            throw Failure("\(path) must be an object like {\"kind\": \"pad\", \"id\": \"base\", …}")
        }
        do {
            return try CADFeatureReader.feature(from: object, path: path)
        } catch {
            throw Failure(error.description)
        }
    }

    /// The features a call lists, checked against each other before FreeCAD sees them.
    func cadRecipe(_ items: [JSONValue], result: String?, path: String) throws -> CADPartRecipe {
        let features = try items.enumerated().map { try cadFeature($0.element, path: "\(path).features[\($0.offset)]") }
        let recipe = CADPartRecipe(features: features, result: result)
        if let problem = recipe.problem() { throw Failure("\(path): \(problem)") }
        return recipe
    }
}

extension BuildPlan {
    /// Adds a part drawn as CAD features. Its solid is built once every part and formula is in.
    mutating func addCAD(_ part: JSONValue, path: String, parent: ComponentID?) throws {
        guard case .object(let given) = part else {
            throw Failure("\(path) must be an object like {\"features\": [{\"kind\": \"pad\", …}]}")
        }
        guard created.count < ToolBox.maxBuiltParts else {
            throw Failure("too many parts: build at most \(ToolBox.maxBuiltParts) in one call")
        }
        let kind = CADPart.kind
        guard let spec = box.store.registry.spec(kind) else { throw Failure("there is no kind \(kind) here") }
        let id = uniqueID(requested: given["id"]?.string, kind: kind)
        guard case .add(let start) = ShapePlacement.addition(kind: kind, into: parent, graph: working).command else {
            preconditionFailure("a new shape is an addition")
        }
        let number = working.components.values.filter { $0.kind == kind }.count + 1
        var component = Component(id: id, kind: kind, name: "\(box.name(of: spec)) \(number)", parent: start.parent, values: start.values)
        let settings = try PartSettings(
            given, path: path, of: component, allowed: ["id", "features", "result", "place"], hint: "; the steps go in features", box: box)
        if let name = settings.name { component.name = name }
        component.values.merge(settings.values) { _, new in new }
        guard case .array(let items)? = given["features"], !items.isEmpty else {
            throw Failure("\(path).features must be a list of features like {\"kind\": \"pad\", \"id\": \"base\", …}; there is none")
        }
        component.values["recipe"] = .text(try CADPart.text(of: try box.cadRecipe(items, result: given["result"]?.string, path: path)))
        try run(.add(component), path: path)
        created.append((id, path))
        try attach(settings, to: id, given: given, path: path)
    }

    /// FreeCAD's answer for each CAD part made here, built on the model as it will stand: numbers and formulas are in.
    func buildSolids() async throws -> [ComponentID: CADResult] {
        guard let cad = box.cad else { throw Failure("there is no FreeCAD here, so no CAD parts can be built") }
        var solids: [ComponentID: CADResult] = [:]
        let parts = created.filter { working.components[$0.id]?.kind == CADPart.kind }
        let pending = await box.unbuilt(parts.map(\.id), in: working)
        for (id, path) in parts {
            if let index = pending.firstIndex(of: id) {
                box.reportBuilding(working.components[id]?.name ?? id.raw, number: index + 1, of: pending.count)
            }
            do {
                solids[id] = try await cad.build(id, in: working, registry: box.store.registry)
            } catch {
                throw Failure(ToolBox.describeCAD(error, of: path))
            }
        }
        return solids
    }
}

extension EditPlan {
    static let featureVerbs = ["addFeature", "editFeature", "removeFeature", "reorderFeature"]

    /// Changes the features of a CAD part. The recipe is text in the model, so each op becomes one `set` of it.
    mutating func feature(_ word: String, _ given: [String: JSONValue], path: String) throws {
        guard box.cad != nil else { throw Failure("\(path).op: \(word) needs FreeCAD, which is not installed here") }
        let target = try component(given, path: path)
        guard target.kind == CADPart.kind else {
            throw Failure("\(path).part: \(target.id.raw) is a \(target.kind), not a CAD part; \(word) changes the features of a CAD part")
        }
        let reads: Set<String>
        switch word {
        case "addFeature": reads = ["op", "part", "feature", "at"]
        case "editFeature": reads = ["op", "part", "feature", "set"]
        case "removeFeature": reads = ["op", "part", "feature"]
        default: reads = ["op", "part", "feature", "to"]
        }
        for member in given.keys.sorted() where !reads.contains(member) {
            throw Failure("\(path).\(member) is no member of \(word); it reads \(reads.sorted().joined(separator: ", "))")
        }

        let edit: CADPartEdit
        let name: String
        switch word {
        case "addFeature":
            let step = try box.cadFeature(given["feature"], path: "\(path).feature")
            (edit, name) = (.addFeature(step, at: try Self.position(given["at"], path: "\(path).at")), step.id)
        case "editFeature":
            name = try featureName(given, path: path)
            guard case .object(let changes)? = given["set"], !changes.isEmpty else {
                throw Failure("\(path).set is required: {member: value} to change in \(name)")
            }
            edit = .editFeature(try changed(name, by: changes, in: target, path: path))
        case "removeFeature":
            name = try featureName(given, path: path)
            edit = .removeFeature(name)
        default:
            name = try featureName(given, path: path)
            guard let place = try Self.position(given["to"], path: "\(path).to") else { throw Failure("\(path).to is required: the new place in the list") }
            edit = .reorderFeature(name, to: place)
        }
        let command: Command
        do {
            command = try CADPart.command(edit, on: target.id, in: working)
        } catch {
            throw Failure("\(path): \(error)")
        }
        try run(command, path: path)
        steps.append(["op": .string(word), "part": .string(target.id.raw), "feature": .string(name)])
        touch(target.id)
    }

    private func featureName(_ given: [String: JSONValue], path: String) throws -> String {
        guard let name = given["feature"]?.string, !name.isEmpty else { throw Failure("\(path).feature is required: the id of a feature") }
        return name
    }

    /// The feature `name` with `changes` laid over it, read again like a new one so that a short sketch or a diameter works.
    private func changed(_ name: String, by changes: [String: JSONValue], in part: Component, path: String) throws -> CADFeature {
        let recipe: CADPartRecipe
        do {
            recipe = try CADPart.recipe(of: part)
        } catch {
            throw Failure("\(path): \(error)")
        }
        guard let current = recipe.features.first(where: { $0.id == name }) else {
            throw Failure("\(path).feature: no feature named \(name); the features are \(recipe.features.map(\.id).joined(separator: ", "))")
        }
        guard var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any] else {
            throw Failure("\(path): the feature cannot be read")
        }
        if changes["diameter"] != nil { object["radius"] = nil }
        for (member, value) in changes { object[member] = try ToolBox.foundation(value) }
        return try box.cadFeature(.object(try Self.written(object)), path: "\(path).set")
    }

    private static func written(_ object: [String: Any]) throws -> [String: JSONValue] {
        try JSONDecoder().decode([String: JSONValue].self, from: JSONSerialization.data(withJSONObject: object))
    }

    static func position(_ value: JSONValue?, path: String) throws -> Int? {
        guard let value else { return nil }
        guard let number = value.number, number == number.rounded(), number >= 0 else { throw Failure("\(path) must be a whole number, 0 or more") }
        return Int(number)
    }
}
