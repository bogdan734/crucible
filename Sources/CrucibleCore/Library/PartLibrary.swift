import Foundation

/// The owner's own parts: one `.cruciblepart` JSON file each, in a folder (by default in Application Support).
public struct PartLibrary: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// `~/Library/Application Support/Crucible/Parts`.
    public static var standardFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Crucible/Parts", directoryHint: .isDirectory)
    }

    @discardableResult
    public func save(_ part: PartFile) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = folder.appending(path: Self.fileName(part.name) + "." + PartFile.fileExtension)
        try encoder.encode(part).write(to: url, options: .atomic)
        return url
    }

    /// Every part in the folder, by name; a file from a newer Crucible is refused, not skipped.
    public func list() throws -> [PartFile] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == PartFile.fileExtension }
        return try files.map { url in
            let part = try JSONDecoder().decode(PartFile.self, from: Data(contentsOf: url))
            guard part.formatVersion <= PartFile.formatVersion else { throw LibraryError.unsupportedVersion(found: part.formatVersion) }
            return part
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// One command that adds the part under `parent` with fresh ids, and the new id of its root. Formulas that name
    /// components of the part follow them to their new ids.
    public static func insertion(_ part: PartFile, under parent: ComponentID?, into graph: ModelGraph) -> (command: Command, root: ComponentID) {
        let fresh = graph.freshIDs(prefixes: part.components.map(\.kind))
        let renamed = Dictionary(uniqueKeysWithValues: zip(part.components.map(\.id), fresh))
        let commands: [Command] = part.components.map { old in
            var component = Component(
                id: renamed[old.id]!, kind: old.kind, name: old.name,
                parent: old.parent.map { renamed[$0] ?? $0 } ?? parent, values: old.values, formulas: [:], custom: old.custom)
            component.formulas = old.formulas.mapValues { Formula(renaming($0.text, renamed)) }
            return .add(component)
        }
        return (.batch(commands), fresh[0])
    }

    /// `old.key` becomes `new.key` wherever `old` stands as a whole name.
    private static func renaming(_ text: String, _ renamed: [ComponentID: ComponentID]) -> String {
        var result = text
        for (old, new) in renamed.sorted(by: { $0.key.raw.count > $1.key.raw.count }) where old != new {
            let pattern = "(?<![\\p{L}\\p{N}_.])" + NSRegularExpression.escapedPattern(for: old.raw) + "(?=\\.)"
            result = result.replacingOccurrences(of: pattern, with: new.raw, options: .regularExpression)
        }
        return result
    }

    /// A file name from a part name: letters and digits kept, the rest turned into dashes.
    private static func fileName(_ name: String) -> String {
        let cleaned = String(name.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        return cleaned.isEmpty ? "part" : cleaned
    }
}
