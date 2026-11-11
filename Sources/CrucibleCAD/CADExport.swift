import CrucibleCore
import CrucibleGeometry
import Foundation

/// Why a component cannot be written as a STEP file.
public enum CADExportError: Error, Equatable, CustomStringConvertible {
    case notExportable(ComponentID, kind: String)
    case noParts(ComponentID)
    /// An STL holds the one body of a part, not an assembly.
    case notOnePart(ComponentID, kind: String)

    public var description: String {
        switch self {
        case .notExportable(let id, let kind): "\(id.raw) is a \(kind); export a CAD part, or a group of CAD parts"
        case .noParts(let id): "\(id.raw) holds no CAD parts"
        case .notOnePart(let id, let kind): "\(id.raw) is a \(kind): an STL holds one CAD part, and a group of parts is written as STEP"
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

    /// Writes a CAD part alone as a binary STL file for a 3D printer's slicer: millimetres, a fine mesh (`CADEngine.mesh`); a file
    /// that is there is replaced. Returns how many triangles the file holds. The model is not touched.
    @discardableResult
    public func exportSTL(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry, to file: URL) async throws -> Int {
        guard let target = graph.components[id] else { throw CADPartError.notACADPart(id) }
        guard target.kind == CADPart.kind else { throw CADExportError.notOnePart(id, kind: target.kind) }
        return try await engine.mesh(try CADPart.engineRecipe(of: id, in: graph, registry: registry), to: file)
    }
}
