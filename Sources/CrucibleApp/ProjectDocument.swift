import CrucibleCore
import CrucibleFlow
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let crucibleProject = UTType(exportedAs: "local.jabko.crucible.project", conformingTo: .package)
}

/// A project on disk: a `.crucible` folder with the model and its journal.
@MainActor
final class ProjectDocument: @preconcurrency ReferenceFileDocument {
    struct Snapshot: Sendable {
        let graph: ModelGraph
        let journal: [JournalEntry]
    }

    nonisolated static var readableContentTypes: [UTType] { [.crucibleProject] }

    let store: ProjectStore

    init() {
        store = ProjectStore(registry: FlowKinds.registry, graph: FlowKinds.starterGraph())
    }

    required init(configuration: ReadConfiguration) throws {
        let (graph, journal) = try ProjectPackage.read(configuration.file)
        store = ProjectStore(registry: FlowKinds.registry, graph: graph, journal: journal)
    }

    func snapshot(contentType: UTType) throws -> Snapshot {
        Snapshot(graph: store.graph, journal: store.journal)
    }

    nonisolated func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper {
        try ProjectPackage.write(snapshot.graph, snapshot.journal)
    }
}
