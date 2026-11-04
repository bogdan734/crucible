import Foundation
import Testing

@testable import CrucibleCore

@Suite struct ProjectPackageTests {
    private func sample() throws -> (ModelGraph, [JournalEntry]) {
        let registry = Fixtures.registry
        let commands: [Command] = [
            .add(Component(id: "engine", kind: "engine", name: "Engine")),
            .add(Component(id: "gearbox", kind: "gearbox", name: "Gearbox")),
            .connect(PortRef("engine", "crank"), PortRef("gearbox", "input")),
            .set("engine", "compressionRatio", .number(11.5)),
            .set("engine", "fuel", .choice("diesel")),
        ]
        var graph = ModelGraph()
        var journal: [JournalEntry] = []
        for command in commands {
            graph = try graph.applying(command, registry: registry).graph
            journal.append(JournalEntry(origin: journal.count.isMultiple(of: 2) ? .user : .assistant(turn: UUID()), command: command))
        }
        return (graph, journal)
    }

    private func bytes(_ wrapper: FileWrapper, _ name: String) -> Data? {
        wrapper.fileWrappers?[name]?.regularFileContents
    }

    @Test func roundTripEqual() throws {
        let (graph, journal) = try sample()
        let (loadedGraph, loadedJournal) = try ProjectPackage.read(try ProjectPackage.write(graph, journal))
        #expect(loadedGraph == graph)
        #expect(loadedJournal == journal)
    }

    @Test func layoutHasModelJournalAndRuns() throws {
        let (graph, journal) = try sample()
        let wrapper = try ProjectPackage.write(graph, journal)
        #expect(wrapper.fileWrappers?.keys.sorted() == ["journal.jsonl", "model.json", "runs"])
        #expect(wrapper.fileWrappers?["runs"]?.isDirectory == true)
    }

    @Test func stableBytes() throws {
        let (graph, journal) = try sample()
        let first = try ProjectPackage.write(graph, journal)
        let second = try ProjectPackage.write(graph, journal)
        #expect(bytes(first, "model.json") == bytes(second, "model.json"))
        #expect(bytes(first, "journal.jsonl") == bytes(second, "journal.jsonl"))
    }

    @Test func valuesAreWrittenAsSortedObjects() throws {
        let (graph, journal) = try sample()
        let text = String(decoding: bytes(try ProjectPackage.write(graph, journal), "model.json") ?? Data(), as: UTF8.self)
        let order = ["\"bore\"", "\"compressionRatio\"", "\"cylinders\"", "\"fuel\"", "\"turbo\""]
        let positions = order.compactMap { text.range(of: $0)?.lowerBound }
        #expect(positions.count == order.count)
        #expect(positions == positions.sorted())
    }

    @Test func futureVersionThrows() {
        let wrapper = FileWrapper(directoryWithFileWrappers: [
            "model.json": FileWrapper(regularFileWithContents: Data(#"{"formatVersion":2,"graph":{}}"#.utf8)),
            "journal.jsonl": FileWrapper(regularFileWithContents: Data()),
        ])
        #expect(throws: DocumentError.unsupportedVersion(found: 2)) { try ProjectPackage.read(wrapper) }
    }

    @Test func missingAndCorruptFilesThrow() throws {
        let (graph, journal) = try sample()
        let empty = FileWrapper(directoryWithFileWrappers: [:])
        #expect(throws: DocumentError.missingFile("model.json")) { try ProjectPackage.read(empty) }

        let broken = FileWrapper(directoryWithFileWrappers: [
            "model.json": try #require(ProjectPackage.write(graph, journal).fileWrappers?["model.json"]),
            "journal.jsonl": FileWrapper(regularFileWithContents: Data("not json\n".utf8)),
        ])
        #expect(throws: DocumentError.self) { try ProjectPackage.read(broken) }
    }
}
