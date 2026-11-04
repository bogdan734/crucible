import Foundation

public enum DocumentError: Error, Equatable, Sendable {
    case missingFile(String)
    case corrupt(String)
    case unsupportedVersion(found: Int)
}

/// The on-disk layout of a project: a folder `*.crucible` holding `model.json`, `journal.jsonl` and `runs/`.
/// Output is byte-stable (sorted keys), so a project diffs cleanly in git.
/// Dates use the default encoding, the exact reference-date number, so a journal reloads equal.
public enum ProjectPackage {
    public static let formatVersion = 1

    private struct Header: Decodable {
        let formatVersion: Int
    }

    private struct ModelFile: Codable {
        let formatVersion: Int
        let graph: ModelGraph
    }

    public static func write(_ graph: ModelGraph, _ journal: [JournalEntry]) throws -> FileWrapper {
        let pretty = JSONEncoder()
        pretty.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let line = JSONEncoder()
        line.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        var journalData = Data()
        for entry in journal {
            journalData += try line.encode(entry)
            journalData.append(0x0A)
        }
        return FileWrapper(directoryWithFileWrappers: [
            "model.json": FileWrapper(
                regularFileWithContents: try pretty.encode(ModelFile(formatVersion: formatVersion, graph: graph))),
            "journal.jsonl": FileWrapper(regularFileWithContents: journalData),
            "runs": FileWrapper(directoryWithFileWrappers: [:]),
        ])
    }

    public static func read(_ wrapper: FileWrapper) throws(DocumentError) -> (ModelGraph, [JournalEntry]) {
        let modelData = try contents(of: "model.json", in: wrapper)
        let journalData = try contents(of: "journal.jsonl", in: wrapper)
        let decoder = JSONDecoder()

        let found: Int
        do { found = try decoder.decode(Header.self, from: modelData).formatVersion } catch {
            throw .corrupt("model.json: \(error)")
        }
        guard found == formatVersion else { throw .unsupportedVersion(found: found) }

        let graph: ModelGraph
        do { graph = try decoder.decode(ModelFile.self, from: modelData).graph } catch {
            throw .corrupt("model.json: \(error)")
        }

        var journal: [JournalEntry] = []
        for (index, line) in journalData.split(separator: 0x0A).enumerated() {
            do { journal.append(try decoder.decode(JournalEntry.self, from: Data(line))) } catch {
                throw .corrupt("journal.jsonl line \(index + 1): \(error)")
            }
        }
        return (graph, journal)
    }

    private static func contents(of name: String, in wrapper: FileWrapper) throws(DocumentError) -> Data {
        guard let data = wrapper.fileWrappers?[name]?.regularFileContents else { throw .missingFile(name) }
        return data
    }
}
