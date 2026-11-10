import Foundation

/// One solid of a STEP file, ready to be a CAD part.
public struct CADImportedSolid: Equatable, Sendable {
    /// The id of the step that reads the file.
    public static let step = "body"

    public var name: String
    /// Where the file stands the solid.
    public var pose: CADPose
    /// Cubic metres.
    public var volume: Double
    /// One `import` step: the solid alone, in its own frame.
    public var recipe: CADPartRecipe
}

extension CADPartBuilder {
    /// The solids of a STEP file as parts. Each is written alone, in its own frame, and kept in `CADSources` under its hash,
    /// so that the project holds what it needs and not the file the person had.
    public func importSTEP(_ file: URL) async throws -> [CADImportedSolid] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-import-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await engine.inspectSTEP(file, writingSolidsTo: folder).map { part in
            guard let alone = part.file else { throw CADError.failed("the engine wrote no file for \(part.name)") }
            let hash = CADSources.shared.add(try Data(contentsOf: alone))
            return CADImportedSolid(
                name: part.name, pose: part.pose, volume: part.volume,
                recipe: CADPartRecipe(features: [.imported(CADImportedSolid.step, file: hash)]))
        }
    }
}
