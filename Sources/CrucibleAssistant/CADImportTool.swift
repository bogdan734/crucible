import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that brings in what other CAD programs made: the solids of a STEP file become CAD parts.
extension ToolBox {
    static let cadImportTool = Tool(
        spec: ToolSpec(
            name: "cad_import",
            description: """
                Bring a STEP file (.step or .stp) from SolidWorks, Fusion, FreeCAD or any other CAD program into the model as \
                CAD parts. A file of one solid becomes one part named after the file, put where new parts go; a file of several \
                becomes a group with a part for each, standing where the file puts it, which cad_assemble can mate. path: \
                absolute. id and name: of the part, or of the group. parent: the shape to put it in; the wind tunnel when not given. The solids \
                are kept in the project, so it opens without the file. An imported part has one step, body, that reads its \
                solid; cad_edit adds steps after it (a hole, a fillet) and cad_export writes it out again. Only solids come \
                in, not surfaces or curves. The answer lists the parts with their solids (volume, size, faces, valid).
                """,
            parameters: schema(
                [
                    "path": "absolute path of the STEP file", "id": "short slug for the part, or for the group of several",
                    "name": "what it is, in the user's words", "parent": "shape to put it in; the wind tunnel when not given",
                ], required: ["path"]))
    ) { box, arguments, turn in
        try await box.importSTEP(arguments, turn: turn)
    }

    private func importSTEP(_ arguments: JSONValue, turn: UUID) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be imported") }
        let file = try stepPath(arguments)
        let shown = file.lastPathComponent
        guard FileManager.default.fileExists(atPath: file.path) else { throw Failure("no file at \(file.path)") }
        let solids: [CADImportedSolid]
        do {
            solids = try await cad.importSTEP(file)
        } catch {
            throw Failure(Self.describeCAD(error, of: shown))
        }
        guard !solids.isEmpty else { throw Failure("\(shown) holds no solids; only solids can be imported, not surfaces or curves") }
        guard solids.count <= Self.maxBuiltParts else {
            throw Failure("\(shown) holds \(solids.count) solids; at most \(Self.maxBuiltParts) can be imported at once")
        }

        var plan = BuildPlan(box: self)
        let parent = try arguments["parent"]?.string.map { _ in try component(arguments, "parent").id } ?? ShapePlacement.tunnel(in: store.graph)
        let stem = file.deletingPathExtension().lastPathComponent
        let top: ComponentID
        var parts: [ComponentID] = []
        if solids.count == 1 {
            top = try plan.addImported(solids[0], id: arguments["id"]?.string ?? stem, name: arguments["name"]?.string ?? stem, parent: parent, whole: false)
            parts = [top]
        } else {
            top = try plan.addGroup(id: arguments["id"]?.string ?? stem, name: arguments["name"]?.string ?? stem, parent: parent, path: shown)
            for solid in solids { parts.append(try plan.addImported(solid, id: nil, name: nil, parent: top, whole: true)) }
        }

        // The solids are built before anything is kept, so that one that does not build is named and nothing changes.
        let built = try await plan.buildSolids(of: parts, path: shown)
        try apply(.batch(plan.commands), turn: turn, component: top, note: "Импорт STEP: \(shown)")

        let standing = await Standing(self, after: "imported")
        let (rows, leftOut) = standing.rows([top] + parts.filter { $0 != top }) { id in built[id].map { ["solid": Self.solidRow($0)] } ?? [:] }
        var answer: [String: JSONValue] = ["imported": .string(top.raw), "file": .string(file.path), "parts": .array(rows)]
        if leftOut > 0 { answer["more"] = .string("\(leftOut) more parts were imported and are not listed here; scene lists them all") }
        standing.add(to: &answer)
        return .object(answer)
    }
}

extension BuildPlan {
    /// A CAD part that reads one solid of a STEP file. In a group (`whole`) it stands where the file stands it; alone it goes
    /// where a new part goes, turned as the file turns it, since where a lone solid stood in the file's world means nothing here.
    /// The tool names a lone solid after its file: the names inside files ("Open CASCADE STEP translator 6.3 9") are no help.
    mutating func addImported(_ solid: CADImportedSolid, id requested: String?, name: String?, parent: ComponentID?, whole: Bool) throws -> ComponentID {
        let kind = CADPart.kind
        let path = solid.name
        let id = uniqueID(requested: requested ?? solid.name, kind: kind)
        guard case .add(let start) = ShapePlacement.addition(kind: kind, into: parent, graph: working).command else {
            preconditionFailure("a new shape is an addition")
        }
        var values = start.values
        values["recipe"] = .text(try CADPart.text(of: solid.recipe))
        let turn = solid.pose.rotation, spot = solid.pose.position
        for (key, number) in [("rx", turn.x), ("ry", turn.y), ("rz", turn.z)] { values[ParamKey(key)] = .number(number) }
        if whole {
            for (key, number) in [("x", spot.x), ("y", spot.y), ("z", spot.z)] { values[ParamKey(key)] = .number(number) }
        }
        try run(.add(Component(id: id, kind: kind, name: name ?? solid.name, parent: start.parent, values: values)), path: path)
        return id
    }

    /// FreeCAD's answer for each of `ids`, built on the model as it will stand; a failure names the file's solid.
    func buildSolids(of ids: [ComponentID], path: String) async throws -> [ComponentID: CADResult] {
        guard let cad = box.cad else { throw Failure("there is no FreeCAD here, so no CAD parts can be built") }
        var solids: [ComponentID: CADResult] = [:]
        for id in ids {
            do {
                solids[id] = try await cad.build(id, in: working, registry: box.store.registry)
            } catch {
                throw Failure(ToolBox.describeCAD(error, of: "\(path): \(id.raw)"))
            }
        }
        return solids
    }
}
