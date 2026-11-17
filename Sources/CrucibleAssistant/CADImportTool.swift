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
        guard solids.count <= CADImportPlan.maxSolids else {
            throw Failure("\(shown) holds \(solids.count) solids; at most \(CADImportPlan.maxSolids) can be imported at once")
        }

        let parent = try arguments["parent"]?.string.map { _ in try component(arguments, "parent").id } ?? ShapePlacement.tunnel(in: store.graph)
        let plan: CADImportPlan
        do {
            plan = try CADImportPlan(
                solids, file: file.deletingPathExtension().lastPathComponent, id: arguments["id"]?.string, name: arguments["name"]?.string,
                parent: parent, graph: store.graph, registry: store.registry)
        } catch {
            throw Failure("\(shown): \(error)")
        }

        // The solids are built before anything is kept, so that one that does not build is named and nothing changes.
        var built: [ComponentID: CADResult] = [:]
        for id in plan.parts {
            do {
                built[id] = try await cad.build(id, in: plan.graph, registry: store.registry)
            } catch {
                throw Failure(Self.describeCAD(error, of: "\(shown): \(id.raw)"))
            }
        }
        try apply(plan.command, turn: turn, component: plan.top, note: "Импорт STEP: \(shown)")

        let standing = await Standing(self, after: "imported")
        let (rows, leftOut) = standing.rows([plan.top] + plan.parts.filter { $0 != plan.top }) { id in built[id].map { ["solid": Self.solidRow($0, material: store.graph.components[id].flatMap { try? material(of: $0) })] } ?? [:] }
        var answer: [String: JSONValue] = ["imported": .string(plan.top.raw), "file": .string(file.path), "parts": .array(rows)]
        if leftOut > 0 { answer["more"] = .string("\(leftOut) more parts were imported and are not listed here; scene lists them all") }
        standing.add(to: &answer)
        return .object(answer)
    }
}
