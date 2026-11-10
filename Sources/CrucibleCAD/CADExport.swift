import CrucibleCore
import CrucibleGeometry
import Foundation

/// Why a component cannot be written as a STEP file.
public enum CADExportError: Error, Equatable, CustomStringConvertible {
    case notExportable(ComponentID, kind: String)
    case noParts(ComponentID)

    public var description: String {
        switch self {
        case .notExportable(let id, let kind): "\(id.raw) is a \(kind); export a CAD part, or a group of CAD parts"
        case .noParts(let id): "\(id.raw) holds no CAD parts"
        }
    }
}

extension CADPartBuilder {
    /// Writes a CAD part as a STEP file, or the CAD parts of a group where they stand, in the frame of the group; a file that
    /// is there is replaced. Returns how many parts the file holds. The model is not touched.
    @discardableResult
    public func exportSTEP(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, to file: URL) async throws -> Int {
        guard let target = graph.components[id] else { throw CADPartError.notACADPart(id) }
        switch target.kind {
        case CADPart.kind:
            let solid = try await build(id, in: graph, registry: registry)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.copyItem(at: solid.step, to: file)
            return 1
        case ShapeKinds.group.kind:
            let assembly = try CADAssembly.read(id, in: graph, registry: registry)
            guard !assembly.parts.isEmpty else { throw CADExportError.noParts(id) }
            try await assembly.export(to: file, builder: self)
            return assembly.parts.count
        default:
            throw CADExportError.notExportable(id, kind: target.kind)
        }
    }
}
