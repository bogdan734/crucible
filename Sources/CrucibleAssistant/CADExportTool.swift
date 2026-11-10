import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that hands CAD parts to other programs: a STEP file FreeCAD writes.
extension ToolBox {
    static let cadExportTool = Tool(
        spec: ToolSpec(
            name: "cad_export",
            description: """
                Write CAD parts as a STEP file, for SolidWorks, Fusion, FreeCAD or any other CAD program. part: a CAD part, \
                or an assembly (any group of CAD parts), which is written with its parts where they stand, in the frame of \
                the group; each part is named by its id. path: absolute, ending in .step or .stp, in a folder that exists; \
                a file that exists is kept unless overwrite is true. The model is not changed. The answer says what was \
                written: the parts and the bytes.
                """,
            parameters: schema(
                ["part": "id of a CAD part, or of a group of CAD parts", "path": "absolute path of the STEP file"], required: ["part", "path"],
                extra: ["overwrite": ["type": "boolean", "description": "replace the file when it exists"]]))
    ) { box, arguments, _ in
        try await box.export(arguments)
    }

    private func export(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be exported") }
        let target = try component(arguments, "part")
        let file = try newFile(arguments, kinds: ["step", "stp"], example: "unit.step")
        let count: Int
        do {
            count = try await cad.exportSTEP(target.id, in: store.graph, registry: store.registry, to: file)
        } catch let error as CADExportError {
            throw Failure("\(error)")
        } catch {
            throw Failure(Self.describeAssembly(error, of: target.id))
        }
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ["exported": .string(file.path), "parts": .number(Double(count)), "bytes": .number(Double(bytes))]
    }

    /// The STEP file a call names: an absolute path ending in .step or .stp.
    func stepPath(_ arguments: JSONValue) throws -> URL {
        try filePath(arguments, kinds: ["step", "stp"], example: "unit.step")
    }
}
