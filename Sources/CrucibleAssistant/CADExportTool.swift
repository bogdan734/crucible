import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that hands CAD parts to other programs: a STEP file for CAD programs, an STL file for a 3D printer's slicer.
extension ToolBox {
    static let cadExportTool = Tool(
        spec: ToolSpec(
            name: "cad_export",
            description: """
                Write CAD parts as a file for another program. A STEP file (path ending in .step or .stp) is for SolidWorks, \
                Fusion, FreeCAD or any other CAD program: part is a CAD part, or an assembly (any group of CAD parts), which is \
                written with its parts where they stand, in the frame of the group; each part is named by its id. An STL file \
                (path ending in .stl) is for a 3D printer's slicer: part is one CAD part, written alone in millimetres as a fine \
                mesh (its chords within 0.01 mm of the surface); the parts of an assembly are printed one by one. path: absolute, \
                in a folder that exists; a file that exists is kept unless overwrite is true. The model is not changed. The answer \
                says what was written: the parts, the bytes and, for an STL, the triangles.
                """,
            parameters: schema(
                ["part": "id of a CAD part, or of a group of CAD parts (a CAD part for an STL)", "path": "absolute path of the STEP or STL file"],
                required: ["part", "path"], extra: ["overwrite": ["type": "boolean", "description": "replace the file when it exists"]]))
    ) { box, arguments, _ in
        try await box.export(arguments)
    }

    private func export(_ arguments: JSONValue) async throws -> JSONValue {
        guard let cad else { throw Failure("there is no FreeCAD here, so nothing can be exported") }
        let target = try component(arguments, "part")
        let file = try newFile(arguments, kinds: ["step", "stp", "stl"], example: "unit.step")
        var written: [String: JSONValue] = ["exported": .string(file.path)]
        do {
            if file.pathExtension.lowercased() == "stl" {
                let triangles = try await cad.exportSTL(target.id, in: store.graph, registry: store.registry, to: file)
                written["parts"] = 1
                written["triangles"] = .number(Double(triangles))
            } else {
                let count = try await cad.exportSTEP(target.id, in: store.graph, registry: store.registry, to: file)
                written["parts"] = .number(Double(count))
            }
        } catch let error as CADExportError {
            throw Failure("\(error)")
        } catch {
            throw Failure(Self.describeAssembly(error, of: target.id))
        }
        written["bytes"] = .number(Double((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        return .object(written)
    }

    /// The STEP file a call names: an absolute path ending in .step or .stp.
    func stepPath(_ arguments: JSONValue) throws -> URL {
        try filePath(arguments, kinds: ["step", "stp"], example: "unit.step")
    }
}
