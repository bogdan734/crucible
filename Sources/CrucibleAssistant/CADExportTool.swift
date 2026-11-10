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
        let file = try stepFile(arguments)
        let count: Int
        do {
            switch target.kind {
            case CADPart.kind:
                let solid = try await cad.build(target.id, in: store.graph, registry: store.registry)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.copyItem(at: solid.step, to: file)
                count = 1
            case ShapeKinds.group.kind:
                let assembly = try CADAssembly.read(target.id, in: store.graph, registry: store.registry)
                guard !assembly.parts.isEmpty else { throw Failure("\(target.id.raw) holds no CAD parts") }
                try await assembly.export(to: file, builder: cad)
                count = assembly.parts.count
            default:
                throw Failure("\(target.id.raw) is a \(target.kind); export a CAD part, or a group of CAD parts")
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure(Self.describeAssembly(error, of: target.id))
        }
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ["exported": .string(file.path), "parts": .number(Double(count)), "bytes": .number(Double(bytes))]
    }

    /// The STEP file a call names: an absolute path ending in .step or .stp.
    func stepPath(_ arguments: JSONValue) throws -> URL {
        let path = try string(arguments, "path")
        guard path.hasPrefix("/") else { throw Failure("path must be absolute, like /Users/you/Desktop/unit.step") }
        let file = URL(fileURLWithPath: path)
        guard ["step", "stp"].contains(file.pathExtension.lowercased()) else { throw Failure("path must end in .step or .stp") }
        return file
    }

    /// The file a STEP export writes: in a folder that exists. A file that is there is kept unless the call says to replace it.
    private func stepFile(_ arguments: JSONValue) throws -> URL {
        let file = try stepPath(arguments)
        let folder = file.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw Failure("the folder \(folder.path) does not exist")
        }
        if FileManager.default.fileExists(atPath: file.path), arguments["overwrite"] != true {
            throw Failure("\(file.path) exists; give overwrite: true to replace it")
        }
        return file
    }
}
